/// What `AsyncQueue.add` does when a job with the same label is already
/// waiting or running.
///
/// Only labels the caller passes are checked; jobs without a label are never
/// duplicates.
enum DuplicatePolicy {
  /// Queue the new job as a separate job. The default, as in v3.
  allow,

  /// Add no job and return the existing job's future instead.
  ///
  /// Throws an [ArgumentError] when the existing job's result type does not
  /// fit the new call's type, e.g. joining an `add<String>` with `add<int>`.
  join,

  /// Add no job; the returned future fails with a `DuplicateJobException`.
  drop,
}
