import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/queue_log.dart';

enum JobLabel { job1, job2, job3, job4 }

/// FIFO order, labels, currentJobUpdate and stop().
class BasicsPage extends StatefulWidget {
  const BasicsPage({super.key});

  @override
  State<BasicsPage> createState() => _BasicsPageState();
}

class _BasicsPageState extends State<BasicsPage> {
  static const _durations = {
    JobLabel.job1: Duration(milliseconds: 1000),
    JobLabel.job2: Duration(milliseconds: 4000),
    JobLabel.job3: Duration(milliseconds: 2000),
    JobLabel.job4: Duration(milliseconds: 1000),
  };

  final _queue = AsyncQueue.autoStart();
  final _log = QueueLog();
  final List<String> _clicks = [];
  final List<String> _results = [];
  JobLabel? _current;

  @override
  void initState() {
    super.initState();
    _queue.addQueueListener(_log.onEvent);
    _queue.currentJobUpdate((label) {
      if (mounted) setState(() => _current = label as JobLabel?);
    });
  }

  @override
  void dispose() {
    // stop() fires the queue's callbacks synchronously, while `mounted` is
    // still true: detach them first so none calls setState on this page.
    _queue
      ..addQueueListener((_) {})
      ..currentJobUpdate((_) {})
      ..stop();
    super.dispose();
  }

  void _addJob(JobLabel label) {
    final name = 'Job ${label.index + 1}';
    setState(() => _clicks.add(name));
    _queue.add(label: label, (ctx) async {
      await Future.delayed(_durations[label]!);
      // CLEAR stopped the queue while this job waited: drop its result.
      if (ctx.isCancelled || !mounted) return;
      setState(() => _results.add(name));
    });
  }

  void _clear() {
    _queue.stop();
    setState(() {
      _clicks.clear();
      _results.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Basics')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'Tap the buttons in any order. Jobs run one at a time in the '
            'order you tapped, whatever their duration (Job 2 takes 4 s). '
            'CLEAR calls stop(): the waiting job sees ctx.isCancelled and '
            'never shows its result.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final label in JobLabel.values)
                ElevatedButton(
                  onPressed: () => _addJob(label),
                  child: _current == label
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(
                          'Job ${label.index + 1} '
                          '(${_durations[label]!.inSeconds}s)',
                        ),
                ),
              OutlinedButton(onPressed: _clear, child: const Text('CLEAR')),
            ],
          ),
          const SectionTitle('Tapped'),
          Text(_clicks.isEmpty ? '–' : _clicks.join('  ')),
          const SectionTitle('Finished'),
          Text(_results.isEmpty ? '–' : _results.join('  ')),
          const SectionTitle('Queue events'),
          QueueLogView(log: _log),
        ],
      ),
    );
  }
}
