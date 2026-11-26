// Web implementation: isolates are not available, so `run`-style work is
// executed on the main thread (like Flutter's `compute` does on the web) and
// `spawn`-style work, which needs a `SendPort`, is unsupported.

import 'dart:async';
import 'dart:isolate';

import 'task_handle.dart';

/// Whether real isolates are available on this platform.
const bool supportsIsolates = false;

/// Terminates the current isolate.
Never exitCurrentIsolate() =>
    throw UnsupportedError('Isolate.exit is not supported on the web');

final class _InlineTask<R> implements TaskHandle<R> {
  _InlineTask(Future<R> work) {
    work.then(
      (value) {
        if (!_completer.isCompleted) _completer.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_completer.isCompleted) {
          _completer.completeError(error, stackTrace);
        }
      },
    );
  }

  final Completer<R> _completer = Completer<R>();

  @override
  Future<R> get result => _completer.future;

  @override
  void kill(Object error, StackTrace stackTrace) {
    // Code running on the main thread cannot be interrupted; its result is
    // simply discarded.
    if (!_completer.isCompleted) _completer.completeError(error, stackTrace);
  }
}

/// Runs [computation] on the main thread, after the current event.
TaskHandle<R> startRun<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) => _InlineTask<R>(Future<R>(computation));

/// Not supported on the web: completes with an [UnsupportedError].
TaskHandle<SpawnOutcome> startSpawn(
  FutureOr<Object?> Function(SendPort port) entryPoint, {
  String? debugName,
}) => _InlineTask<SpawnOutcome>(
  Future<SpawnOutcome>.error(
    UnsupportedError(
      'IsolateService.spawn and spawnParse need isolates and are not '
      'supported on the web. Use run or compute instead.',
    ),
  ),
);

/// Starts a "worker" that runs [handler] on the main thread.
Future<WorkerConnection> startWorker<Q, R>(
  FutureOr<R> Function(Q message) handler, {
  String? debugName,
  required WorkerResultCallback onResult,
  required WorkerErrorCallback onError,
  required WorkerCrashCallback onCrash,
}) async => _InlineWorkerConnection<Q, R>(handler, onResult, onError);

final class _InlineWorkerConnection<Q, R> implements WorkerConnection {
  _InlineWorkerConnection(this._handler, this._onResult, this._onError);

  final FutureOr<R> Function(Q message) _handler;
  final WorkerResultCallback _onResult;
  final WorkerErrorCallback _onError;
  bool _closed = false;

  @override
  void send(int id, Object? message) {
    Future<R>(() => _handler(message as Q)).then(
      (value) {
        if (!_closed) _onResult(id, value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_closed) _onError(id, error, stackTrace);
      },
    );
  }

  @override
  void close() => _closed = true;
}
