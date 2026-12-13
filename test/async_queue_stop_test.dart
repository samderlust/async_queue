import 'package:async_queue/async_queue.dart';
import 'package:test/test.dart';

void main() {
  group('stop / clear', () {
    test('stop completes pending job futures with QueueStoppedException',
        () async {
      final q = AsyncQueue();
      final f1 = q.addJob((_) async {
        await Future.delayed(const Duration(milliseconds: 50));
        return 1;
      });
      final f2 = q.addJob((_) async => 2);
      q.start();
      await Future.delayed(const Duration(milliseconds: 10));
      q.stop();

      await expectLater(f1, throwsA(isA<QueueStoppedException>()));
      await expectLater(f2, throwsA(isA<QueueStoppedException>()));
    });

    test('stop before start completes queued futures', () async {
      final q = AsyncQueue();
      final f = q.addJob((_) async => 1);
      q.stop();
      await expectLater(f, throwsA(isA<QueueStoppedException>()));
      expect(q.size, 0);
    });

    test('clear completes pending job futures', () async {
      final q = AsyncQueue();
      final f = q.addJob((_) async => 1);
      q.clear();
      await expectLater(f, throwsA(isA<QueueStoppedException>()));
    });

    test('stop on idle queue does not swallow the next start', () async {
      final q = AsyncQueue();
      q.stop();

      var ran = false;
      final f = q.addJob((_) async {
        ran = true;
        return 'ok';
      });
      await q.start();

      expect(ran, isTrue);
      expect(await f, 'ok');
      expect(q.size, 0);
    });

    test('autoStart: job added after stop runs and old job does not leak',
        () async {
      final q = AsyncQueue.autoStart();
      final events = <QueueEventType>[];
      q.addQueueListener((e) => events.add(e.type));

      q.addJob((_) async {
        await Future.delayed(const Duration(milliseconds: 50));
        return 'old';
      }, label: 'old');
      await Future.delayed(const Duration(milliseconds: 10));
      q.stop();
      events.clear();

      final f = q.addJob((_) async => 'new', label: 'new');
      expect(await f, 'new');

      // let the stale job finish
      await Future.delayed(const Duration(milliseconds: 80));
      expect(events, isNot(contains(QueueEventType.retryJob)));
      expect(q.size, 0);
      expect(q.isRunning, isFalse);
    });

    test('clear forwards the callback to stop', () {
      final q = AsyncQueue();
      var called = false;
      q.clear(() => called = true);
      expect(called, isTrue);
    });
  });

  group('retry counting', () {
    test('manual retry() followed by throw counts as one retry', () async {
      final q = AsyncQueue();
      var runs = 0;
      final f = q.addJob((_) async {
        runs++;
        q.retry();
        throw Exception('fail');
      }, retryTime: 2);
      await q.start();

      // 1 initial run + 2 retries
      expect(runs, 3);
      await expectLater(f, throwsA(isA<Exception>()));
    });
  });

  group('exceptions', () {
    test('toString includes type and message', () {
      expect(ClosedQueueException('Closed Queue').toString(),
          'ClosedQueueException: Closed Queue');
      expect(DuplicatedLabelException('dup').toString(),
          'DuplicatedLabelException: dup');
      expect(InvalidJobLabelException('bad').toString(),
          'InvalidJobLabelException: bad');
      expect(QueueStoppedException('stopped').toString(),
          'QueueStoppedException: stopped');
    });
  });
}
