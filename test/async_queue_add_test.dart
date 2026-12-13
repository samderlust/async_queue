import 'dart:async';

import 'package:async_queue/async_queue.dart';
import 'package:test/test.dart';

Future<void> _tick([int ms = 10]) => Future.delayed(Duration(milliseconds: ms));

void main() {
  group('add<T> types', () {
    test('infers T from the job', () async {
      final q = AsyncQueue.autoStart();
      final asyncInt = q.add((ctx) async => 42);
      final syncString = q.add((ctx) => 'sync');

      expect(asyncInt, isA<Future<int>>());
      expect(syncString, isA<Future<String>>());

      final int n = await asyncInt;
      final String s = await syncString;
      expect(n, 42);
      expect(s, 'sync');
    });

    test('a void job completes with null', () async {
      final q = AsyncQueue.autoStart();
      var ran = false;
      await q.add((ctx) async {
        ran = true;
      });
      expect(ran, isTrue);
    });
  });

  group('add<T> chaining', () {
    test('ctx.previousResult is the previous job result', () async {
      final q = AsyncQueue();
      final seen = <Object?>[];
      q.add((ctx) {
        seen.add(ctx.previousResult);
        return 1;
      });
      q.add((ctx) async {
        seen.add(ctx.previousResult);
        return (ctx.previousResult as int) + 1;
      });
      final last = q.add((ctx) => (ctx.previousResult as int) * 10);

      await q.start();
      expect(seen, [null, 1]);
      expect(await last, 20);
    });

    test('add and addJob share one order and one previousResult chain',
        () async {
      final q = AsyncQueue();
      final order = <String>[];
      q.add((ctx) {
        order.add('add');
        return 'a';
      });
      q.addJob((prev) {
        order.add('addJob');
        return '${prev}b';
      });
      final last = q.add((ctx) {
        order.add('add');
        return '${ctx.previousResult}c';
      });

      await q.start();
      expect(order, ['add', 'addJob', 'add']);
      expect(await last, 'abc');
    });

    test('ctx.label is the label passed to add', () async {
      final q = AsyncQueue.autoStart();
      expect(await q.add((ctx) => ctx.label, label: 'mine'), 'mine');
      expect(await q.add((ctx) => ctx.label), isNull);
    });
  });

  group('add<T> retries', () {
    test('no retry by default', () async {
      final q = AsyncQueue.autoStart();
      var runs = 0;
      final f = q.add<int>((ctx) {
        runs++;
        throw StateError('fail');
      });
      await expectLater(f, throwsA(isA<StateError>()));
      expect(runs, 1);
    });

    test('retries the given number of times, with the attempt number',
        () async {
      final q = AsyncQueue.autoStart();
      final attempts = <int>[];
      final f = q.add<int>((ctx) {
        attempts.add(ctx.attempt);
        throw StateError('fail');
      }, retries: 2);
      await expectLater(f, throwsA(isA<StateError>()));
      expect(attempts, [0, 1, 2]);
    });

    test('succeeds on a retry', () async {
      final q = AsyncQueue.autoStart();
      final f = q.add((ctx) {
        if (ctx.attempt < 2) throw StateError('not yet');
        return 'ok';
      }, retries: 5);
      expect(await f, 'ok');
    });

    test('retryIf limits which errors are retried', () async {
      final q = AsyncQueue.autoStart();
      final seen = <Object>[];
      var runs = 0;
      final f = q.add<int>(
          (ctx) {
            runs++;
            if (runs == 1) throw StateError('transient');
            throw const FormatException('permanent');
          },
          retries: 5,
          retryIf: (e) {
            seen.add(e);
            return e is StateError;
          });

      await expectLater(f, throwsA(isA<FormatException>()));
      expect(runs, 2);
      expect(seen, [isA<StateError>(), isA<FormatException>()]);
    });

    test('retries: -1 retries until the job succeeds', () async {
      final q = AsyncQueue.autoStart();
      var runs = 0;
      final f = q.add((ctx) {
        runs++;
        if (runs < 20) throw StateError('fail');
        return runs;
      }, retries: -1);
      expect(await f, 20);
    });

    test('retryLimitReached is emitted when retries run out', () async {
      final q = AsyncQueue.autoStart();
      final events = <QueueEventType>[];
      q.addQueueListener((e) => events.add(e.type));
      final f = q.add<void>((ctx) => throw StateError('x'), retries: 1);
      await expectLater(f, throwsA(isA<StateError>()));
      expect(events.where((e) => e == QueueEventType.retryJob).length, 1);
      expect(events, contains(QueueEventType.retryLimitReached));
    });

    test('a retry never overlaps the failed attempt', () async {
      final q = AsyncQueue.autoStart();
      var running = 0;
      var maxRunning = 0;
      final starts = <DateTime>[];
      final ends = <DateTime>[];

      final f = q.add<int>((ctx) async {
        running++;
        if (running > maxRunning) maxRunning = running;
        starts.add(DateTime.now());
        await _tick(30);
        ends.add(DateTime.now());
        running--;
        throw StateError('fail ${ctx.attempt}');
      }, retries: 2, retryDelay: const Duration(milliseconds: 5));

      await expectLater(f, throwsA(isA<StateError>()));
      expect(maxRunning, 1);
      expect(starts.length, 3);
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i].isBefore(ends[i - 1]), isFalse);
      }
    });

    test('q.retry() has no effect on add jobs', () async {
      final q = AsyncQueue.autoStart();
      var runs = 0;
      final f = q.add((ctx) {
        runs++;
        q.retry();
        return runs;
      });
      expect(await f, 1);
      expect(runs, 1);
    });

    test('negative retries other than -1 are rejected', () {
      final q = AsyncQueue();
      expect(() => q.add((ctx) => 1, retries: -2), throwsArgumentError);
    });
  });

  group('add<T> cancellation on stop()', () {
    test('a job that checks isCancelled stops early', () async {
      final q = AsyncQueue.autoStart();
      var steps = 0;
      final done = Completer<bool>();
      final f = q.add((ctx) async {
        while (!ctx.isCancelled) {
          steps++;
          await _tick(5);
        }
        done.complete(ctx.isCancelled);
        return steps;
      });
      final pending = q.add((ctx) => 'never');

      await _tick(30);
      q.stop();

      await expectLater(f, throwsA(isA<QueueStoppedException>()));
      await expectLater(pending, throwsA(isA<QueueStoppedException>()));
      expect(await done.future.timeout(const Duration(seconds: 1)), isTrue);
      final stepsAtStop = steps;
      await _tick(30);
      expect(steps, stepsAtStop);
    });

    test('onCancel callbacks run once and can abort the work', () async {
      final q = AsyncQueue.autoStart();
      var cancelCalls = 0;
      final request = Completer<String>(); // stands in for an HTTP request
      final aborted = Completer<void>();

      final f = q.add((ctx) async {
        ctx.onCancel(() {
          cancelCalls++;
          request.completeError(StateError('request cancelled'));
        });
        try {
          return await request.future;
        } catch (_) {
          aborted.complete();
          rethrow;
        }
      });

      await _tick();
      q.stop();

      await expectLater(f, throwsA(isA<QueueStoppedException>()));
      await aborted.future.timeout(const Duration(seconds: 1));
      expect(cancelCalls, 1);
    });

    test('throwIfCancelled throws JobCancelledException after stop', () async {
      final q = AsyncQueue.autoStart();
      final thrown = Completer<Object>();
      q.add((ctx) async {
        ctx.throwIfCancelled(); // not cancelled yet: no throw
        await _tick(20);
        try {
          ctx.throwIfCancelled();
        } catch (e) {
          thrown.complete(e);
        }
      });
      await _tick();
      q.stop();
      expect(await thrown.future, isA<JobCancelledException>());
    });

    test('onCancel after cancel runs right away', () async {
      final q = AsyncQueue.autoStart();
      final late = Completer<void>();
      q.add((ctx) async {
        await _tick(20);
        ctx.onCancel(late.complete);
      });
      await _tick();
      q.stop();
      await late.future.timeout(const Duration(seconds: 1));
    });

    test('an onCancel callback that throws goes to onError', () async {
      final errors = <Object>[];
      final q = AsyncQueue.autoStart(onError: (e, _) => errors.add(e));
      var secondRan = false;
      q.add((ctx) async {
        ctx.onCancel(() => throw StateError('callback'));
        ctx.onCancel(() => secondRan = true);
        await _tick(30);
      });
      await _tick();
      q.stop();
      expect(errors, [isA<StateError>()]);
      expect(secondRan, isTrue);
    });

    test('callbacks of a finished attempt never run', () async {
      final q = AsyncQueue.autoStart();
      var called = false;
      await q.add((ctx) => ctx.onCancel(() => called = true));
      final f = q.add((ctx) => _tick(30));
      await _tick();
      q.stop();
      await expectLater(f, throwsA(isA<QueueStoppedException>()));
      expect(called, isFalse);
    });

    test('each attempt gets a fresh context', () async {
      final q = AsyncQueue.autoStart();
      final contexts = <JobContext>[];
      final f = q.add((ctx) {
        contexts.add(ctx);
        if (ctx.attempt == 0) throw StateError('again');
        return 'ok';
      }, retries: 1);
      expect(await f, 'ok');
      expect(contexts.length, 2);
      expect(identical(contexts[0], contexts[1]), isFalse);
    });

    test('stop during a retry delay starts no new attempt', () async {
      final q = AsyncQueue.autoStart();
      var runs = 0;
      final f = q.add<int>((ctx) {
        runs++;
        throw StateError('fail');
      }, retries: 3, retryDelay: const Duration(milliseconds: 50));
      await _tick(20);
      q.stop();
      await expectLater(f, throwsA(isA<QueueStoppedException>()));
      await _tick(80);
      expect(runs, 1);
    });

    test('the queue keeps working after stop()', () async {
      final q = AsyncQueue.autoStart();
      q.add((ctx) => _tick(30));
      await _tick();
      q.stop();
      expect(await q.add((ctx) => 'after'), 'after');
    });
  });

  group('add<T> labels and duplicates', () {
    test('allow (default) queues jobs with the same label', () async {
      final q = AsyncQueue();
      final a = q.add((ctx) => 1, label: 'x');
      final b = q.add((ctx) => 2, label: 'x');
      expect(q.size, 2);
      await q.start();
      expect(await a, 1);
      expect(await b, 2);
    });

    test('drop fails the duplicate with DuplicateJobException', () async {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.drop);
      final a = q.add((ctx) => 1, label: 'x');
      final b = q.add((ctx) => 2, label: 'x');
      expect(q.size, 1);
      await expectLater(
        b,
        throwsA(
            isA<DuplicateJobException>().having((e) => e.label, 'label', 'x')),
      );
      await q.start();
      expect(await a, 1);
    });

    test('join returns the existing future and runs the job once', () async {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.join);
      var runs = 0;
      final a = q.add((ctx) {
        runs++;
        return 'user';
      }, label: 'user');
      final b = q.add((ctx) {
        runs++;
        return 'other';
      }, label: 'user');
      expect(q.size, 1);
      await q.start();
      expect(await a, 'user');
      expect(await b, 'user');
      expect(runs, 1);
    });

    test('join a running job', () async {
      final q = AsyncQueue.autoStart(onDuplicate: DuplicatePolicy.join);
      final a = q.add((ctx) async {
        await _tick(30);
        return 1;
      }, label: 'x');
      await _tick();
      final b = q.add((ctx) => 2, label: 'x');
      expect(await b, 1);
      expect(await a, 1);
    });

    test('join with a different result type throws ArgumentError', () {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.join);
      q.add((ctx) => 'a string', label: 'x');
      expect(() => q.add((ctx) => 1, label: 'x'), throwsArgumentError);
    });

    test('unlabeled jobs are never duplicates', () async {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.drop);
      final futures = [for (var i = 0; i < 100; i++) q.add((ctx) => i)];
      expect(q.size, 100);
      await q.start();
      expect(await Future.wait(futures), List.generate(100, (i) => i));
    });

    test('a label can be reused once its job finished', () async {
      final q = AsyncQueue.autoStart(onDuplicate: DuplicatePolicy.drop);
      expect(await q.add((ctx) => 1, label: 'x'), 1);
      expect(await q.add((ctx) => 2, label: 'x'), 2);
    });

    test('addJob duplicate check sees labels added with add', () async {
      final q = AsyncQueue(allowDuplicate: false);
      q.add((ctx) => 1, label: 'x');
      expect(await q.addJob((_) => 2, label: 'x'), isNull);
      expect(q.size, 1);
    });

    test('events carry the job id, and the label only when given', () async {
      final q = AsyncQueue();
      final added = <QueueEvent>[];
      q.addQueueListener((e) {
        if (e.type == QueueEventType.newJobAdded) added.add(e);
      });
      q.add((ctx) => 1, label: 'x');
      q.add((ctx) => 2);
      await q.start();

      expect(added.map((e) => e.jobLabel), ['x', null]);
      expect(added[0].jobId, isNotNull);
      expect(added[1].jobId, isNot(added[0].jobId));
    });
  });

  group('add<T> on a closed queue', () {
    test('fails with ClosedQueueException', () async {
      final q = AsyncQueue.autoStart();
      final events = <QueueEventType>[];
      q.addQueueListener((e) => events.add(e.type));
      q.close();
      await expectLater(
        q.add((ctx) => 1),
        throwsA(isA<ClosedQueueException>()),
      );
      expect(events, contains(QueueEventType.violateAddWhenClosed));
    });
  });

  group('exceptions', () {
    test('toString includes type and message', () {
      expect(JobCancelledException('c').toString(), 'JobCancelledException: c');
      expect(DuplicateJobException('d').toString(), 'DuplicateJobException: d');
    });
  });

  group('review fixes', () {
    test('a stale retry delay does not clear the new job in currentJobUpdate',
        () async {
      final q = AsyncQueue.autoStart();
      Object? current;
      q.currentJobUpdate((label) => current = label);

      q.add<void>((ctx) => throw StateError('fail'),
          label: 'old',
          retries: 1,
          retryDelay: const Duration(milliseconds: 50));
      await _tick(10); // 'old' failed and is waiting out its retry delay
      q.stop();

      final newJob = q.add((ctx) => _tick(100), label: 'new');
      await _tick(70); // the stale delay ended while 'new' runs
      expect(current, 'new');
      await newJob;
    });

    test('stop() fails pending futures even if onError throws', () async {
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        final events = <QueueEventType>[];
        final q = AsyncQueue.autoStart(
          onError: (e, _) => throw StateError('onError broke'),
        )..addQueueListener((e) => events.add(e.type));
        final running = q.add((ctx) async {
          ctx.onCancel(() => throw StateError('callback broke'));
          await _tick(50);
        });
        final waiting = q.add((ctx) => 'never');
        await _tick();
        q.stop();

        await expectLater(running, throwsA(isA<QueueStoppedException>()));
        await expectLater(waiting, throwsA(isA<QueueStoppedException>()));
        expect(events, contains(QueueEventType.queueStopped));
      }, (error, _) => uncaught.add(error));
      expect(uncaught, [
        isA<StateError>().having((e) => e.message, 'message', 'onError broke')
      ]);
    });

    test('a label stays taken while another job with it is queued', () async {
      final q = AsyncQueue(allowDuplicate: false);
      q.add((ctx) => 1, label: 'x');
      q.add((ctx) => _tick(50), label: 'x'); // DuplicatePolicy.allow
      q.start();
      await _tick(10); // the first 'x' finished, the second is running

      expect(await q.addJob((_) => 3, label: 'x'), isNull);
      expect(q.size, 1);
    });

    test('without onError, onCancel callback errors reach the zone', () async {
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        final q = AsyncQueue.autoStart();
        q.add((ctx) async {
          ctx.onCancel(() => throw StateError('callback broke'));
          await _tick(30);
        });
        await _tick();
        q.stop();
        await _tick(40);
      }, (error, _) => uncaught.add(error));
      expect(uncaught, [isA<StateError>()]);
    });

    test('a throwing retryIf goes to onError and fails the job', () async {
      final errors = <Object>[];
      final q = AsyncQueue.autoStart(onError: (e, _) => errors.add(e));
      var runs = 0;
      final f = q.add<int>((ctx) {
        runs++;
        throw const FormatException('job');
      }, retries: 3, retryIf: (e) => throw StateError('retryIf broke'));

      await expectLater(f, throwsA(isA<FormatException>()));
      expect(runs, 1);
      expect(errors, [isA<FormatException>(), isA<StateError>()]);
    });

    test('without onError, a throwing retryIf reaches the zone', () async {
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        final q = AsyncQueue.autoStart();
        final f = q.add<int>((ctx) => throw const FormatException('job'),
            retries: 1, retryIf: (e) => throw StateError('retryIf broke'));
        await expectLater(f, throwsA(isA<FormatException>()));
      }, (error, _) => uncaught.add(error));
      expect(uncaught, [isA<StateError>()]);
    });

    test('join onto an addJob job returns its result', () async {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.join);
      var runs = 0;
      final legacy = q.addJob((_) {
        runs++;
        return 'from addJob';
      }, label: 'x');
      final joined = q.add((ctx) => 'not run', label: 'x');
      expect(joined, isA<Future<String>>());
      await q.start();

      expect(await joined, 'from addJob');
      expect(await legacy, 'from addJob');
      expect(runs, 1);
    });

    test('join onto an addJob job with another type fails on arrival',
        () async {
      final q = AsyncQueue(onDuplicate: DuplicatePolicy.join);
      q.addJob((_) => 'a string', label: 'x');
      final joined = q.add((ctx) => 1, label: 'x'); // Future<int>
      await q.start();
      await expectLater(joined, throwsA(isA<TypeError>()));
    });
  });
}
