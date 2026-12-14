import 'package:flutter/material.dart';

import 'demos/basics_page.dart';
import 'demos/duplicates_page.dart';
import 'demos/priority_pause_page.dart';
import 'demos/retry_page.dart';
import 'demos/typed_results_page.dart';
import 'demos/upload_manager_page.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'async_queue demos',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class _Demo {
  const _Demo(this.title, this.subtitle, this.icon, this.page);
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget Function() page;
}

final _demos = [
  _Demo('Basics', 'FIFO order, labels, stop() cancels the waiting job',
      Icons.format_list_numbered, () => const BasicsPage()),
  _Demo('Typed results', 'add<T> futures and ctx.previousResult chaining',
      Icons.data_object, () => const TypedResultsPage()),
  _Demo('Retries', 'retries, retryIf, retryDelay and ctx.attempt', Icons.replay,
      () => const RetryPage()),
  _Demo('Priority & pause', 'priority, pause(), resume(), stop()',
      Icons.low_priority, () => const PriorityPausePage()),
  _Demo('Duplicate labels', 'onDuplicate: allow, join or drop',
      Icons.content_copy, () => const DuplicatesPage()),
  _Demo(
      'Album upload (use case)',
      'Resumable chunked uploads, flaky network, offline mode, '
          'cancel, priority and a final publish step',
      Icons.cloud_upload,
      () => const UploadManagerPage()),
];

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('async_queue demos'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        children: [
          for (final demo in _demos)
            ListTile(
              leading: Icon(demo.icon),
              title: Text(demo.title),
              subtitle: Text(demo.subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => demo.page()),
              ),
            ),
        ],
      ),
    );
  }
}
