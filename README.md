# async_queue
[![pub package](https://img.shields.io/pub/v/async_queue.svg)](https://pub.dev/packages/async_queue)
[![pub points](https://img.shields.io/pub/points/async_queue)](https://pub.dev/packages/async_queue/score)
[![style: lints](https://img.shields.io/badge/style-lints-0175C2.svg)](https://pub.dev/packages/lints)
[![platform: Dart | Flutter](https://img.shields.io/badge/platform-Dart%20%7C%20Flutter-blue.svg)](https://pub.dev/packages/async_queue)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-FFDD00?logo=buymeacoffee&logoColor=black)](https://www.buymeacoffee.com/samderlust)

Ensure your list of async tasks executes in order, one after the other — FIFO, with priorities, retries, cancellation, and pause/resume.

## What's new in 3.1.0-dev.1 (prerelease)

- **`add<T>`**: a typed replacement for `addJob`. `await q.add((ctx) => api.getUser())` gives you a `User`, not a `dynamic`.
- **`JobContext`**: every job gets a `ctx` with `previousResult`, `label`, `attempt`, and a cancel signal (`isCancelled`, `onCancel`, `throwIfCancelled`).
- **Real cancellation on `stop()`**: the running job's context is cancelled, so it can abort its HTTP request or loop.
- **`retryIf`**: retry only the errors worth retrying. Retries are opt-in (`retries: 0` by default), and a retry never overlaps the failed attempt.
- **`onDuplicate`**: `DuplicatePolicy.allow` / `join` / `drop` for labeled jobs.
- **Deprecated**: `addJob`, `addJobThrow`, `allowDuplicate` and `throwIfDuplicate`. They keep working exactly as in 3.0.1 until 4.0.0. See [Migrating from addJob](#migrating-from-addjob).

> **Heads-up for CI:** the deprecations show up as infos in `dart analyze` / `flutter analyze`. `flutter analyze` fails on infos by default, so a CI that runs it will fail after upgrading until you migrate (or pass `--no-fatal-infos`).

## Why `add` instead of `addJob`?

The same job, written both ways:

```dart
// addJob (3.0)
final result = await q.addJob((prev) => api.getUser(), retryTime: 3);
final user = result as User; // Future<dynamic>: cast by hand, typos found at runtime

// add (3.1)
final user = await q.add((ctx) => api.getUser(), retries: 3); // Future<User>
```

| | `addJob` | `add` |
| --- | --- | --- |
| **Result type** | `Future<dynamic>`; you cast | `Future<T>`, inferred from the job |
| **Stopping** | `stop()` can't reach the running job; it keeps working in the background | `ctx.isCancelled`, `ctx.onCancel`, `ctx.throwIfCancelled()` let the job abort its request or loop |
| **Retries** | On by default: every failure is retried once, a failed payment or POST included | Off by default; `retries` and `retryIf` say exactly which errors are retried |
| **Timeouts** | `timeout:` stops waiting but not the job, so the next job can run alongside it | No queue timeout; set it on the call that does the work, where it really cancels |
| **Duplicate labels** | Queue-wide bools; a duplicate's future quietly gives `null` (or throws, with `throwIfDuplicate`) | `onDuplicate`: `allow`, `join` (share the running job's future) or `drop` (fails with `DuplicateJobException`) |
| **Retry from inside a job** | `q.retry()`, a call on the queue | `throw`; the error decides, through `retryIf` |
| **What the job sees** | the previous result | `ctx`: previous result, label, attempt number and the cancel signal |

In short: `add` lets the compiler check what a job returns, and gives you control over what happens to a job when it fails or the queue stops. `addJob` stays until 4.0.0, and both share one queue, so you can migrate one call at a time ([see below](#migrating-from-addjob)).

## Installing and import the library:

Add the library to your pubspec.yaml dependencies:

```yaml
dependencies:
  async_queue: ^3.1.0-dev.1
```

Then import it wherever you want to use it:

```dart
import 'package:async_queue/async_queue.dart';
```

## Usage

### 1. Normal queue

Jobs wait until you call `start()`.

```dart
final q = AsyncQueue();
q.add((ctx) => Future.delayed(const Duration(seconds: 1), () => print("1")));
q.add((ctx) => Future.delayed(const Duration(seconds: 4), () => print("2")));
q.add((ctx) => Future.delayed(const Duration(seconds: 2), () => print("3")));

await q.start(); // prints 1, 2, 3
```

### 2. Auto-start queue

Jobs start as soon as they are added; later jobs wait their turn.

```dart
final q = AsyncQueue.autoStart();
q.add((ctx) => Future.delayed(const Duration(seconds: 2), () => print("1")));
q.add((ctx) => Future.delayed(const Duration(seconds: 0), () => print("2")));
// prints 1, then 2
```

### Typed results

`add<T>` returns a `Future<T>`. Dart infers `T` from the job, no annotation needed.

```dart
final q = AsyncQueue.autoStart();

final User user = await q.add((ctx) => api.getUser());
final count = await q.add((ctx) async => 42); // int
```

`add<User>(...)` also works. Write the type when the job returns `dynamic` (for example `jsonDecode`), when its branches return different types, or when you want a wider type than the job's.

| Parameter | Default | Meaning |
| --- | --- | --- |
| `label` | none | Key for duplicate checks and events. Unlabeled jobs are never duplicates. |
| `priority` | `0` | Higher runs first; FIFO within a priority. |
| `retries` | `0` | Extra attempts after the first when the job throws; `-1` = no limit. |
| `retryDelay` | none | Wait between attempts. |
| `retryIf` | retry all | Which errors are retried. |
| `description` | none | Free text for your own use. |

### The job context

Each attempt gets a fresh `JobContext`:

```dart
q.add((ctx) {
  ctx.previousResult; // result of the job that ran before this one
  ctx.label;          // the label you passed, or null
  ctx.attempt;        // 0 = first run, 1 = first retry, ...
  ctx.isCancelled;    // true once stop() is called
  ctx.onCancel(() {}); // runs when the queue is stopped
  ctx.throwIfCancelled(); // throws JobCancelledException
  return ...;
});
```

`previousResult` follows run order: with priorities it is the result of whichever job ran last. Awaiting each job's own future is usually clearer.

### Update shared state inside the job

The queue starts the next job as soon as one finishes, before code that awaits the finished job's future runs. So if a later job reads state, set that state inside the job, not after `await`:

```dart
// ❌ the publish job may run before `done` is set
q.add((ctx) async => upload(photo)).then((_) => photo.done = true);
q.add((ctx) async => publish(photos.where((p) => p.done)));

// ✅ the upload job marks its own photo done before it ends
q.add((ctx) async {
  await upload(photo);
  photo.done = true;
});
q.add((ctx) async => publish(photos.where((p) => p.done)));
```

### Cancelling with stop()

`stop()` (and `clear()`) removes every job. Futures of jobs that did not finish, including the running one, fail with `QueueStoppedException`. The running job's context is cancelled, so the job can stop its own work:

```dart
// A network call: stop() cancels the request
final posts = q.add((ctx) {
  final token = CancelToken();
  ctx.onCancel(() => token.cancel());
  return dio.get('/posts', cancelToken: token);
});

// A long loop: stop between steps
q.add((ctx) async {
  for (final file in files) {
    ctx.throwIfCancelled();
    await upload(file);
  }
});

q.stop();
try {
  await posts;
} on QueueStoppedException {
  // stopped before it finished
}
```

Dart can't kill a running `Future`: a job that never looks at `ctx` keeps running in the background after `stop()`. Its result is ignored.

### Retries

Retrying is opt-in. A retry starts only after the failed attempt has ended, so a job never runs alongside itself.

```dart
final data = await q.add(
  (ctx) => api.fetchData(),
  retries: 3,
  retryDelay: const Duration(seconds: 2),
  retryIf: (e) => e is SocketException, // don't retry a 401
);
```

When the retries run out, the future fails with the job's last error.

### Timeouts

`add` has no `timeout` parameter, on purpose. A queue-level timeout can't stop the job, it can only stop waiting for it, so the next job (or a retry) would run while the old one still works. Put the timeout on the call that does the work, where it really cancels:

```dart
q.add((ctx) => dio.get('/report',
    options: Options(receiveTimeout: const Duration(seconds: 5))));

// or, for anything else
q.add((ctx) => work().timeout(const Duration(seconds: 5)));
```

### Duplicate labels

`onDuplicate` decides what `add` does when a job with the same label is waiting or running:

| Policy | Second `add` with the same label |
| --- | --- |
| `DuplicatePolicy.allow` (default) | Queued as a separate job |
| `DuplicatePolicy.join` | Returns the existing job's future; no new job. Throws `ArgumentError` if the result types don't match |
| `DuplicatePolicy.drop` | Its future fails with `DuplicateJobException` |

```dart
final q = AsyncQueue.autoStart(onDuplicate: DuplicatePolicy.join);
final a = q.add((ctx) => api.getUser(), label: 'user');
final b = q.add((ctx) => api.getUser(), label: 'user'); // same future as a
```

### Closed queue

After `close()`, the future of a new `add` fails with `ClosedQueueException`.

### onError callback

Handle errors at the queue level. It is called on every failed attempt, and for errors thrown by `onCancel` callbacks or by `retryIf`. Those two have no job future to fail, so without `onError` (or if it throws) they go to the current zone's uncaught error handler.

```dart
final q = AsyncQueue(
  onError: (error, jobLabel) => print('Job $jobLabel failed: $error'),
);
```

### Priority

```dart
q.add((ctx) => lowPriorityTask(), priority: 1);
q.add((ctx) => highPriorityTask(), priority: 10); // runs first
```

### Pause / Resume

Unlike `stop()`, `pause()` keeps all queued jobs:

```dart
q.pause();  // current job finishes, no new jobs start
q.resume(); // picks up where it left off
```

### Queue listener

```dart
q.addQueueListener((event) => print(event));
```

Each job event carries `jobLabel` (when you gave one) and `jobId`, an internal id every job has.

## Migrating from addJob

`addJob` keeps working exactly as in 3.0.1 and is removed in 4.0.0. Migrating a job is one line:

```dart
// before
q.addJob((prev) => fetch(prev));
// after (same behaviour, v3's retry default kept)
q.add((ctx) => fetch(ctx.previousResult), retries: 1);
```

| v3 code | 3.1 code | Same behaviour? |
| --- | --- | --- |
| `q.addJob((prev) => f(prev))` | `q.add((ctx) => f(ctx.previousResult), retries: 1)` | Yes |
| `q.addJob((_) => f())` | `q.add((ctx) => f(), retries: 1)` | Yes |
| `q.addJob(myJob)` | `q.add((ctx) => myJob(ctx.previousResult), retries: 1)` | Yes |
| `retryTime: n` | `retries: n` | Yes |
| `timeout: d` | `q.add((ctx) => Future(() => f(ctx.previousResult)).timeout(d))` | Yes, now visible at the call |
| `addJobThrow(...)` | `add(...)` | No: a closed queue gives a failed future, not a synchronous throw |
| `q.retry()` inside a job | `throw` an error, plus `retryIf` | No: `retry()` has no effect on `add` jobs |
| `AsyncQueue(allowDuplicate: false)` | `AsyncQueue(onDuplicate: DuplicatePolicy.drop)` | No: the duplicate's future fails instead of returning `null` |

Notes:
- Jobs added with `add` and `addJob` share one queue, one order and one `previousResult` chain, so you can migrate one call at a time.
- `allowDuplicate` / `throwIfDuplicate` only apply to `addJob`; `onDuplicate` only applies to `add`.
- A codemod, `async_queue_migrate`, that rewrites these calls for you is planned for 3.1.0.

## Flutter use cases

The [Flutter example](example/async_flutter) is a set of demos, one per feature, plus a full use case: a resumable album upload over a flaky network, with upload-first priority, offline mode as pause/resume, cancel all, and a publish step that runs last.

When a widget owns a queue, stop it in `dispose()`. `stop()` calls your listener and `currentJobUpdate` callbacks right away, while the widget still counts as mounted, so replace them first:

```dart
@override
void dispose() {
  _queue
    ..addQueueListener((_) {})
    ..currentJobUpdate((_) {})
    ..stop();
  super.dispose();
}
```


This package is useful when several widgets, on one screen or across screens, make async requests that depend on each other. For example:

- To make one request from a widget wait for another request from another widget to finish.
- To avoid multiple requests from the front end hitting the backend in a short time, which would confuse the backend.

```dart
final aQ = AsyncQueue.autoStart();

@override
Widget build(BuildContext context) {
  return Scaffold(
    body: Column(
      children: [
        TextButton(
          onPressed: () => aQ.add((ctx) => saveDraft()),
          child: const Text('Save'),
        ),
        TextButton(
          onPressed: () => aQ.add((ctx) => publish()), // waits for Save
          child: const Text('Publish'),
        ),
      ],
    ),
  );
}
```

## Appreciate Your Feedbacks and Contributes

If you find anything need to be improve or want to request a feature. Please go ahead and create an issue in the [Github](https://github.com/samderlust/async_queue) repo
