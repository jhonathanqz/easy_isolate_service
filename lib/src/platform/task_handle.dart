// Internal contracts shared by the native and web platform implementations.

/// A unit of work started on the current platform.
abstract interface class TaskHandle<R> {
  /// Completes with the result of the work, or with its error.
  Future<R> get result;

  /// Stops the work (killing its isolate on native platforms) and completes
  /// [result] with [error], unless it has already completed.
  void kill(Object error, StackTrace stackTrace);
}

/// What a `spawn` entry point produced.
///
/// [sent] is `true` when [value] is the first message sent through the
/// entry point's `SendPort`, and `false` when it is the value the entry point
/// returned without sending anything.
typedef SpawnOutcome = ({bool sent, Object? value});

/// Connection to a long-lived worker.
abstract interface class WorkerConnection {
  /// Sends a request with the given [id]. Throws if [message] cannot be sent.
  void send(int id, Object? message);

  /// Terminates the worker. No callback is invoked afterwards.
  void close();
}

/// Called when the worker answered request [id] with [value].
typedef WorkerResultCallback = void Function(int id, Object? value);

/// Called when the worker's handler failed for request [id].
typedef WorkerErrorCallback =
    void Function(int id, Object error, StackTrace stackTrace);

/// Called when the worker terminated unexpectedly.
typedef WorkerCrashCallback =
    void Function(Object error, StackTrace stackTrace);
