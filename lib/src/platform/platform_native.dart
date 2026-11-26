// Native (VM / AOT) implementation: every task runs in its own isolate.

import 'dart:async';
import 'dart:isolate';

import '../exceptions.dart';
import 'task_handle.dart';

/// Whether real isolates are available on this platform.
const bool supportsIsolates = true;

/// Terminates the current isolate.
Never exitCurrentIsolate() => Isolate.exit();

// ---------------------------------------------------------------------------
// Shared task plumbing
// ---------------------------------------------------------------------------

final class _NativeTask<R> implements TaskHandle<R> {
  _NativeTask(this._ports);

  final List<RawReceivePort> _ports;
  final Completer<R> _completer = Completer<R>();
  Isolate? _isolate;
  bool _done = false;

  @override
  Future<R> get result => _completer.future;

  void attach(Isolate isolate) {
    if (_done) {
      isolate.kill(priority: Isolate.immediate);
    } else {
      _isolate = isolate;
    }
  }

  void succeed(R value) {
    if (_done) return;
    _finish();
    _completer.complete(value);
  }

  void fail(Object error, StackTrace stackTrace) {
    if (_done) return;
    _finish();
    _completer.completeError(error, stackTrace);
  }

  @override
  void kill(Object error, StackTrace stackTrace) => fail(error, stackTrace);

  void _finish() {
    _done = true;
    for (final port in _ports) {
      port.close();
    }
    // The isolate may still be running (e.g. it sent its result and kept
    // working, or it is being cancelled). Killing an isolate that already
    // exited is a no-op.
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }
}

/// Converts the `[error, stack]` pair sent by `onError` into a [RemoteError].
RemoteError _remoteError(Object? message) {
  final list = message as List<Object?>;
  return RemoteError('${list[0]}', '${list[1]}');
}

void _spawnInto<M>(
  _NativeTask<Object?> task,
  void Function(M) entryPoint,
  M message, {
  required SendPort errorPort,
  required String? debugName,
}) {
  try {
    Isolate.spawn<M>(
      entryPoint,
      message,
      onError: errorPort,
      onExit: errorPort,
      errorsAreFatal: true,
      debugName: debugName,
    ).then(task.attach, onError: task.fail);
  } catch (error, stackTrace) {
    task.fail(error, stackTrace);
  }
}

/// Sends an error to [port] and exits the current isolate. Falls back to a
/// [RemoteError] when the original error object cannot be sent.
Never _exitWithError(SendPort port, Object error, StackTrace stackTrace) {
  try {
    Isolate.exit(port, _Failure(error, stackTrace));
  } catch (_) {
    final remote = RemoteError('$error', '$stackTrace');
    Isolate.exit(port, _Failure(remote, remote.stackTrace));
  }
}

final class _Failure {
  const _Failure(this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

final class _Success {
  const _Success(this.value);
  final Object? value;
}

// ---------------------------------------------------------------------------
// run: execute a closure and return its result (like Isolate.run, killable)
// ---------------------------------------------------------------------------

/// Starts [computation] in a new isolate.
TaskHandle<R> startRun<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) {
  final port = RawReceivePort();
  final task = _NativeTask<Object?>([port]);
  port.handler = (Object? message) {
    switch (message) {
      case _Success(:final value):
        task.succeed(value);
      case _Failure(:final error, :final stackTrace):
        task.fail(error, stackTrace);
      case null:
        task.fail(
          const IsolateExitedException(
            'The isolate exited before returning a result',
          ),
          StackTrace.current,
        );
      default:
        final error = _remoteError(message);
        task.fail(error, error.stackTrace);
    }
  };
  _spawnInto<_RunRequest<Object?>>(
    task,
    _runEntryPoint,
    _RunRequest<R>(computation, port.sendPort),
    errorPort: port.sendPort,
    debugName: debugName,
  );
  return _CastTask<R>(task);
}

void _runEntryPoint(_RunRequest<Object?> request) => request.run();

final class _RunRequest<R> {
  const _RunRequest(this.computation, this.port);

  final FutureOr<R> Function() computation;
  final SendPort port;

  Future<void> run() async {
    final R result;
    try {
      final pending = computation();
      result = pending is Future<R> ? await pending : pending;
    } catch (error, stackTrace) {
      _exitWithError(port, error, stackTrace);
    }
    try {
      Isolate.exit(port, _Success(result));
    } catch (error, stackTrace) {
      // The result could not be sent back (e.g. it holds a ReceivePort).
      _exitWithError(port, error, stackTrace);
    }
  }
}

final class _CastTask<R> implements TaskHandle<R> {
  _CastTask(this._inner);
  final TaskHandle<Object?> _inner;

  @override
  Future<R> get result => _inner.result.then((value) => value as R);

  @override
  void kill(Object error, StackTrace stackTrace) =>
      _inner.kill(error, stackTrace);
}

// ---------------------------------------------------------------------------
// spawn: the entry point receives a SendPort and sends its result
// ---------------------------------------------------------------------------

/// Starts [entryPoint] in a new isolate, passing it a [SendPort]. Completes
/// with the first message sent through that port, or with the entry point's
/// return value if it finishes without sending anything.
TaskHandle<SpawnOutcome> startSpawn(
  FutureOr<Object?> Function(SendPort port) entryPoint, {
  String? debugName,
}) {
  final dataPort = RawReceivePort();
  final controlPort = RawReceivePort();
  final task = _NativeTask<Object?>([dataPort, controlPort]);

  dataPort.handler = (Object? message) {
    switch (message) {
      case _Success(:final value):
        task.succeed((sent: false, value: value));
      case _Failure(:final error, :final stackTrace):
        task.fail(error, stackTrace);
      default:
        task.succeed((sent: true, value: message));
    }
  };
  controlPort.handler = (Object? message) {
    if (message == null) {
      task.fail(
        const IsolateExitedException(
          'The isolate exited without sending a result',
        ),
        StackTrace.current,
      );
    } else {
      final error = _remoteError(message);
      task.fail(error, error.stackTrace);
    }
  };

  _spawnInto<_SpawnRequest>(
    task,
    _spawnEntryPoint,
    _SpawnRequest(entryPoint, dataPort.sendPort),
    errorPort: controlPort.sendPort,
    debugName: debugName,
  );
  return _CastTask<SpawnOutcome>(task);
}

void _spawnEntryPoint(_SpawnRequest request) => request.run();

final class _SpawnRequest {
  const _SpawnRequest(this.entryPoint, this.port);

