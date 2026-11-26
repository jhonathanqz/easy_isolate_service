import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'cancel_token.dart';
import 'exceptions.dart';
import 'platform/platform.dart' as platform;

/// Runs functions in background isolates.
///
/// Use the shared [instance] or create your own service with a different
/// [maxConcurrent] limit:
///
/// ```dart
/// final sum = await IsolateService.instance.run(() => heavySum(1000000));
/// ```
///
/// Every method that starts an isolate:
///
/// * returns a typed [Future] with the result;
/// * re-throws errors raised inside the isolate on the calling side, with the
///   isolate's stack trace (the original error object when it can be sent
///   between isolates, otherwise a [RemoteError]);
/// * accepts an optional `timeout` and `cancelToken` which kill the isolate
///   when they fire;
/// * counts towards [maxConcurrent]. Calls made while the limit is reached
///   wait in a FIFO queue until a slot is free (see [pendingCount]).
///
/// Functions sent to an isolate must be sendable: top-level or static
/// functions, or closures that only capture sendable values (see
/// [SendPort.send]). A closure that captures, for example, a `BuildContext`,
/// a `ReceivePort` or a `Socket` cannot be sent and the call fails with an
/// [ArgumentError].
///
/// ### Web
///
/// Isolates do not exist on the web. There, [run], [compute] and
/// [computeParse] execute the function on the main thread after the current
/// event (like Flutter's `compute`), timeouts and cancellation complete the
/// future but cannot interrupt the function, and [spawn] / [spawnParse] fail
/// with an [UnsupportedError]. Check [isSupported] to adapt.
class IsolateService {
  /// Creates a service that runs at most [maxConcurrent] isolates at a time.
  ///
  /// Most apps only need the shared [instance].
  IsolateService({int maxConcurrent = defaultMaxConcurrent})
    : _maxConcurrent = _checkLimit(maxConcurrent);

  /// The default value of [maxConcurrent].
  static const int defaultMaxConcurrent = 5;

  static IsolateService? _instance;

  /// The shared service used by most apps.
  static IsolateService get instance => _instance ??= IsolateService();

  /// Whether real isolates are available on the current platform.
  ///
  /// `false` on the web, where work runs on the main thread instead.
  static bool get isSupported => platform.supportsIsolates;

  int _maxConcurrent;
  final Queue<_Task<Object?>> _queue = Queue<_Task<Object?>>();
  final Set<_Task<Object?>> _running = <_Task<Object?>>{};

  /// The maximum number of isolates this service runs at the same time.
  ///
  /// Additional calls wait in a queue. Changing the value takes effect
  /// immediately: raising it starts queued tasks; lowering it never stops
  /// tasks that are already running.
  int get maxConcurrent => _maxConcurrent;

  set maxConcurrent(int value) {
    _maxConcurrent = _checkLimit(value);
    _pump();
  }

  /// Number of tasks currently running in an isolate.
  int get runningCount => _running.length;

  /// Number of tasks waiting for a free slot.
  int get pendingCount => _queue.length;

  /// Whether any task is running or waiting.
  bool get isBusy => _running.isNotEmpty || _queue.isNotEmpty;

  /// Whether a new task would start immediately instead of waiting.
  bool get hasCapacity => _running.length < _maxConcurrent;

