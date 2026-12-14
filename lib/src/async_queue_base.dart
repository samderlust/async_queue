import 'dart:async';

import 'duplicate_policy.dart';
import 'exceptions.dart';
import 'interfaces.dart';

import 'async_node.dart';
import 'job_context.dart';
import 'queue_event.dart';
import 'typedef.dart';

/// AsyncQueue
///
/// a queue of async jobs that ensure those jobs will be execute in order,
/// first come first serve
class AsyncQueue extends AsyncQueueInterface {
  AsyncNode? _first;
  AsyncNode? _last;
  int _size = 0;
  bool _autoRun = false;
  bool _isRunning = false;
  QueueListener? _listener;
  bool _isClosed = false;
  bool _isPaused = false;

  /// Incremented by [stop]. A [start] loop only keeps running (and only
  /// touches queue state when it ends) while its captured run id is current,
  /// so a stale loop left over from before a [stop] can never interfere
  /// with a new run.
  int _runId = 0;

  /// Source of [AsyncNode.id].
  int _nextJobId = 0;
  final Map<Object, int> _map = {};
  dynamic _previousResult;

  CurrentJobUpdater? _currentJobUpdater;

  final bool _allowDuplicate;
  final bool _throwIfDuplicate;

  /// allow to add multiple jobs with same label
  ///
  /// Applies to [addJob] only. Jobs added with [add] follow [onDuplicate].
  @Deprecated('allowDuplicate only applies to addJob. Use add() with '
      'onDuplicate instead: allowDuplicate: false becomes '
      'onDuplicate: DuplicatePolicy.drop. Removed in 4.0.0.')
  bool get allowDuplicate => _allowDuplicate;

  /// throw [DuplicatedLabelException] if duplicated job added
  ///
  /// Applies to [addJob] only. Jobs added with [add] follow [onDuplicate].
  @Deprecated('throwIfDuplicate only applies to addJob. Use add() with '
      'onDuplicate: DuplicatePolicy.drop instead: the duplicate\'s future '
      'fails with DuplicateJobException. Removed in 4.0.0.')
  bool get throwIfDuplicate => _throwIfDuplicate;

  /// What [add] does with a job whose label is already in the queue.
  ///
  /// Defaults to [DuplicatePolicy.allow]. Only labels passed to [add] are
  /// checked. Does not apply to [addJob].
  final DuplicatePolicy onDuplicate;

  /// Called when a job throws an exception.
  /// Receives the error and the job's label.
  ///
  /// Also receives errors thrown by `JobContext.onCancel` callbacks and by
  /// `retryIf`. Those have no job future to fail, so without [onError] (or
  /// if it throws) they go to the current zone's uncaught error handler.
  final QueueErrorHandler? onError;

  /// initialize normal queue
  ///
  /// which require user to explicitly call [start()]
  /// in order to execute all the jobs in the queue
  AsyncQueue({
    @Deprecated('allowDuplicate only applies to addJob. Use add() with '
        'onDuplicate instead: allowDuplicate: false becomes '
        'onDuplicate: DuplicatePolicy.drop. Removed in 4.0.0.')
    bool allowDuplicate = true,
    @Deprecated('throwIfDuplicate only applies to addJob. Use add() with '
        'onDuplicate: DuplicatePolicy.drop instead. Removed in 4.0.0.')
    bool throwIfDuplicate = false,
    this.onError,
    this.onDuplicate = DuplicatePolicy.allow,
  })  : _allowDuplicate = allowDuplicate,
        _throwIfDuplicate = throwIfDuplicate,
        assert(throwIfDuplicate ? !allowDuplicate : true);

  /// initialize auto queue
  ///
  /// which will execute the job when it added into the queue
  /// if there is an executing job, the new will have to wait for its turn
  factory AsyncQueue.autoStart({
    @Deprecated('allowDuplicate only applies to addJob. Use add() with '
        'onDuplicate instead: allowDuplicate: false becomes '
        'onDuplicate: DuplicatePolicy.drop. Removed in 4.0.0.')
    bool? allowDuplicate,
    @Deprecated('throwIfDuplicate only applies to addJob. Use add() with '
        'onDuplicate: DuplicatePolicy.drop instead. Removed in 4.0.0.')
    bool? throwIfDuplicate,
    QueueErrorHandler? onError,
    DuplicatePolicy onDuplicate = DuplicatePolicy.allow,
  }) =>
      AsyncQueue(
        // ignore: deprecated_member_use_from_same_package
        allowDuplicate: allowDuplicate ?? true,
        // ignore: deprecated_member_use_from_same_package
        throwIfDuplicate: throwIfDuplicate ?? false,
        onError: onError,
        onDuplicate: onDuplicate,
      ).._autoRun = true;

