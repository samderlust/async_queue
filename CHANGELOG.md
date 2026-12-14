## 3.1.0-dev.1

> **Upgrading may fail your CI.** This release deprecates `addJob`, `addJobThrow`, `allowDuplicate` and `throwIfDuplicate`. Every use now shows a `deprecated_member_use` info. `flutter analyze` treats infos as errors by default, so a CI step that runs it will fail until you migrate those calls (see "Migrating from addJob" in the README) or run `flutter analyze --no-fatal-infos`. Nothing else breaks: the deprecated APIs behave exactly as in 3.0.1 until 4.0.0 removes them. A codemod, `async_queue_migrate`, is planned for 3.1.0.

This is a prerelease. Pub does not give it to apps on `^3.0.0` unless they ask for it, and its API may still change before 3.1.0.

### New Features
- **`add<T>`**: `Future<T> add<T>(FutureOr<T> Function(JobContext ctx) job, {label, description, priority, retries, retryDelay, retryIf})`. The result type is inferred from the job, so `await q.add((ctx) => api.getUser())` is a `User`.
- **`JobContext`**: each attempt gets a fresh context with `previousResult`, `label`, `attempt` (0 = first run), `isCancelled`, `onCancel(callback)` and `throwIfCancelled()`.
- **Cancellation on `stop()`**: `stop()` / `clear()` now also cancel the running job's context. `isCancelled` turns `true` and `onCancel` callbacks run once, so a job can cancel its HTTP request or leave its loop. Futures of unfinished jobs still fail with `QueueStoppedException`. Errors thrown by `onCancel` callbacks go to `onError`.
- **Retries for `add`**: opt-in (`retries: 0` by default; `-1` = no limit), with `retryIf` to choose which errors are retried. A retry starts only after the failed attempt has ended, so a job never overlaps itself.
- **`onDuplicate`**: new `AsyncQueue` / `AsyncQueue.autoStart` parameter taking `DuplicatePolicy.allow` (default), `join` (return the existing job's future; `ArgumentError` on a result type mismatch) or `drop` (the future fails with the new `DuplicateJobException`). Applies to `add` only; only labels you pass are checked.
- On a closed queue, `add`'s future fails with `ClosedQueueException` instead of completing with `null`.
- New exceptions: `JobCancelledException`, `DuplicateJobException`.
- `QueueEvent.jobId`: an internal id that every job has, labeled or not.

### Deprecated (removed in 4.0.0)
- `addJob`: use `add`. `q.addJob((prev) => f(prev))` becomes `q.add((ctx) => f(ctx.previousResult), retries: 1)`.
- `addJobThrow`: use `add`; a closed queue now fails the future instead of throwing.
- `allowDuplicate` / `throwIfDuplicate`: use `onDuplicate` with `add`.

### Notes
- `add` has no `timeout` parameter, on purpose: a queue timeout can't stop the job, only stop waiting for it, which breaks the order. Put the timeout on the I/O call (dio, `package:http`, `Future.timeout`). `addJob` keeps its `timeout` until 4.0.0.
- `addJob` is now a thin wrapper over the same internal path as `add`, so both share one queue, one order and one `previousResult` chain. Its behaviour is unchanged, including the timestamp label for unlabeled jobs.
- `retry()` only affects jobs added with `addJob`. Jobs added with `add` use `retries` and `retryIf`.
- Unlabeled `add` jobs have `jobLabel == null` in events and in `currentJobUpdate`; use `jobId` to tell them apart.
- Errors thrown by `onCancel` callbacks or by `retryIf` have no job future to fail. They go to `onError`, or to the current zone's uncaught error handler when there is no `onError` (or it throws).

### Bug Fixes
- `stop()` during a job's `retryDelay` no longer lets the old delay call `currentJobUpdate(null)` while a newer job runs (also in 3.0.1).
- a label shared by several queued jobs stays taken until the last of them finishes, so `addJob`'s duplicate check keeps seeing it.
- The Dart and Flutter examples use `add`. The Flutter example also checks `ctx.isCancelled`, so CLEAR no longer shows results of stopped jobs.

## 3.0.1

### Bug Fixes
- `stop()` / `clear()` now complete the futures of unfinished jobs (including the running one) with a new `QueueStoppedException`. Before, `await q.addJob(...)` could wait forever after a stop.
- calling `stop()` on an idle queue no longer makes the next `start()` exit without running any jobs.
- a job still running when `stop()` is called can no longer change the queue after it finishes (it used to be able to mark or remove a newly added job and emit a bogus `retryJob` event).
- `clear(callBack)` now calls the callback (it was ignored).
- a job that calls `retry()` and then throws is counted as one retry, not two.
- jobs added without a `label` are no longer treated as duplicates of each other. Their generated timestamp labels could collide (often on web, where the clock is in milliseconds), so with `allowDuplicate: false` a second unlabeled job was silently dropped, or threw `DuplicatedLabelException` with `throwIfDuplicate: true`. Only labels you pass are checked for duplicates now.
- exceptions now have a readable `toString()`, e.g. `ClosedQueueException: Closed Queue` instead of `Instance of 'ClosedQueueException'`.

### Docs
- add pub.dev badges to README.
- document `QueueStoppedException` and that timed-out jobs keep running in the background.

## 3.0.0

### New Features
- **`addJob` now returns a `Future`** — await the result of any individual job without relying on listeners. Works alongside `previousResult` without conflict.
- **Automatic retry on job exceptions** — jobs that throw are automatically retried up to `retryTime` times. Manual `retry()` still works for custom logic.
- **`onError` callback** — dedicated error handler on `AsyncQueue` and `AsyncQueue.autoStart` constructors, called with `(error, jobLabel)` on each failure.
- **Priority queue** — `addJob` accepts a `priority` parameter (default 0). Higher priority jobs are placed closer to the front. Same-priority jobs maintain FIFO order.
- **Pause / Resume** — `pause()` halts processing after the current job finishes without losing queued jobs. `resume()` continues. Adds `isPaused` getter and `queuePaused`/`queueResumed` events.
- **Retry with delay** — `addJob` accepts a `retryDelay` Duration to wait between retry attempts. Works with both auto-retry and manual `retry()`.
- **Job timeout** — `addJob` accepts a `timeout` Duration. Jobs exceeding the timeout throw `TimeoutException`, triggering auto-retry like any other exception.
- **`isRunning` getter** — exposes queue running state.
- add `QueueEventType.jobError`, `QueueEventType.queuePaused`, `QueueEventType.queueResumed` events

### Bug Fixes
- fix post-increment bug in duplicate label tracking (value was never actually incremented)
- fix null crash when `retry()` is called on an empty queue
- fix `_previousResult` leaking across separate `start()` runs
- fix `addJobThrow` label parameter type from `String?` to `Object?` to match `addJob`
- fix `_isForcedStop` flag now properly cleared after `start()` loop exits instead of immediately in `stop()`
- fix failed nodes after auto-retry limit never being removed from queue (caused infinite loop)

### Code Cleanup
- sync `AsyncQueueInterface` signatures with actual implementation
- remove dead commented-out code (`list()`, `getJobInfo()`) from source and interface
- remove unused imports and stray `print()` calls from tests

### Tests
- add test coverage for `addJob` returning `Future` (result, chaining, autoStart, previousResult, closed queue)
- add test coverage for `AsyncQueue.autoStart()` (execution order, late adds, events, stop)
- add tests for `onError` callback, priority ordering, pause/resume, retry delay, and job timeout
- add meaningful job label assertions in event tests
- clean up `async_queue_info_test.dart` with actual assertions

## 2.0.2

- fix wrong job label on `QueueEventType.newJobAdded`

## 2.0.1

- fix issue that queue listener return wrong job label

## 2.0.0

- add Flutter example
- add `allowDuplicate` default to true.
- add `throwIfDuplicate` default to false.
- change `AsyncJob = Function(PreviousResult previousResult)`. This allows you to access the previous job's result when adding new job.
- remove `list`, `getJobInfo`, and `addNode` from version `2.0.0-dev.1` as not needed.
- hide `AsyncNode`
- remove `JobInfo`
- change job label type from `String` to `Object`
- add current running job label `CurrentJobUpdater` to notify every time a job is running

## 2.0.0-dev.3

- change job label type from `String` to `Object`
- add current running job label `CurrentJobUpdater` to notify every time a job is running

## 2.0.0-dev.2

- add Flutter example
- add `allowDuplicate` default to true.
- add `throwIfDuplicate` default to false.
- change `AsyncJob = Function(PreviousResult previousResult)`. This allows you to access the previous job's result when adding new job.
- remove `list`, `getJobInfo`, and `addNode` from version `2.0.0-dev.1` as not needed.
- hide `AsyncNode`
- remove `JobInfo`

## 2.0.0-dev.1

- option to add the job that failed back in to the queue. (last position)
- expose [AsyncNode]
- [addNode] on [AsyncQueue]

## 1.3.0

- option to add `label` and `description` when adding job
- [label] need to be unique unless [DuplicatedLabelException] will throw.
- in [AsyncQueue.addJob] if provide `retryTime = -1` will make the job retry infinitely until it success. You still have to explicitly call `retry`. Be careful when using this option.
- emit event when job hits its max retry limit [QueueEventType.retryLimitReached]
- add [AsyncQueue.list] and [AsyncQueue.getJobInfo] to retrieve the jobs info event when queue finished
- add [AsyncQueue.clear] to clear the info list and also stop the queue if it's running

## 1.2.0

- add `stop()` to stop and remove all remaining jobs in the queue
- add `retry()` to retry the job, default to 1 time, but user can set as many time as they want
- remove `{bool forceStop = false}` in `close()` since we now have `stop` method
- fix typo
- add test cases

## 1.1.1

- add Flutter use cases into README

## 1.1.0

- [breaking change] remove `beforeListener` and `afterListener`. One listener will emit `event` with type.
- add `close({bool forceStop = false})` close the queue so that no more job can be added. [forceStop] if true, all remain jobs will be canceled
- `addJobThrow` Add new job in to the queue if the queue is closed, throw [ClosedQueueException]
- add test cases

## 1.0.0

- (Normal Queue) Add multiple jobs into queue before firing
- (Auto Queue) Firing job as soon as any job is added to the queue
- (Both) Option to add queue listener that happens before or after execute every job
