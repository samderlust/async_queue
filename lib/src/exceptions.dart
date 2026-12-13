/// Thrown by `AsyncQueue.addJobThrow` when the queue is closed.
class ClosedQueueException implements Exception {
  final String message;
  ClosedQueueException(this.message);

  @override
  String toString() => 'ClosedQueueException: $message';
}

/// Thrown when adding a job whose label already exists and
/// `throwIfDuplicate` is enabled.
class DuplicatedLabelException implements Exception {
  final String message;
  DuplicatedLabelException(this.message);

  @override
  String toString() => 'DuplicatedLabelException: $message';
}

class InvalidJobLabelException implements Exception {
  final String message;
  InvalidJobLabelException(this.message);

  @override
  String toString() => 'InvalidJobLabelException: $message';
}

/// Completes the future returned by `addJob` when the queue is stopped
/// (via `stop()` or `clear()`) before that job finished.
class QueueStoppedException implements Exception {
  final String message;
  QueueStoppedException(this.message);

  @override
  String toString() => 'QueueStoppedException: $message';
}
