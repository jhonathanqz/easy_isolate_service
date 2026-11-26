/// Run functions in background isolates with typed results, error
/// propagation (with stack traces), timeouts, cancellation, a concurrency
/// limit and long-lived workers.
///
/// ```dart
/// import 'package:easy_isolate_service/easy_isolate_service.dart';
///
/// final result = await IsolateService.instance.run(() => expensiveWork());
/// ```
///
/// Main entry points:
///
/// * [IsolateService] – one-off tasks (`run`, `compute`, `spawn`).
/// * [IsolateWorker] – a long-lived isolate answering many requests.
/// * [IsolateCancelToken] – cancels tasks from the outside.
/// * [IsolateServiceException] – base of the exceptions thrown by the package.
library;

export 'src/cancel_token.dart';
export 'src/exceptions.dart';
export 'src/isolate_service.dart';
export 'src/isolate_worker.dart';