  /// Queue listener, emit event that indicate state of the queue
  void addQueueListener(QueueListener listener) => _listener = listener;

  void currentJobUpdate(CurrentJobUpdater updater) =>
      _currentJobUpdater = updater;

  /// current size of the queue
  ///
  /// equal to number of jobs that left in the queue
  int get size => _size;

  /// true if the queue is closed, no more job can be added
  bool get isClosed => _isClosed;

  /// true if the queue is currently processing jobs
  bool get isRunning => _isRunning;

  /// true if the queue is paused
  bool get isPaused => _isPaused;

  /// close the queue so that no more job can be added
  @override
  void close() {
    _isClosed = true;
    _emitEvent(QueueEventType.queueClosed);
  }

  /// stop and remove all remain jobs in queue
  ///
  /// would be useful if want to stop the queue when a job fails
  /// [callBack] is where use can call cancelToken or side effect
  ///
  /// The running job's [JobContext] is cancelled: its `isCancelled` turns
  /// `true` and its `onCancel` callbacks run. A job that never looks at its
  /// context keeps running in the background; its result is ignored.
  ///
  /// Futures returned by [add] and [addJob] for jobs that have not finished
  /// yet (including the one currently running) complete with a
  /// [QueueStoppedException].
  @override
  void stop([Function? callBack]) {
    if (callBack != null) callBack();
    _currentJobUpdater?.call(null);

    final nodes = <AsyncNode>[];
    for (var node = _first; node != null; node = node.next) {
      nodes.add(node);
    }

    _runId++;
    _isRunning = false;
    _first = null;
    _last = null;
    _size = 0;
    _map.clear();
    _previousResult = null;

    for (final node in nodes) {
      if (!node.completer.isCompleted) {
        node.completeError(
          QueueStoppedException('Queue was stopped before job finished'),
        );
      }
      node.next = null;
    }
    // User callbacks run last, once the queue's own state is settled.
    // Their errors go through [_reportError], which never throws.
    for (final node in nodes) {
      node.context?.cancel();
    }

    _emitEvent(QueueEventType.queueStopped);
  }

  /// Pause the queue. The currently running job will finish,
  /// but no new jobs will start until [resume] is called.
  /// Queued jobs are preserved.
  void pause() {
    _isPaused = true;
    _emitEvent(QueueEventType.queuePaused);
  }

  /// Resume a paused queue. Continues processing remaining jobs.
  void resume() {
    if (!_isPaused) return;
    _isPaused = false;
    _emitEvent(QueueEventType.queueResumed);
    if (_autoRun && size > 0) start();
  }

  /// stop the queue and clear the history
  ///
  /// [callBack] is where use can call cancelToken or side effect
  @override
  void clear([Function? callBack]) => stop(callBack);

  /// Marks the current job for another attempt.
  ///
  /// Only for jobs added with [addJob]; it does nothing for jobs added with
  /// [add], which use `retries` and `retryIf` instead.
  @override
  void retry() {
    final first = _first;
    if (first == null || !first.isLegacy) return;

    if (first.maxRetry == -1) {
      first.state = JobState.pendingRetry;
      return;
    }

    if (first.retryCount >= first.maxRetry) {
      _emitEvent(QueueEventType.retryLimitReached, first);
      first.state = JobState.failed;

      return;
    }

    first.retryCount++;
    first.state = JobState.pendingRetry;
  }