  final FutureOr<Object?> Function(SendPort port) entryPoint;
  final SendPort port;

  Future<void> run() async {
    final Object? returned;
    try {
      returned = await entryPoint(port);
    } catch (error, stackTrace) {
      _exitWithError(port, error, stackTrace);
    }
    try {
      Isolate.exit(port, _Success(returned));
    } catch (_) {
      // The return value cannot be sent. That is fine when a result was
      // already sent through the port; otherwise the caller gets an
      // IsolateExitedException.
      Isolate.exit(
        port,
        _Failure(
          const IsolateExitedException(
            'The isolate entry point returned a value that cannot be sent '
            'between isolates and did not send a result',
          ),
          StackTrace.current,
        ),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Long-lived workers
// ---------------------------------------------------------------------------

/// Starts a worker isolate that answers requests with [handler].
Future<WorkerConnection> startWorker<Q, R>(
  FutureOr<R> Function(Q message) handler, {
  String? debugName,
  required WorkerResultCallback onResult,
  required WorkerErrorCallback onError,
  required WorkerCrashCallback onCrash,
}) async {
  final responses = RawReceivePort();
  final control = RawReceivePort();
  final ready = Completer<SendPort>();

  void closePorts() {
    responses.close();
    control.close();
  }

  responses.handler = (Object? message) {
    switch (message) {
      case SendPort():
        if (!ready.isCompleted) ready.complete(message);
      case _WorkerResult(:final id, :final value):
        onResult(id, value);
      case _WorkerError(:final id, :final error, :final stackTrace):
        onError(id, error, stackTrace);
    }
  };
  control.handler = (Object? message) {
    closePorts();
    final Object error;
    final StackTrace stackTrace;
    if (message == null) {
      error = const IsolateExitedException(
        'The worker isolate exited unexpectedly',
      );
      stackTrace = StackTrace.current;
    } else {
      final remote = _remoteError(message);
      error = remote;
      stackTrace = remote.stackTrace;
    }
    if (ready.isCompleted) {
      onCrash(error, stackTrace);
    } else {
      ready.completeError(error, stackTrace);
    }
  };

  final Isolate isolate;
  try {
    isolate = await Isolate.spawn<_WorkerBootstrap<Object?, Object?>>(
      _workerEntryPoint,
      _WorkerBootstrap<Q, R>(handler, responses.sendPort),
      onError: control.sendPort,
      onExit: control.sendPort,
      errorsAreFatal: true,
      debugName: debugName,
    );
  } catch (_) {
    closePorts();
    rethrow;
  }
  final SendPort inbox;
  try {
    inbox = await ready.future;
  } catch (_) {
    isolate.kill(priority: Isolate.immediate);
    rethrow;
  }
  return _NativeWorkerConnection(isolate, inbox, closePorts);
}

final class _NativeWorkerConnection implements WorkerConnection {
  _NativeWorkerConnection(this._isolate, this._inbox, this._closePorts);

  final Isolate _isolate;
  final SendPort _inbox;
  final void Function() _closePorts;

  @override
  void send(int id, Object? message) =>
      _inbox.send(_WorkerRequest(id, message));

  @override
  void close() {
    _closePorts();
    _isolate.kill(priority: Isolate.immediate);
  }
}

void _workerEntryPoint(_WorkerBootstrap<Object?, Object?> bootstrap) =>
    bootstrap.run();

final class _WorkerBootstrap<Q, R> {
  const _WorkerBootstrap(this.handler, this.replyPort);

  final FutureOr<R> Function(Q message) handler;
  final SendPort replyPort;

  void run() {
    final inbox = RawReceivePort();
    inbox.handler = (Object? message) {
      final request = message as _WorkerRequest;
      _handle(request.id, request.message);
    };
    replyPort.send(inbox.sendPort);
  }

  Future<void> _handle(int id, Object? message) async {
    final R result;
    try {
      result = await handler(message as Q);
    } catch (error, stackTrace) {
      _sendError(id, error, stackTrace);
      return;
    }
    try {
      replyPort.send(_WorkerResult(id, result));
    } catch (error, stackTrace) {
      _sendError(id, error, stackTrace);
    }
  }

  void _sendError(int id, Object error, StackTrace stackTrace) {
    try {
      replyPort.send(_WorkerError(id, error, stackTrace));
    } catch (_) {
      final remote = RemoteError('$error', '$stackTrace');
      replyPort.send(_WorkerError(id, remote, remote.stackTrace));
    }
  }
}

final class _WorkerRequest {
  const _WorkerRequest(this.id, this.message);
  final int id;
  final Object? message;
}

final class _WorkerResult {
  const _WorkerResult(this.id, this.value);
  final int id;
  final Object? value;
}

final class _WorkerError {
  const _WorkerError(this.id, this.error, this.stackTrace);
  final int id;
  final Object error;
  final StackTrace stackTrace;
}
