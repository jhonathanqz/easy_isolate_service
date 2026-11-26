import 'dart:async';

import 'exceptions.dart';
import 'platform/platform.dart' as platform;

/// A long-lived isolate that processes many requests with the same handler.
///
/// Spawning an isolate has a cost. When you need to run the same kind of work
/// many times (parsing every page of an API, resizing a batch of images, ...)
/// keep one worker alive and send it messages instead:
///
/// ```dart
/// int fib(int n) => n < 2 ? n : fib(n - 1) + fib(n - 2);
///
/// final worker = await IsolateWorker.spawn<int, int>(fib);
/// final results = await Future.wait([
///   worker.execute(20),
///   worker.execute(25),
/// ]);
/// await worker.close();
/// ```
///
/// * [Q] is the request type and [R] the response type; both must be
///   sendable between isolates.
/// * Each [execute] call returns its own result or error (with the stack
///   trace from the worker). An error in one request does not affect others.
/// * Requests are delivered in order. Asynchronous handlers may interleave.
/// * If the worker isolate dies unexpectedly, every pending request fails and
///   the worker becomes closed.
/// * Workers do not count towards `IsolateService.maxConcurrent`.
///
/// Always call [close] when you are done, or the isolate stays alive.
///
/// On the web, where isolates are not available, the handler runs on the
/// main thread.
class IsolateWorker<Q, R> {
  IsolateWorker._(this.debugName);

  /// Starts a new worker isolate that answers requests with [handler].
  ///
  /// [handler] must be sendable to another isolate: a top-level or static
  /// function, or a closure capturing only sendable values.
  ///
  /// [debugName] names the isolate in DevTools and the debugger.
  static Future<IsolateWorker<Q, R>> spawn<Q, R>(
    FutureOr<R> Function(Q message) handler, {
    String? debugName,
  }) async {
    final worker = IsolateWorker<Q, R>._(debugName);
    worker._connection = await platform.startWorker<Q, R>(
      handler,
      debugName: debugName,
      onResult: worker._onResult,
      onError: worker._onError,
      onCrash: worker._onCrash,
    );
    return worker;
  }

  /// The name given to the worker isolate, if any.
  final String? debugName;

  late final platform.WorkerConnection _connection;
  final Map<int, _PendingRequest<R>> _pending = <int, _PendingRequest<R>>{};
  final Completer<void> _done = Completer<void>();
  Future<void>? _closing;
  bool _closed = false;
  int _nextId = 0;

  /// Whether the worker no longer accepts requests, because [close] was
  /// called or the isolate crashed.
  bool get isClosed => _closed;

  /// Number of requests sent and not answered yet.
  int get pendingCount => _pending.length;

  /// Completes when the worker has been shut down, either by [close] or
  /// because the isolate died.
  Future<void> get done => _done.future;

  /// Sends [message] to the worker and returns the handler's response.
  ///
  /// If [timeout] is given and no response arrives in time, the returned
  /// future fails with an [IsolateTimeoutException]. The worker itself is
  /// *not* interrupted (it keeps serving other requests) and the late
  /// response is discarded. Use `IsolateService.run` with a timeout when the
  /// work must be killed.
  ///
  /// Fails with an [IsolateWorkerClosedException] if the worker is closed,
  /// and with an [ArgumentError] if [message] cannot be sent to an isolate.
  Future<R> execute(Q message, {Duration? timeout}) {
    if (_closed) {
      return Future<R>.error(const IsolateWorkerClosedException());
    }
    final id = _nextId++;
    final request = _PendingRequest<R>();
    _pending[id] = request;
    try {
      _connection.send(id, message);
    } catch (error, stackTrace) {
      _pending.remove(id);
      return Future<R>.error(error, stackTrace);
    }
    if (timeout != null) {
      request.timer = Timer(timeout, () {
        if (_pending.remove(id) case final request?) {
          request.completer.completeError(
            IsolateTimeoutException(
              timeout,
              'Worker request timed out after $timeout',
            ),
            StackTrace.current,
          );
        }
      });
    }
    return request.completer.future;
  }

  /// Shuts the worker down.
  ///
  /// By default, waits for the pending requests to finish first. With
  /// [force], kills the isolate immediately and fails the pending requests
  /// with an [IsolateWorkerClosedException].
  ///
  /// New [execute] calls fail as soon as [close] is called. Calling [close]
  /// again returns the same future (unless [force] is used to speed up a
  /// graceful close).
  Future<void> close({bool force = false}) {
    _closed = true;
    if (force) {
      _shutdown(const IsolateWorkerClosedException(), StackTrace.current);
      return done;
    }
    return _closing ??= () async {
      await Future.wait(
        _pending.values.map(
          (request) => request.completer.future.then<void>(
            (_) {},
            onError: (Object _) {},
          ),
        ),
      );
      _shutdown(const IsolateWorkerClosedException(), StackTrace.current);
    }();
  }

  void _shutdown(Object error, StackTrace stackTrace, {bool crashed = false}) {
    if (_done.isCompleted) return;
    _closed = true;
    if (!crashed) _connection.close();
    final pending = List.of(_pending.values);
    _pending.clear();
    for (final request in pending) {
      request.timer?.cancel();
      request.completer.completeError(error, stackTrace);
    }
    _done.complete();
  }

  void _onResult(int id, Object? value) {
    final request = _pending.remove(id);
    if (request == null) return;
    request.timer?.cancel();
    request.completer.complete(value as R);
  }

  void _onError(int id, Object error, StackTrace stackTrace) {
    final request = _pending.remove(id);
    if (request == null) return;
    request.timer?.cancel();
    request.completer.completeError(error, stackTrace);
  }

  void _onCrash(Object error, StackTrace stackTrace) =>
      _shutdown(error, stackTrace, crashed: true);
}

final class _PendingRequest<R> {
  final Completer<R> completer = Completer<R>();
  Timer? timer;
}