  /// Adds [job] to the queue and returns a future with its result.
  ///
  /// The type of the future is inferred from [job]:
  ///
  /// ```dart
  /// final User user = await q.add((ctx) => api.getUser());
  /// ```
  ///
  /// [job] receives a [JobContext] with the previous job's result, its
  /// attempt number, and a cancel signal that fires when the queue is
  /// stopped. Use `ctx.onCancel` to cancel an HTTP request, or
  /// `ctx.throwIfCancelled()` between the steps of a long job.
  ///
  /// - [label]: key for duplicate checks (see [onDuplicate]) and events.
  ///   Jobs without a label are never duplicates.
  /// - [priority]: higher runs first; FIFO within a priority.
  /// - [retries]: extra attempts after the first when the job throws.
  ///   Defaults to 0. `-1` means no limit.
  /// - [retryDelay]: wait between attempts.
  /// - [retryIf]: which errors are retried; all of them when `null`.
  ///
  /// A retry starts only after the failed attempt has ended, so a job never
  /// runs alongside itself. There is no timeout parameter: put the timeout on
  /// the call that does the work (dio, `package:http`, `Future.timeout`),
  /// where it really stops it.
  ///
  /// The future fails with:
  /// - the job's last error, once it is out of retries;
  /// - [QueueStoppedException] if [stop] or [clear] is called first;
  /// - [ClosedQueueException] if the queue is closed;
  /// - [DuplicateJobException] if [onDuplicate] is [DuplicatePolicy.drop]
  ///   and a job with the same label is waiting or running.
  ///
  /// With [DuplicatePolicy.join] it returns the existing job's future, and
  /// throws an [ArgumentError] right away if that job's result type does not
  /// fit `T`.
  Future<T> add<T>(
    FutureOr<T> Function(JobContext ctx) job, {
    Object? label,
    String? description,
    int priority = 0,
    int retries = 0,
    Duration? retryDelay,
    bool Function(Object error)? retryIf,
  }) {
    if (retries < -1) {
      throw ArgumentError.value(
          retries, 'retries', 'must be -1 (no limit) or 0 or more');
    }

    if (isClosed) {
      _emitEvent(QueueEventType.violateAddWhenClosed);
      return _failedFuture<T>(ClosedQueueException('Closed Queue'));
    }

    if (label != null && onDuplicate != DuplicatePolicy.allow) {
      final existing = _findNode(label);
      if (existing != null) {
        if (onDuplicate == DuplicatePolicy.drop) {
          return _failedFuture<T>(DuplicateJobException(
            'A job with label "$label" is already in the queue',
            label: label,
          ));
        }
        return _join<T>(existing, label);
      }
    }

    return _add<T>(
      job,
      label: label,
      description: description,
      priority: priority,
      maxRetry: retries,
      retryDelay: retryDelay,
      retryIf: retryIf,
      isLegacy: false,
      trackLabel: label != null,
    );
  }

  /// Add new job into the queue
  ///
  /// [AsyncJob] (Function(PreviousResult dynamic) job) will provide previous job's result to use in the next job if you wish to use,
  /// otherwise just ignore it using `_`.
  ///
  /// [retryTime] set the time that this job should retry if failed, default to 1,
  /// set [retryTime] to `-1` will make it retry infinitely, until job is done "be careful what you wish for!"
  /// If a job throws an exception, it will automatically retry up to [retryTime] times.
  /// You can also manually call [retry] from within a job for custom retry logic.
  /// [label] must be unique, this can be use to get the [AsyncNode] that contains the related job
  /// will throw [DuplicatedLabelException] if you the label is already in the queue
  /// [description] description for the job
  @Deprecated('Use add() instead; addJob is removed in 4.0.0. '
      'q.addJob((prev) => f(prev)) becomes '
      'q.add((ctx) => f(ctx.previousResult), retries: 1).')
  @override
  Future<dynamic> addJob(
    AsyncJob job, {
    Object? label,
    String? description,
    int retryTime = 1,
    int priority = 0,
    Duration? retryDelay,
    Duration? timeout,
  }) {
    if (isClosed) {
      _emitEvent(QueueEventType.violateAddWhenClosed);
      return Future.value(null);
    }

    // Only labels the caller chose take part in the duplicate check. The
    // generated timestamp label of an unlabeled job can collide with another
    // one added in the same tick (millisecond clock on web), which used to
    // drop or throw for perfectly distinct jobs.
    if (label != null && _map.containsKey(label) && !_allowDuplicate) {
      if (_throwIfDuplicate) {
        throw DuplicatedLabelException(
          "A job with this label already exists",
        );
      }
      return Future.value(null);
    }

    // v3 behaviour, kept until 4.0: the timeout only stops waiting, the job
    // itself keeps running.
    final NodeJob<dynamic> legacyJob = timeout == null
        ? (ctx) => job(ctx.previousResult)
        : (ctx) => Future(() => job(ctx.previousResult)).timeout(timeout);

    return _add<dynamic>(
      legacyJob,
      label: label ?? DateTime.now().toIso8601String(),
      description: description,
      priority: priority,
      maxRetry: retryTime,
      retryDelay: retryDelay,
      isLegacy: true,
      trackLabel: label != null,
    );
  }

