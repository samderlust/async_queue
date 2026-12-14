import 'dart:async';

/// A failure worth retrying: the connection dropped.
class NetworkException implements Exception {
  NetworkException(this.message);
  final String message;

  @override
  String toString() => 'NetworkException: $message';
}

/// A failure that will not go away by retrying.
class AuthException implements Exception {
  AuthException(this.message);
  final String message;

  @override
  String toString() => 'AuthException: $message';
}

/// Thrown by a request whose [CancelToken] was cancelled.
class RequestCancelledException implements Exception {
  @override
  String toString() => 'RequestCancelledException';
}

/// Cancels a [FakeApi.request], like dio's `CancelToken`.
class CancelToken {
  final _listeners = <void Function()>[];
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    for (final listener in _listeners) {
      listener();
    }
    _listeners.clear();
  }

  void _listen(void Function() listener) {
    if (_isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }
}

/// A pretend backend: every request takes [latency], can be told to fail,
/// and stops at once when its [CancelToken] is cancelled.
class FakeApi {
  /// Number of requests made, to show how many calls really happened.
  int calls = 0;

  Future<T> request<T>(
    String path,
    T Function() respond, {
    Duration latency = const Duration(milliseconds: 800),
    CancelToken? cancelToken,
    Exception? Function()? fail,
  }) {
    calls++;
    final completer = Completer<T>();
    final timer = Timer(latency, () {
      if (completer.isCompleted) return;
      final error = fail?.call();
      if (error != null) {
        completer.completeError(error);
      } else {
        completer.complete(respond());
      }
    });
    cancelToken?._listen(() {
      timer.cancel();
      if (!completer.isCompleted) {
        completer.completeError(RequestCancelledException());
      }
    });
    return completer.future;
  }
}
