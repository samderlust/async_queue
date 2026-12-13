import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/fake_api.dart';
import '../shared/queue_log.dart';

/// retries, retryIf, retryDelay and ctx.attempt.
class RetryPage extends StatefulWidget {
  const RetryPage({super.key});

  @override
  State<RetryPage> createState() => _RetryPageState();
}

class _RetryPageState extends State<RetryPage> {
  final _api = FakeApi();
  final _log = QueueLog();
  late final _queue = AsyncQueue.autoStart(
    onError: (error, _) => _log.note('onError: $error'),
  );

  int _failures = 2;
  int _retries = 3;
  bool _authError = false;
  String _outcome = '–';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _queue.addQueueListener(_log.onEvent);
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

  Future<void> _fetch() async {
    _log.clear();
    setState(() {
      _busy = true;
      _outcome = 'running…';
    });
    final failures = _failures;
    final authError = _authError;

    try {
      final data = await _queue.add(
        (ctx) {
          _log.note('attempt ${ctx.attempt}');
          return _api.request(
            '/report',
            () => 'report ready',
            latency: const Duration(milliseconds: 500),
            fail: () {
              if (ctx.attempt >= failures) return null;
              return authError
                  ? AuthException('401 Unauthorized')
                  : NetworkException('connection reset');
            },
          );
        },
        retries: _retries,
        retryDelay: const Duration(milliseconds: 400),
        // A dropped connection may work next time; a 401 never will.
        retryIf: (error) => error is NetworkException,
      );
      _setOutcome('✅ $data');
    } on QueueStoppedException {
      return;
    } catch (error) {
      _setOutcome('❌ $error');
    }
  }

  void _setOutcome(String outcome) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _outcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Retries')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'The job fails its first attempts, then succeeds. Network errors '
            'are retried (retryIf), up to `retries` times, 400 ms apart. '
            'An auth error is not retried. Each attempt starts only after '
            'the last one has ended.',
          ),
          Text('Server fails the first $_failures attempts'),
          Slider(
            value: _failures.toDouble(),
            max: 5,
            divisions: 5,
            label: '$_failures',
            onChanged:
                _busy ? null : (v) => setState(() => _failures = v.round()),
          ),
          Text('retries: $_retries'),
          Slider(
            value: _retries.toDouble(),
            max: 5,
            divisions: 5,
            label: '$_retries',
            onChanged:
                _busy ? null : (v) => setState(() => _retries = v.round()),
          ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Network error')),
              ButtonSegment(value: true, label: Text('Auth error (401)')),
            ],
            selected: {_authError},
            onSelectionChanged:
                _busy ? null : (s) => setState(() => _authError = s.first),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _fetch,
            child: const Text('Fetch report'),
          ),
          const SectionTitle('Outcome'),
          Text(_outcome),
          const SectionTitle('Attempts and events'),
          QueueLogView(log: _log, height: 240),
        ],
      ),
    );
  }
}
