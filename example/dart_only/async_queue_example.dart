import 'package:async_queue/async_queue.dart';

void main() async {
  await normalQ();
  await autoQ();
  await typedResults();
  await cancelOnStop();
}

/// Jobs wait until start() is called, then run one after the other.
Future<void> normalQ() async {
  final q = AsyncQueue();

  q.addQueueListener((event) => print(event));

  q.add((ctx) => Future.delayed(
      const Duration(milliseconds: 100), () => print("normalQ: 1")));
  q.add((ctx) => Future.delayed(
      const Duration(milliseconds: 400), () => print("normalQ: 2")));
  q.add((ctx) => Future.delayed(
      const Duration(milliseconds: 200), () => print("normalQ: 3")));

  await q.start();
}

/// Jobs start as soon as they are added; later jobs wait their turn.
Future<void> autoQ() async {
  final q = AsyncQueue.autoStart();

  q.add((ctx) => Future.delayed(
      const Duration(milliseconds: 300), () => print("AutoQ: 1")));
  q.add((ctx) =>
      Future.delayed(const Duration(milliseconds: 0), () => print("AutoQ: 2")));
  await q.add((ctx) => Future.delayed(
      const Duration(milliseconds: 100), () => print("AutoQ: 3")));
}

/// Each add() returns a typed Future; ctx.previousResult chains jobs.
Future<void> typedResults() async {
  final q = AsyncQueue.autoStart();

  final first = q.add((ctx) async => 1);
  final second = q.add((ctx) async => (ctx.previousResult as int) + 1);
  final label = q.add((ctx) async => 'result #${ctx.previousResult}');

  final int a = await first;
  final int b = await second;
  final String c = await label;
  print('$a $b $c'); // 1 2 result #2

  // Retry only the errors worth retrying.
  var calls = 0;
  final flaky = await q.add((ctx) {
    calls++;
    if (ctx.attempt < 2) throw StateError('try again');
    return 'succeeded on attempt ${ctx.attempt}';
  }, retries: 3, retryIf: (e) => e is StateError);
  print('$flaky after $calls calls');
}

/// stop() cancels the running job's context.
Future<void> cancelOnStop() async {
  final q = AsyncQueue.autoStart();

  final upload = q.add((ctx) async {
    var sent = 0;
    for (var chunk = 0; chunk < 100; chunk++) {
      ctx.throwIfCancelled();
      await Future.delayed(const Duration(milliseconds: 10));
      sent++;
    }
    return sent;
  });

  await Future.delayed(const Duration(milliseconds: 50));
  q.stop();

  try {
    await upload;
  } on QueueStoppedException {
    print('upload stopped');
  }
}