  /// Runs [function] in a new isolate and returns its result.
  ///
  /// Errors thrown by [function] (synchronously or by the returned future)
  /// are re-thrown with their original stack trace.
  ///
  /// If [timeout] is given and the isolate does not finish in time (measured
  /// from the moment it starts, not including the time spent waiting in the
  /// queue), it is killed and the future fails with an
  /// [IsolateTimeoutException]. Cancelling [cancelToken] kills the isolate
  /// (or removes the task from the queue) and fails the future with an
  /// [IsolateCancelledException].
  ///
  /// [debugName] names the isolate in DevTools and the debugger.
  ///
  /// ```dart
  /// final user = await IsolateService.instance.run(
  ///   () => User.fromJson(jsonDecode(body) as Map<String, dynamic>),
  ///   timeout: const Duration(seconds: 5),
  /// );
  /// ```
  Future<R> run<R>(
    FutureOr<R> Function() function, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  }) => _schedule<R>(
    () => platform.startRun<R>(function, debugName: debugName),
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Runs `callback(message)` in a new isolate and returns its result.
  ///
  /// A typed equivalent of Flutter's `compute`. See [run] for the meaning of
  /// [timeout], [cancelToken] and [debugName].
  ///
  /// ```dart
  /// final data = await IsolateService.instance.compute(parseItems, body);
  /// ```
  Future<R> compute<Q, R>(
    FutureOr<R> Function(Q message) callback,
    Q message, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  }) => run<R>(
    _bind<Q, R>(callback, message),
    timeout: timeout,
    cancelToken: cancelToken,
    debugName: debugName,
  );

  /// Runs `call(response)` in a new isolate and returns its result.
  ///
  /// Kept for compatibility with 1.x; prefer the typed [compute].
  Future<T> computeParse<T>(
    FutureOr<T> Function(dynamic) call,
    dynamic response, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  }) => compute<dynamic, T>(
    call,
    response,
    timeout: timeout,
    cancelToken: cancelToken,
    debugName: debugName,
  );

  /// Spawns an isolate running [function], which receives a [SendPort] to
  /// report its result.
  ///
  /// The future completes with the **first** message of type [T] sent
  /// through the port, after which the isolate is killed. If [function]
  /// returns without sending anything, its return value is used instead
  /// (when it is a [T]); otherwise the future fails with an
  /// [IsolateExitedException].
  ///
  /// The future fails with:
  ///
  /// * the error (and stack trace) thrown by [function];
  /// * a [RemoteError] for uncaught asynchronous errors in the isolate;
  /// * an [IsolateMessageTypeException] if the first message is not a [T];
  /// * an [IsolateTimeoutException] / [IsolateCancelledException] when
  ///   [timeout] / [cancelToken] fire.
  ///
  /// ```dart
  /// void parse(SendPort port) => port.send(jsonDecode(body));
  ///
  /// final json = await IsolateService.instance.spawn<Map<String, dynamic>>(
  ///   parse,
  /// );
  /// ```
  ///
  /// Not supported on the web.
  Future<T> spawn<T>(
    FutureOr<Object?> Function(SendPort sendPort) function, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  }) => _spawn<T>(function, timeout, cancelToken, debugName);

  /// Same as [spawn], for entry points with an untyped return value.
  ///
  /// Kept for compatibility with 1.x; prefer [spawn].
  Future<T> spawnParse<T>(
    dynamic Function(SendPort port) call, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  }) => _spawn<T>(call, timeout, cancelToken, debugName);

  Future<T> _spawn<T>(
    FutureOr<Object?> Function(SendPort port) function,
    Duration? timeout,
    IsolateCancelToken? cancelToken,
    String? debugName,
  ) async {
    final outcome = await _schedule<platform.SpawnOutcome>(
      () => platform.startSpawn(function, debugName: debugName),
      timeout: timeout,
      cancelToken: cancelToken,
    );
    final value = outcome.value;
    if (value is T) return value;
    if (outcome.sent) {
      throw IsolateMessageTypeException(expected: T, received: value);
    }
    throw IsolateExitedException(
      'The isolate finished without sending a result of type $T',
    );
  }

  /// Kills [isolate].
  ///
  /// Only needed for isolates you created yourself; tasks started by this
  /// service are cleaned up automatically, and can be stopped with a
  /// [IsolateCancelToken] or [cancelAll].
  ///
  /// Returns `true` once the kill request was sent.
  Future<bool> kill(
    Isolate isolate, {
    int priority = Isolate.beforeNextEvent,
  }) async {
    isolate.kill(priority: priority);
    return true;
  }

  /// Cancels every running and queued task started by this service.
  ///
  /// Running isolates are killed, and all affected futures fail with an
  /// [IsolateCancelledException] carrying [reason].
  void cancelAll([String? reason]) {
    final tasks = [..._queue, ..._running];
    for (final task in tasks) {
      task.abort(IsolateCancelledException(reason));
    }
  }

  /// Terminates the **current** isolate with [Isolate.exit].
  ///
  /// Calling this from the main isolate terminates the whole app, which is
  /// almost never what you want. It never returns.
  @Deprecated(
    'Terminates the calling isolate (the whole app when called from the main '
    'isolate). Use cancelAll(), an IsolateCancelToken or Isolate.exit() '
    'directly. Will be removed in 3.0.0.',
  )
  Future<bool> exit() async => platform.exitCurrentIsolate();

  // -------------------------------------------------------------------------
  // Scheduling
  // -------------------------------------------------------------------------

  Future<R> _schedule<R>(
    platform.TaskHandle<R> Function() start, {
    Duration? timeout,
    IsolateCancelToken? cancelToken,
  }) {
    if (timeout != null && timeout.isNegative) {
      throw ArgumentError.value(timeout, 'timeout', 'must not be negative');
    }
    final task = _Task<R>(this, start, timeout);
    _queue.add(task);
    if (cancelToken != null) {
      task.unsubscribe = cancelToken.addListener(
        () => task.abort(IsolateCancelledException(cancelToken.reason)),
      );
    }
    _pump();
    return task.future;
  }

  void _pump() {
    while (_running.length < _maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      _running.add(task);
      task.start();
    }
  }

  void _onTaskDone(_Task<Object?> task) {
    if (_running.remove(task)) {
      _pump();
    } else {
      _queue.remove(task);
    }
  }

  static int _checkLimit(int value) =>
      RangeError.checkValueInInterval(value, 1, 1 << 20, 'maxConcurrent');

  // Created in its own scope so the closure sent to the isolate captures
  // nothing but [callback] and [message].
  static FutureOr<R> Function() _bind<Q, R>(
    FutureOr<R> Function(Q message) callback,
    Q message,
  ) => () => callback(message);
}

final class _Task<R> {
  _Task(this._service, this._start, this._timeout);

  final IsolateService _service;
  final platform.TaskHandle<R> Function() _start;
  final Duration? _timeout;
  final Completer<R> _completer = Completer<R>();
  platform.TaskHandle<R>? _handle;
  Timer? _timer;
  void Function()? unsubscribe;
  bool _done = false;

  Future<R> get future => _completer.future;

  void start() {
    if (_done) return;
    final platform.TaskHandle<R> handle;
    try {
      handle = _start();
    } catch (error, stackTrace) {
      _fail(error, stackTrace);
      return;
    }
    _handle = handle;
    handle.result.then(_succeed, onError: _fail);
    final timeout = _timeout;
    if (timeout != null && !_done) {
      _timer = Timer(timeout, () => abort(IsolateTimeoutException(timeout)));
    }
  }

  void abort(Object error) {
    if (_done) return;
    final stackTrace = StackTrace.current;
    _handle?.kill(error, stackTrace);
    _fail(error, stackTrace);
  }

  void _succeed(R value) {
    if (_done) return;
    _finish();
    _completer.complete(value);
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (_done) return;
    _finish();
    _completer.completeError(error, stackTrace);
  }

  void _finish() {
    _done = true;
    _timer?.cancel();
    unsubscribe?.call();
    _service._onTaskDone(this);
  }
}
