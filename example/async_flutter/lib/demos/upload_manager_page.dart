import 'dart:math';

import 'package:async_queue/async_queue.dart';
import 'package:flutter/material.dart';

import '../shared/fake_api.dart';
import '../shared/queue_log.dart';

enum UploadStatus { idle, queued, uploading, retrying, done, failed, cancelled }

class Photo {
  Photo(this.name, this.chunks);

  final String name;

  /// The photo is sent in this many chunks.
  final int chunks;

  /// Chunks the server already has. A retry or a new upload resumes here.
  int sent = 0;
  UploadStatus status = UploadStatus.idle;
  String detail = '';

  double get progress => sent / chunks;
  bool get isActive =>
      status == UploadStatus.queued ||
      status == UploadStatus.uploading ||
      status == UploadStatus.retrying;
}

/// A realistic use case: an album upload screen.
///
/// - Each photo is one job, uploaded in chunks and resumed where it stopped.
/// - A flaky network is retried (retryIf + retryDelay); other errors are not.
/// - "Upload first" adds a photo with a higher priority.
/// - Going offline pauses the queue; going online resumes it.
/// - "Cancel all" calls stop(): the chunk in flight is aborted through
///   ctx.onCancel and every waiting photo is marked cancelled.
/// - Tapping a photo that is already queued is rejected
///   (DuplicatePolicy.drop on its label).
/// - "Publish album" is queued with a low priority, so it runs after every
///   upload, and fails if some photos did not make it.
class UploadManagerPage extends StatefulWidget {
  const UploadManagerPage({super.key});

  @override
  State<UploadManagerPage> createState() => _UploadManagerPageState();
}

class _UploadManagerPageState extends State<UploadManagerPage> {
  static const _publishLabel = 'publish-album';

  final _api = FakeApi();
  final _random = Random();
  final _log = QueueLog();
  late final _queue = AsyncQueue.autoStart(
    onDuplicate: DuplicatePolicy.drop,
    onError: (error, label) => _log.note('$label failed: $error'),
  );

  final List<Photo> _photos = [
    Photo('beach.jpg', 8),
    Photo('sunset.jpg', 6),
    Photo('family.jpg', 10),
    Photo('dog.jpg', 4),
    Photo('mountain.jpg', 7),
    Photo('city.jpg', 5),
  ];

  bool _flakyNetwork = true;
  bool _offline = false;
  String _album = 'not published';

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

  // ---------------------------------------------------------------- jobs

  /// Uploads [photo] chunk by chunk. Runs once per attempt.
  Future<String> _upload(Photo photo, JobContext ctx) async {
    _update(photo, () {
      photo.status =
          ctx.attempt == 0 ? UploadStatus.uploading : UploadStatus.retrying;
      photo.detail = ctx.attempt == 0 ? '' : 'retry ${ctx.attempt} of 3';
    });

    // One token per attempt: stop() cancels the chunk that is in flight.
    final token = CancelToken();
    ctx.onCancel(token.cancel);

    while (photo.sent < photo.chunks) {
      ctx.throwIfCancelled(); // don't start a new chunk after stop()
      await _api.request(
        '/upload/${photo.name}/${photo.sent}',
        () => true,
        latency: const Duration(milliseconds: 250),
        cancelToken: token,
        fail: () => _flakyNetwork && _random.nextDouble() < 0.12
            ? NetworkException('connection reset')
            : null,
      );
      _update(photo, () => photo.sent++);
    }
    final url = 'https://cdn.example.com/${photo.name}';
    // Mark it done inside the job, not after awaiting its future: the queue
    // starts the next job (maybe publish, which checks this) before code
    // awaiting this job's future resumes.
    _update(photo, () {
      photo.status = UploadStatus.done;
      photo.detail = url;
    });
    return url;
  }

  Future<int> _publish(JobContext ctx) async {
    final missing = _photos.where((p) => p.status != UploadStatus.done);
    if (missing.isNotEmpty) {
      throw StateError('${missing.length} photos are not uploaded');
    }
    final token = CancelToken();
    ctx.onCancel(token.cancel);
    return _api.request('/album/publish', () => _photos.length,
        cancelToken: token);
  }

  // ------------------------------------------------------------- actions

