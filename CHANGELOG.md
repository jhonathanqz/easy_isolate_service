## 2.0.1

- Documentation: complete README rewrite with examples and API reference.

## 2.0.0

A rewrite focused on correctness, plus new features. The 1.x method
signatures still compile; see **Migration from 1.x** in the README for the
behaviour changes.

### Breaking changes

- **The package no longer depends on Flutter.** It is now a pure Dart package
  that works in Flutter apps (unchanged usage) and in Dart CLI/server apps.
- Minimum Dart SDK is now 3.7 (Flutter 3.29).
- When the concurrency limit is reached, calls now **wait in a queue** instead
  of returning `null` (which, for non-nullable types, threw a `TypeError`).
  The limit is now exactly `maxConcurrent` (default 5; it was effectively 6).
- Errors from `spawn` / `spawnParse` are now the original error with the
  isolate's stack trace (or a `RemoteError`), instead of a raw `List`.
- `spawn` / `spawnParse` now fail with an `IsolateExitedException` when the
  isolate ends without producing a result, instead of hanging forever or
  throwing an uncatchable error.
- `spawn` now fails with an `IsolateMessageTypeException` when the first
  message is not a `T`.
- `IsolateService.instance` is now typed as `IsolateService` (the
  `IsolateServiceImpl` / `IISolateService` classes in `lib/src` were removed;
  they were never exported).

### Fixed

- `spawn` decremented the running counter before the isolate finished, so the
  limit was never enforced for it.
- `spawnParse` never completed (and leaked its port and isolate) when the
  isolate threw an error.
- `spawn` ignored the entry point's return value and could never complete
  when the entry point returned without sending (`completeError(null)`).
- `kill` refused to kill isolates while "too many" were running.
- Every task now closes its ports and kills its isolate on completion,
  failure, timeout or cancellation.
- `spawn` now accepts entry points returning `void`, so
  `spawn<String>((port) => port.send('x'))` compiles (the 1.x README example
  did not).

### Added

- `timeout`, `cancelToken` and `debugName` parameters on `run`, `compute`,
  `computeParse`, `spawn` and `spawnParse`. Timeouts and cancellation kill the
  isolate.
- `IsolateCancelToken` to cancel one or many tasks.
- Typed `compute<Q, R>(callback, message)`.
- `IsolateWorker<Q, R>`: a long-lived isolate that serves many requests, with
  per-request errors, timeouts and graceful or forced `close()`.
- Exceptions: `IsolateServiceException` (base), `IsolateTimeoutException`
  (a `TimeoutException`), `IsolateCancelledException`,
  `IsolateExitedException`, `IsolateMessageTypeException`,
  `IsolateWorkerClosedException`.
- Running-state queries: `runningCount`, `pendingCount`, `isBusy`,
  `hasCapacity`, and a configurable `maxConcurrent` (constructor and setter).
- `cancelAll()` to stop every task of a service.
- `IsolateService.isSupported`, and a web fallback: `run`, `compute`,
  `computeParse` and `IsolateWorker` run on the main thread on the web;
  `spawn` / `spawnParse` throw `UnsupportedError` there.
- New main library `package:easy_isolate_service/easy_isolate_service.dart`
  (`package:easy_isolate_service/isolate_service.dart` still works).
- API documentation, an example, and a full test suite.

### Deprecated

- `exit()`: it terminates the *calling* isolate, which from the main isolate
  means the whole app. Use `cancelAll()`, an `IsolateCancelToken`, or
  `Isolate.exit()` directly.

## 1.0.2

- Update Readme

## 1.0.1

- Add check isolates running and block of the five isolates.

## 1.0.0

- First release