  /// Add new job in to the queue
  ///
  /// if the queue is closed, throw [ClosedQueueException]
  @Deprecated('Use add() instead; addJobThrow is removed in 4.0.0. '
      'On a closed queue, the future add() returns fails with '
      'ClosedQueueException.')
  @override
  Future<dynamic> addJobThrow(
    AsyncJob job, {
    Object? label,
    String? description,
    int retryTime = 1,
    int priority = 0,
    Duration? retryDelay,
    Duration? timeout,
  }) {
    if (isClosed) {
      throw ClosedQueueException("Closed Queue");
    }
    // ignore: deprecated_member_use_from_same_package
    return addJob(
      job,
      retryTime: retryTime,
      label: label,
      description: description,
      priority: priority,
      retryDelay: retryDelay,
      timeout: timeout,
    );
  }

  /// The path shared by [add] and [addJob].
  Future<T> _add<T>(
    NodeJob<T> job, {
    required Object? label,
    required String? description,
    required int priority,
    required int maxRetry,
    required Duration? retryDelay,
    bool Function(Object error)? retryIf,
    required bool isLegacy,
    required bool trackLabel,
  }) {
    final newNode = AsyncNode<T>(
      job: job,
      id: _nextJobId++,
      label: label,
      description: description,
      maxRetry: maxRetry,
      priority: priority,
      retryDelay: retryDelay,
      retryIf: retryIf,
      isLegacy: isLegacy,
    );

    _enqueue(newNode);
    if (trackLabel) _updateQueueMap(label!);

    if (_autoRun) start();

    return newNode.future;
  }

  Future<T> _join<T>(AsyncNode existing, Object label) {
    final future = existing.future;
    if (future is Future<T>) return future;
    if (existing.isLegacy) {
      // addJob results are untyped: check the value when it arrives.
      final cast = future.then((value) => value as T);
      cast.ignore();
      return cast;
    }
    throw ArgumentError(
      'Cannot join the job labeled "$label": its result is '
      '${future.runtimeType}, not Future<$T>.',
    );
  }

  /// The first job in the queue (waiting or running) with [label].
  AsyncNode? _findNode(Object label) {
    for (var node = _first; node != null; node = node.next) {
      if (node.label == label) return node;
    }
    return null;
  }

  Future<T> _failedFuture<T>(Object error) {
    final future = Future<T>.error(error);
    // Like job futures: don't report an error nobody awaits.
    future.ignore();
    return future;
  }

  /// to start the execution of jobs in queue
  @override
  Future<void> start() async {
    if (size == 0 || _isRunning) return;

    final runId = _runId;
    _isRunning = true;
    _emitEvent(QueueEventType.queueStart);

    while (size > 0 && runId == _runId) {
      if (_isPaused) {
        _isRunning = false;
        return;
      }
      await _dequeue();
    }

    if (runId != _runId) {
      // Stopped while running. Leave state alone: a newer run may own it.
      if (!_isRunning) _emitEvent(QueueEventType.queueEnd);
      return;
    }
    _isRunning = false;
    _previousResult = null;
    _emitEvent(QueueEventType.queueEnd);
  }

  /// to add node into queue, respecting priority order
  ///
  /// Higher priority values are placed closer to the front.
  /// If the queue is running, the currently executing node (_first) is skipped.
  void _enqueue(AsyncNode node) {
    if (_first == null) {
      _first = node;
      _last = node;
    } else if (node.priority <= _last!.priority) {
      // Fast path: lowest or equal priority goes to end
      _last!.next = node;
      _last = node;
    } else {
      // Insert by priority, but never before the currently running node
      AsyncNode? prev = _isRunning ? _first : null;
      AsyncNode? current = _isRunning ? _first!.next : _first;

      if (!_isRunning && node.priority > _first!.priority) {
        // Insert before _first (queue not running)
        node.next = _first;
        _first = node;
      } else {
        while (current != null && current.priority >= node.priority) {
          prev = current;
          current = current.next;
        }
        node.next = current;
        prev!.next = node;
        if (current == null) {
          _last = node;
        }
      }
    }
    _size++;

    _emitEvent(QueueEventType.newJobAdded, node);
  }

