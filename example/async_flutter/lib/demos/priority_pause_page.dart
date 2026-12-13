import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/queue_log.dart';

enum _Status { waiting, running, done, stopped }

class _Job {
  _Job(this.name, this.urgent);
  final String name;
  final bool urgent;
  _Status status = _Status.waiting;
}

/// priority, pause()/resume() and stop() on an auto-start queue.
class PriorityPausePage extends StatefulWidget {
  const PriorityPausePage({super.key});

  @override
  State<PriorityPausePage> createState() => _PriorityPausePageState();
}

class _PriorityPausePageState extends State<PriorityPausePage> {
  final _queue = AsyncQueue.autoStart();
  final _log = QueueLog();
  final List<_Job> _jobs = [];
  final List<String> _finishOrder = [];
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _queue.addQueueListener((event) {
      _log.onEvent(event);
      if (mounted) setState(() {}); // refresh size / isPaused / isRunning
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

  Future<void> _add({required bool urgent}) async {
    final job = _Job('${urgent ? 'Urgent' : 'Task'} ${++_count}', urgent);
    setState(() => _jobs.add(job));
    try {
      await _queue.add(
        (ctx) async {
          setState(() => job.status = _Status.running);
          await Future.delayed(const Duration(milliseconds: 1500));
        },
        label: job.name,
        // Higher runs first; it never interrupts the running job.
        priority: urgent ? 10 : 0,
      );
      if (!mounted) return;
      setState(() {
        job.status = _Status.done;
        _finishOrder.add(job.name);
      });
    } on QueueStoppedException {
      if (mounted) setState(() => job.status = _Status.stopped);
    }
  }

  void _togglePause() {
    _queue.isPaused ? _queue.resume() : _queue.pause();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final paused = _queue.isPaused;
    return Scaffold(
      appBar: AppBar(title: const Text('Priority & pause')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'Add a few tasks, then an urgent one: it jumps ahead of the '
            'waiting tasks but never interrupts the running one. Pause lets '
            'the running task finish and keeps the rest; Resume carries on. '
            'Stop drops everything.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: () => _add(urgent: false),
                child: const Text('Add task'),
              ),
              FilledButton(
                onPressed: () => _add(urgent: true),
                child: const Text('Add urgent (priority 10)'),
              ),
              OutlinedButton.icon(
                onPressed: _togglePause,
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                label: Text(paused ? 'Resume' : 'Pause'),
              ),
              OutlinedButton(
                onPressed: () => _queue.stop(),
                child: const Text('Stop'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'size: ${_queue.size} · running: ${_queue.isRunning} · '
            'paused: $paused',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SectionTitle('Jobs (in the order added)'),
          for (final job in _jobs)
            ListTile(
              dense: true,
              leading: Icon(
                job.urgent ? Icons.priority_high : Icons.task_alt,
                color: job.urgent ? Colors.red : null,
              ),
              title: Text(job.name),
              trailing: _statusChip(job.status),
            ),
          const SectionTitle('Finish order'),
          Text(_finishOrder.isEmpty ? '–' : _finishOrder.join(' → ')),
          const SectionTitle('Queue events'),
          QueueLogView(log: _log),
        ],
      ),
    );
  }

  Widget _statusChip(_Status status) => switch (status) {
        _Status.waiting => const Text('waiting'),
        _Status.running => const SizedBox.square(
            dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        _Status.done => const Icon(Icons.check, color: Colors.green),
        _Status.stopped => const Text('stopped'),
      };
}
