import 'dart:async';

/// Base type of every exception created by `easy_isolate_service` itself.
///
/// Errors thrown by *your* code inside an isolate are not wrapped: they are
/// re-thrown on the calling side as the original error object (when it can be
/// sent between isolates) or as a `RemoteError`, always together with the
/// stack trace captured inside the isolate.
///
/// Catch this type to handle every failure produced by the package itself
/// (timeouts, cancellations, unexpected exits, ...).
abstract interface class IsolateServiceException implements Exception {
  /// A human readable description of the failure.
  String get message;
}

/// Thrown when a task does not finish within the requested `timeout`.
///
/// The isolate running the task is killed when the timeout fires.
///
/// Extends [TimeoutException], so existing `on TimeoutException` handlers
/// keep working.
class IsolateTimeoutException extends TimeoutException
    implements IsolateServiceException {
  /// Creates an exception for a task that exceeded [duration].
  IsolateTimeoutException(Duration duration, [String? message])
    : super(message ?? 'Isolate task timed out after $duration', duration);

  @override
  String get message => super.message!;

  @override
  String toString() => 'IsolateTimeoutException: $message';
}

/// Thrown when a task is cancelled through an `IsolateCancelToken` or
/// `IsolateService.cancelAll` before it produced a result.
///
/// If the task was already running, its isolate is killed.
class IsolateCancelledException implements IsolateServiceException {
  /// Creates a cancellation exception with an optional [reason].
  const IsolateCancelledException([this.reason]);

  /// The reason given to `IsolateCancelToken.cancel`, if any.
  final String? reason;

  @override
  String get message =>
      reason == null
          ? 'Isolate task was cancelled'
          : 'Isolate task was cancelled: $reason';

  @override
  String toString() => 'IsolateCancelledException: $message';
}

/// Thrown when an isolate terminates without delivering a result.
///
/// This happens, for example, when a `spawn` entry point returns without ever
/// sending a value through its `SendPort`, when the isolate is killed from
/// somewhere else, or when the result cannot be sent back to the caller.
class IsolateExitedException implements IsolateServiceException {
  /// Creates an exception with the given [message].
  const IsolateExitedException(this.message);

  @override
  final String message;

  @override
  String toString() => 'IsolateExitedException: $message';
}

/// Thrown when a `spawn` entry point sends a message that is not of the
/// expected result type.
class IsolateMessageTypeException implements IsolateServiceException {
  /// Creates an exception for a [received] message that is not an [expected].
  const IsolateMessageTypeException({
    required this.expected,
    required this.received,
  });

  /// The result type the caller asked for.
  final Type expected;

  /// The message that was actually received.
  final Object? received;

  @override
  String get message =>
      'Expected a message of type $expected but received '
      '${received.runtimeType}: $received';

  @override
  String toString() => 'IsolateMessageTypeException: $message';
}

/// Thrown by `IsolateWorker.execute` when the worker is closed (or crashed)
/// before the request completed, or when it is used after being closed.
class IsolateWorkerClosedException implements IsolateServiceException {
  /// Creates an exception with an optional custom [message].
  const IsolateWorkerClosedException([
    this.message = 'The isolate worker is closed',
  ]);

  @override
  final String message;

  @override
  String toString() => 'IsolateWorkerClosedException: $message';
}
