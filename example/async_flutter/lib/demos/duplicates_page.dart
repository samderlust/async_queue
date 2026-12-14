import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/fake_api.dart';
import '../shared/queue_log.dart';

/// onDuplicate: DuplicatePolicy.allow / join / drop.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  final _api = FakeApi();
  final _log = QueueLog();
  DuplicatePolicy _policy = DuplicatePolicy.join;
  late AsyncQueue _queue = _newQueue();
  final Map<String, String> _widgetState = {
    'Header': 'idle',
    'Sidebar': 'idle',
    'Settings': 'idle',
  };

  AsyncQueue _newQueue() => AsyncQueue.autoStart(onDuplicate: _policy)
    ..addQueueListener(_log.onEvent);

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

  void _setPolicy(DuplicatePolicy policy) {
    // onDuplicate is set per queue, so switching it means a new queue.
    _queue.stop();
    _log.clear();
    setState(() {
      _policy = policy;
      _queue = _newQueue();
      _api.calls = 0;
      _widgetState.updateAll((_, __) => 'idle');
    });
  }

  Future<void> _loadProfile(String widgetName) async {
    setState(() => _widgetState[widgetName] = 'loading…');
    try {
      final profile = await _queue.add(
        (ctx) => _api.request(
          '/profile',
          () => 'Sam (request #${_api.calls})',
          latency: const Duration(milliseconds: 1500),
        ),
        label: 'profile',
      );
      _set(widgetName, '✅ $profile');
    } on DuplicateJobException {
      _set(widgetName, '⛔ dropped: already loading');
    } on QueueStoppedException {
      _set(widgetName, 'stopped');
    }
  }

  void _set(String widgetName, String state) {
    if (mounted) setState(() => _widgetState[widgetName] = state);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Duplicate labels')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'Three widgets each load the user profile with the label '
            '"profile". Tap them quickly, one after the other, and compare '
            'the policies: allow makes one request each, join shares one '
            'request, drop rejects the extra calls.',
          ),
          SegmentedButton<DuplicatePolicy>(
            segments: const [
              ButtonSegment(value: DuplicatePolicy.allow, label: Text('allow')),
              ButtonSegment(value: DuplicatePolicy.join, label: Text('join')),
              ButtonSegment(value: DuplicatePolicy.drop, label: Text('drop')),
            ],
            selected: {_policy},
            onSelectionChanged: (s) => _setPolicy(s.first),
          ),
          const SizedBox(height: 12),
          for (final name in _widgetState.keys)
            Card(
              child: ListTile(
                title: Text(name),
                subtitle: Text(_widgetState[name]!),
                trailing: TextButton(
                  onPressed: () => _loadProfile(name),
                  child: const Text('Load profile'),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text('Requests sent to the server: ${_api.calls}',
              style: Theme.of(context).textTheme.titleMedium),
          const SectionTitle('Queue events'),
          QueueLogView(log: _log),
        ],
      ),
    );
  }
}
