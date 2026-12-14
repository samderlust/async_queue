import 'exceptions.dart';

/// What a job added with `AsyncQueue.add` receives when it runs.
///
/// Each attempt (the first run and every retry) gets a fresh context, so a
/// late result or callback from an old attempt never affects a newer one.
abstract class JobContext {
  /// The result of the job that ran before this one in the queue, or `null`
  /// if this is the first job of a run.
  ///
  /// With priorities this is the job that ran last, not necessarily the one
  /// added last. Prefer awaiting each job's own future for results.
  Object? get previousResult;

  /// The label passed to `add`, or `null` if none was given.
  Object? get label;

  /// 0 for the first run, 1 for the first retry, and so on.
  int get attempt;

  /// `true` once the queue was stopped while this attempt was running.
  bool get isCancelled;

  /// Registers [callback] to run when this attempt is cancelled, for example
  /// to cancel an HTTP request through its cancel token.
  ///
  /// If the attempt is already cancelled, [callback] runs right away.
  /// Callbacks are dropped when the attempt ends. If a callback throws, the
  /// other callbacks still run, and the error goes to the queue's `onError`,
  /// or to the current zone's uncaught error handler without one.
  void onCancel(void Function() callback);

  /// Throws a [JobCancelledException] if [isCancelled] is `true`.
  ///
  /// Call it between the steps of a long job to stop early.
  void throwIfCancelled();
}

/// The queue's implementation of [JobContext]. Not exported.
class JobContextImpl implements JobContext {
  JobContextImpl({
    required this.previousResult,
    required this.label,
    required this.attempt,
    required void Function(Object error, StackTrace stackTrace) onCallbackError,
  }) : _onCallbackError = onCallbackError;

  @override
  final Object? previousResult;

  @override
  final Object? label;

  @override
  final int attempt;

  final void Function(Object error, StackTrace stackTrace) _onCallbackError;

  List<void Function()>? _callbacks = [];
  bool _isCancelled = false;

  @override
  bool get isCancelled => _isCancelled;

  @override
  void onCancel(void Function() callback) {
    if (_isCancelled) {
      _runCallback(callback);
      return;
    }
    // Ended attempts keep no callbacks.
    _callbacks?.add(callback);
  }

  @override
  void throwIfCancelled() {
    if (_isCancelled) {
      throw JobCancelledException(
          'Job was cancelled because the queue stopped');
    }
  }

  /// Marks the attempt cancelled and runs its callbacks once.
  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final callbacks = _callbacks;
    _callbacks = null;
    if (callbacks == null) return;
    for (final callback in callbacks) {
      _runCallback(callback);
    }
  }

  /// Called when the attempt ends: drops callbacks that never ran.
  void end() => _callbacks = null;

  void _runCallback(void Function() callback) {
    try {
      callback();
    } catch (e, s) {
      _onCallbackError(e, s);
    }
  }
}
