import 'typedef.dart';

abstract class AsyncQueueInterface {
  void close();
  void stop([Function? callBack]);
  void clear([Function? callBack]);
  void retry();
  @Deprecated('Use add() instead. Removed in 4.0.0.')
  Future<dynamic> addJob(AsyncJob job,
      {Object? label,
      String? description,
      int retryTime,
      int priority,
      Duration? retryDelay,
      Duration? timeout});
  @Deprecated('Use add() instead. Removed in 4.0.0.')
  Future<dynamic> addJobThrow(AsyncJob job,
      {Object? label,
      String? description,
      int retryTime,
      int priority,
      Duration? retryDelay,
      Duration? timeout});
  Future<void> start();
}
