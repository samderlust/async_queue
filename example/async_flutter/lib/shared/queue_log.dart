import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

/// Collects queue events and notes so a page can show them.
class QueueLog extends ChangeNotifier {
  final List<String> entries = [];

  /// Pass to `AsyncQueue.addQueueListener`.
  void onEvent(QueueEvent event) {
    final id = event.jobId == null ? '' : ' #${event.jobId}';
    final label = event.jobLabel == null ? '' : ' (${event.jobLabel})';
    _add('${event.type.name}$id$label');
  }

  void note(String text) => _add('• $text');

  void clear() {
    entries.clear();
    notifyListeners();
  }

  void _add(String line) {
    entries.insert(0, line);
    if (entries.length > 80) entries.removeLast();
    notifyListeners();
  }
}

/// The latest entries of a [QueueLog], newest first.
class QueueLogView extends StatelessWidget {
  const QueueLogView({super.key, required this.log, this.height = 180});

  final QueueLog log;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(8),
      child: ListenableBuilder(
        listenable: log,
        builder: (context, _) => log.entries.isEmpty
            ? Center(
                child: Text('Queue events show up here',
                    style: theme.textTheme.bodySmall))
            : ListView.builder(
                itemCount: log.entries.length,
                itemBuilder: (context, i) => Text(
                  log.entries[i],
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontFamily: 'Menlo', fontSize: 11),
                ),
              ),
      ),
    );
  }
}

/// A short explanation at the top of a demo page.
class DemoIntro extends StatelessWidget {
  const DemoIntro(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      );
}

/// A heading inside a demo page.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      );
}
