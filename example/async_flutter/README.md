# async_queue Flutter demos

A Flutter app that shows what `async_queue` does, one feature per screen, plus a realistic use case. Every screen has a live log of the queue's events.

| Screen | Shows |
| --- | --- |
| Basics | FIFO order, labels, `currentJobUpdate`, `stop()` cancelling the waiting job |
| Typed results | `add<T>` typed futures, chaining with `ctx.previousResult` |
| Retries | `retries`, `retryIf`, `retryDelay`, `ctx.attempt` |
| Priority & pause | `priority`, `pause()`, `resume()`, `stop()`, `size` / `isRunning` / `isPaused` |
| Duplicate labels | `onDuplicate`: `allow`, `join` and `drop` |
| Album upload (use case) | Resumable chunked uploads over a flaky network, offline mode, cancel all, upload-first priority, and a final publish step |

The backend is fake (`lib/shared/fake_api.dart`): requests take time, can be told to fail, and stop at once when their `CancelToken` is cancelled, like dio's.

## Run

```bash
flutter run
```

## Test

```bash
flutter test
```