  Future<void> _enqueue(Photo photo, {int priority = 0}) async {
    final wasActive = photo.isActive;
    if (!wasActive) {
      _update(photo, () {
        photo.status = UploadStatus.queued;
        photo.detail = priority > 0 ? 'priority $priority' : '';
      });
    }
    try {
      await _queue.add(
        (ctx) => _upload(photo, ctx),
        label: photo.name,
        priority: priority,
        retries: 3,
        retryDelay: const Duration(milliseconds: 700),
        retryIf: (error) => error is NetworkException,
      );
    } on DuplicateJobException {
      _snack('${photo.name} is already in the queue');
    } on QueueStoppedException {
      _update(photo, () {
        photo.status = UploadStatus.cancelled;
        photo.detail =
            photo.sent == 0 ? '' : 'resumes from chunk ${photo.sent + 1}';
      });
    } catch (error) {
      _update(photo, () {
        photo.status = UploadStatus.failed;
        photo.detail = '$error';
      });
    }
  }

  Future<void> _uploadAllAndPublish() async {
    for (final photo in _photos) {
      if (photo.status != UploadStatus.done) _enqueue(photo);
    }
    setState(() => _album = 'waiting for uploads…');
    try {
      final count = await _queue.add(
        _publish,
        label: _publishLabel,
        // Lower than every upload, including ones added later.
        priority: -1,
      );
      _setAlbum('✅ published with $count photos');
    } on DuplicateJobException {
      _snack('Publishing is already queued');
    } on QueueStoppedException {
      _setAlbum('cancelled');
    } catch (error) {
      _setAlbum('❌ $error');
    }
  }

  void _setOffline(bool offline) {
    offline ? _queue.pause() : _queue.resume();
    setState(() => _offline = offline);
    _snack(offline
        ? 'Offline: the current upload finishes, the rest wait'
        : 'Back online: resuming uploads');
  }

  void _cancelAll() {
    _queue.stop();
    if (_offline) {
      // A stopped queue starts fresh; leave offline mode with it.
      _queue.resume();
      setState(() => _offline = false);
    }
  }

  void _reset() {
    _queue.stop();
    _log.clear();
    setState(() {
      for (final photo in _photos) {
        photo
          ..sent = 0
          ..status = UploadStatus.idle
          ..detail = '';
      }
      _album = 'not published';
      if (_offline) {
        _queue.resume();
        _offline = false;
      }
    });
  }

  // ----------------------------------------------------------------- ui

  void _update(Photo photo, void Function() change) {
    if (mounted) setState(change);
  }

  void _setAlbum(String text) {
    if (mounted) setState(() => _album = text);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final done = _photos.where((p) => p.status == UploadStatus.done).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Album upload'),
        actions: [
          IconButton(
            tooltip: 'Reset',
            onPressed: _reset,
            icon: const Icon(Icons.restart_alt),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DemoIntro(
            'Upload an album over a flaky network. Tap a photo to upload it '
            'first (priority), go offline to pause, cancel to stop the '
            'chunk in flight. Uploads resume from the last chunk.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _uploadAllAndPublish,
                icon: const Icon(Icons.cloud_upload),
                label: const Text('Upload all & publish'),
              ),
              OutlinedButton.icon(
                onPressed: _cancelAll,
                icon: const Icon(Icons.cancel),
                label: const Text('Cancel all'),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Offline'),
            subtitle: const Text('pause() / resume()'),
            value: _offline,
            onChanged: _setOffline,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Flaky network'),
            subtitle: const Text('12% of chunks fail; retried up to 3 times'),
            value: _flakyNetwork,
            onChanged: (v) => setState(() => _flakyNetwork = v),
          ),
          Text('$done of ${_photos.length} uploaded · album: $_album',
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          for (final photo in _photos)
            _PhotoTile(
              photo: photo,
              onUploadFirst: () => _enqueue(photo, priority: 10),
            ),
          const SectionTitle('Queue events'),
          QueueLogView(log: _log, height: 220),
        ],
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.photo, required this.onUploadFirst});

  final Photo photo;
  final VoidCallback onUploadFirst;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (photo.status) {
      UploadStatus.idle => (Icons.photo, Colors.grey),
      UploadStatus.queued => (Icons.schedule, Colors.blueGrey),
      UploadStatus.uploading => (Icons.upload, Colors.blue),
      UploadStatus.retrying => (Icons.replay, Colors.orange),
      UploadStatus.done => (Icons.check_circle, Colors.green),
      UploadStatus.failed => (Icons.error, Colors.red),
      UploadStatus.cancelled => (Icons.cancel, Colors.grey),
    };
    return Card(
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(photo.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            LinearProgressIndicator(value: photo.progress, color: color),
            const SizedBox(height: 4),
            Text(
              '${photo.status.name} · ${photo.sent}/${photo.chunks} chunks'
              '${photo.detail.isEmpty ? '' : ' · ${photo.detail}'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        trailing: photo.status == UploadStatus.done
            ? null
            : IconButton(
                tooltip: 'Upload first',
                onPressed: onUploadFirst,
                icon: const Icon(Icons.vertical_align_top),
              ),
      ),
    );
  }
}