  /// remove node, execute job
  Future<void> _dequeue() async {
    final currentNode = _first;
    if (currentNode == null) return;
    final jobLabel = currentNode.label;

    _currentJobUpdater?.call(jobLabel);
    _emitEvent(QueueEventType.beforeJob, currentNode);

    Object? error;
    StackTrace? stackTrace;
    var failed = false;
    try {
      final result = await currentNode.run(
        _previousResult,
        (callbackError, callbackStack) =>
            _reportError(callbackError, callbackStack, jobLabel),
      );
      // [stop] was called while the job ran: drop the stale result.
      if (!identical(_first, currentNode)) return;
      _previousResult = result;
    } catch (e, s) {
      if (!identical(_first, currentNode)) return;
      failed = true;
      error = e;
      stackTrace = s;

      _emitEvent(QueueEventType.jobError, currentNode);
      onError?.call(e, jobLabel);
      if (currentNode.isLegacy) {
        // If the job already called retry() itself before throwing,
        // don't count this failure a second time.
        if (currentNode.state == JobState.running) retry();
      } else {
        _retryOrFail(currentNode, e);
      }
    }

    if (currentNode.state == JobState.running) {
      currentNode.state = JobState.done;
    }

    if (currentNode.state == JobState.done ||
        currentNode.state == JobState.failed) {
      if (!currentNode.completer.isCompleted) {
        if (failed) {
          currentNode.completeError(error!, stackTrace);
        } else {
          currentNode.complete(_previousResult);
        }
      }
      _first = currentNode.next;
      currentNode.next = null;
      if (_first == null) _last = null;
      if (jobLabel != null) _releaseLabel(jobLabel);
      _size--;
      _emitEvent(QueueEventType.afterJob, currentNode);
    } else {
      currentNode.attempt++;
      _emitEvent(QueueEventType.retryJob, currentNode);
      if (currentNode.retryDelay != null) {
        await Future.delayed(currentNode.retryDelay!);
        // [stop] was called during the delay: a newer run owns the queue.
        if (!identical(_first, currentNode)) return;
      }
    }
    _currentJobUpdater?.call(null);
  }

  /// Retry rules for jobs added with [add].
  void _retryOrFail(AsyncNode node, Object error) {
    final hasRetriesLeft = node.maxRetry == -1 || node.attempt < node.maxRetry;
    if (!hasRetriesLeft) {
      if (node.maxRetry > 0) {
        _emitEvent(QueueEventType.retryLimitReached, node);
      }
      node.state = JobState.failed;
      return;
    }

    var shouldRetry = true;
    final retryIf = node.retryIf;
    if (retryIf != null) {
      try {
        shouldRetry = retryIf(error);
      } catch (e, s) {
        _reportError(e, s, node.label);
        shouldRetry = false;
      }
    }
    node.state = shouldRetry ? JobState.pendingRetry : JobState.failed;
  }

  void _emitEvent(QueueEventType type, [AsyncNode? node]) {
    _listener?.call(QueueEvent(
      currentQueueSize: _size,
      type: type,
      jobLabel: node?.label,
      jobId: node?.id,
    ));
  }

  void _updateQueueMap(Object jobLabel) {
    _map.update(jobLabel, (value) => value + 1, ifAbsent: () => 1);
  }

  /// One job with [jobLabel] left the queue. The label stays taken while
  /// other jobs with it are still queued.
  void _releaseLabel(Object jobLabel) {
    final count = _map[jobLabel];
    if (count == null) return;
    if (count <= 1) {
      _map.remove(jobLabel);
    } else {
      _map[jobLabel] = count - 1;
    }
  }

  /// Reports an error that has no job future to fail: one thrown by an
  /// `onCancel` callback or by `retryIf`.
  ///
  /// It goes to [onError] when set, and to the current zone's uncaught
  /// error handler otherwise, or when [onError] itself throws, so it is
  /// never dropped silently and never escapes into queue internals.
  void _reportError(Object error, StackTrace stackTrace, Object? label) {
    final handler = onError;
    if (handler == null) {
      Zone.current.handleUncaughtError(error, stackTrace);
      return;
    }
    try {
      handler(error, label);
    } catch (e, s) {
      Zone.current.handleUncaughtError(e, s);
    }
  }
}
