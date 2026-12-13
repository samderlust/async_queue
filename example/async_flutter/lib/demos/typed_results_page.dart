import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/fake_api.dart';
import '../shared/queue_log.dart';

class User {
  User(this.name, this.token);
  final String name;
  final String token;

  @override
  String toString() => 'User($name)';
}

/// add<T> infers each job's result type; ctx.previousResult chains jobs.
class TypedResultsPage extends StatefulWidget {
  const TypedResultsPage({super.key});

  @override
  State<TypedResultsPage> createState() => _TypedResultsPageState();
}

class _TypedResultsPageState extends State<TypedResultsPage> {
  final _api = FakeApi();
  final _queue = AsyncQueue.autoStart();
  final _log = QueueLog();
  final List<String> _results = [];
  bool _running = false;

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

  Future<void> _signIn() async {
    setState(() {
      _running = true;
      _results.clear();
    });

    // All three are queued at once and run in order. Each future is typed
    // from its job: Future<String>, Future<User>, Future<List<String>>.
    final tokenFuture = _queue.add(
      (ctx) => _api.request('/login', () => 'token-42'),
    );
    final userFuture = _queue.add(
      // The token from the job before, without awaiting it here.
      (ctx) =>
          _api.request('/me', () => User('Sam', ctx.previousResult as String)),
    );
    final postsFuture = _queue.add(
      (ctx) => _api.request('/posts', () => ['Hello queue', 'Typed futures']),
    );

    try {
      final String token = await tokenFuture;
      _show('token: "$token" (${token.runtimeType})');
      final User user = await userFuture;
      _show('user: $user with ${user.token}');
      final List<String> posts = await postsFuture;
      _show('posts: $posts (${posts.length} items)');
    } on QueueStoppedException {
      return; // the page was closed and dispose() stopped the queue
    }

    if (mounted) setState(() => _running = false);
  }

  void _show(String line) {
    if (mounted) setState(() => _results.add(line));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Typed results')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'Sign in queues three requests at once: login, profile, posts. '
            'Each add() returns a typed Future, inferred from the job. The '
            'profile job reads the login token from ctx.previousResult.',
          ),
          FilledButton(
            onPressed: _running ? null : _signIn,
            child: Text(_running ? 'Signing in…' : 'Sign in'),
          ),
          const SectionTitle('Results'),
          for (final line in _results)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(line),
            ),
          const SectionTitle('Queue events'),
          QueueLogView(log: _log),
        ],
      ),
    );
  }
}
