import 'package:async_queue/async_queue.dart';
import 'package:test/test.dart';

void main() {
  group('duplicate check', () {
    test('unlabeled jobs are never treated as duplicates', () async {
      // Default labels are timestamps, which can collide when jobs are added
      // in a tight loop (millisecond clock on web, occasionally on the VM).
      const count = 2000;
      final q = AsyncQueue(allowDuplicate: false, throwIfDuplicate: true);
      final futures = [
        for (var i = 0; i < count; i++) q.addJob((_) async => i),
      ];
      expect(q.size, count);

      await q.start();
      expect(await Future.wait(futures), List.generate(count, (i) => i));
    });

    test('labeled duplicates are still dropped', () async {
      final q = AsyncQueue(allowDuplicate: false);
      q.addJob((_) async => 1, label: 'a');
      final dup = q.addJob((_) async => 2, label: 'a');
      expect(q.size, 1);
      expect(await dup, isNull);
    });

    test('labeled duplicates still throw when throwIfDuplicate', () {
      final q = AsyncQueue(allowDuplicate: false, throwIfDuplicate: true);
      q.addJob((_) async => 1, label: 'a');
      expect(
        () => q.addJob((_) async => 2, label: 'a'),
        throwsA(isA<DuplicatedLabelException>()),
      );
    });

    test('label can be reused once the job finished', () async {
      final q = AsyncQueue(allowDuplicate: false);
      q.addJob((_) async => 1, label: 'a');
      await q.start();
      q.addJob((_) async => 2, label: 'a');
      expect(q.size, 1);
    });
  });
}
