import 'dart:async';

import 'job_context.dart';

/// states of a job
enum JobState {
  ///pending
  pending,

  /// job is running
  running,

  ///job failed and removed from the queue
  failed,

  ///job done and removed from the queue
  done,

  ///job failed and pending retry
  pendingRetry,
}

/// The function a node runs for each attempt.
typedef NodeJob<T> = FutureOr<T> Function(JobContext ctx);

///AsyncNode
///
///single node in the queue that contain an async job
class AsyncNode<T> {
  final NodeJob<T> _job;

  /// Internal id, unique within a queue.
  final int id;

  /// Retry limit. For `addJob` jobs this is v3's `retryTime`, counted by
  /// `retry()`; for `add` jobs it is `retries`. `-1` means no limit.
  final int maxRetry;
  final Object? label;
  final String? description;
  final int priority;
  final Duration? retryDelay;

  /// `true` for jobs added with the deprecated `addJob`, which keep v3's
  /// retry rules (`retry()`, retry on every error).
  final bool isLegacy;

  /// Only for `add` jobs: which errors are retried. `null` retries all.
  final bool Function(Object error)? retryIf;
  final Completer<T> completer = Completer<T>();

  AsyncNode? next;

  /// Retries counted by `retry()` (legacy jobs only).
  int retryCount = 0;

  /// 0 for the first run, incremented before each retry.
  int attempt = 0;
  JobState state = JobState.pending;

  /// The context of the attempt that is running, if any.
  JobContextImpl? context;

  /// A future that completes when this job finishes with its result.
  Future<T> get future => completer.future;

  AsyncNode({
    required NodeJob<T> job,
    required this.id,
    required this.label,
    required this.isLegacy,
    this.description,
    this.maxRetry = 1,
    this.priority = 0,
    this.retryDelay,
    this.retryIf,
  }) : _job = job {
    // Prevent unhandled error if the future is never awaited
    completer.future.ignore();
  }

  /// Runs one attempt with a fresh [JobContext].
  Future<T> run(
    Object? previousResult,
    void Function(Object error, StackTrace stackTrace) onCancelCallbackError,
  ) async {
    state = JobState.running;
    final ctx = JobContextImpl(
      previousResult: previousResult,
      label: label,
      attempt: attempt,
      onCallbackError: onCancelCallbackError,
    );
    context = ctx;
    try {
      return await _job(ctx);
    } finally {
      ctx.end();
      if (identical(context, ctx)) context = null;
    }
  }

  void complete(Object? value) => completer.complete(value as T);

  void completeError(Object error, [StackTrace? stackTrace]) =>
      completer.completeError(error, stackTrace);

  @override
  String toString() {
    return 'AsyncNode(id: $id, maxRetry: $maxRetry, label: $label, description: $description, priority: $priority, attempt: $attempt)';
  }
}
