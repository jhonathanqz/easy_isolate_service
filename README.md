<h1 align="center">Easy Isolate Service</h1>

<p align="center">
  <a href="https://pub.dev/packages/easy_isolate_service"><img src="https://img.shields.io/pub/v/easy_isolate_service.svg" alt="pub version"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
</p>

Run functions in background isolates without the boilerplate: typed results,
errors re-thrown with the isolate's stack trace, timeouts, cancellation, a
concurrency limit and long-lived workers.

Works in Flutter apps and in plain Dart (CLI, server). Heavy work such as
JSON parsing, image processing or cryptography runs on another thread, so the
UI stays smooth.

## Installation

```bash
dart pub add easy_isolate_service
# or: flutter pub add easy_isolate_service
```

```dart
import 'package:easy_isolate_service/easy_isolate_service.dart';
```

## Usage

### Run a function

```dart
final service = IsolateService.instance;

final total = await service.run(() => expensiveSum(1000000));
```

### Pass a message (typed `compute`)

```dart
List<User> parseUsers(String body) => [
  for (final json in jsonDecode(body) as List) User.fromJson(json),
];

final users = await service.compute(parseUsers, response.body);
```

### Report the result through a `SendPort`

The future completes with the first message the isolate sends (or with the
function's return value if it sends nothing). The isolate is killed afterwards.

```dart
void decode(SendPort port) => port.send(jsonDecode(bigJson));

final json = await service.spawn<Map<String, dynamic>>(decode);
```

### Errors

Errors thrown inside the isolate are re-thrown on your side with the stack
trace from the isolate. You get the original error object when it can be sent
between isolates, otherwise a `RemoteError` with the same message.

```dart
try {
  await service.compute(int.parse, 'not a number');
} on FormatException catch (e, stackTrace) {
  // stackTrace points inside the isolate.
}
```

The package's own failures implement `IsolateServiceException`:

| Exception | When |
| --- | --- |
| `IsolateTimeoutException` | the `timeout` elapsed (also a `TimeoutException`) |
| `IsolateCancelledException` | the task was cancelled |
| `IsolateExitedException` | the isolate ended without a result |
| `IsolateMessageTypeException` | `spawn` received a message that is not a `T` |
| `IsolateWorkerClosedException` | an `IsolateWorker` was closed or crashed |

### Timeouts and cancellation

Both kill the isolate, so runaway work does not keep consuming CPU.

```dart
final result = await service.run(
  () => solve(puzzle),
  timeout: const Duration(seconds: 3),
);

final token = IsolateCancelToken();
final future = service.run(() => render(scene), cancelToken: token);
// e.g. when the user leaves the screen:
token.cancel('screen disposed');

// or stop everything this service is doing:
service.cancelAll();
```

The timeout counts from the moment the isolate starts, not including time
spent waiting in the queue.

### Concurrency limit

A service runs at most `maxConcurrent` isolates at a time (default 5). Extra
calls wait in a FIFO queue; they are never dropped.

```dart
final service = IsolateService(maxConcurrent: 2);

service.runningCount; // tasks running now
service.pendingCount; // tasks waiting for a slot
service.isBusy;       // anything running or waiting
service.hasCapacity;  // would a new task start right away?
service.maxConcurrent = 4; // can be changed at any time
```

### Long-lived worker

Spawning an isolate has a cost. When you run the same work many times, keep a
worker alive and send it messages:

```dart
final worker = await IsolateWorker.spawn<String, Thumbnail>(makeThumbnail);

final thumbs = await Future.wait(paths.map(worker.execute));

await worker.close(); // waits for pending requests; close(force: true) doesn't
```

Each request gets its own result or error, and `execute` accepts a `timeout`.
Workers do not count towards `maxConcurrent`. Always close them when done.

### What can be sent to an isolate?

Functions must be top-level or static functions, or closures that only capture
values that can be sent between isolates (see
[`SendPort.send`](https://api.dart.dev/stable/dart-isolate/SendPort/send.html)).
A closure that captures a `BuildContext`, a `ReceivePort`, a `Socket` or an
object holding one of those fails with an `ArgumentError`. Results and
messages follow the same rules.

## Web

Isolates do not exist on the web. There, `run`, `compute`, `computeParse` and
`IsolateWorker` execute on the main thread (like Flutter's `compute`);
timeouts and cancellation complete the future but cannot interrupt the work.
`spawn` and `spawnParse` throw `UnsupportedError`. Check
`IsolateService.isSupported` to adapt.

## Migration from 1.x

Existing code keeps compiling. Behaviour changes to check:

- **No Flutter dependency.** Nothing changes for Flutter apps.
- **Busy service waits instead of returning `null`.** In 1.x, calls made while
  more than five isolates were running returned `null` (a `TypeError` for
  non-nullable types). They now wait for a free slot. To give up early, use a
  `timeout` or check `hasCapacity` first.
- **Errors from `spawn` / `spawnParse` are real errors.** You get the original
  exception (or a `RemoteError`) with the isolate's stack trace instead of a
  raw `[error, stackTrace]` list, and an `IsolateExitedException` instead of a
  future that never completes.
- **`exit()` is deprecated.** It terminates the calling isolate (the whole app
  when called from the main isolate). Use `cancelAll()`, an
  `IsolateCancelToken` or `Isolate.exit()` directly.
- `package:easy_isolate_service/isolate_service.dart` still works, but the
  recommended import is now
  `package:easy_isolate_service/easy_isolate_service.dart`.

## Support

<a href="https://buymeacoffee.com/jhonathanqr" target="_blank">
  <img src="https://www.buymeacoffee.com/assets/img/custom_images/orange_img.png" alt="Buy Me A Coffee" height="41" width="174">
</a>

Bugs and ideas: [issue tracker](https://github.com/jhonathanqz/easy_isolate_service/issues).

## License

MIT. See [LICENSE](LICENSE).

Made by [Jhonathan Queiroz](https://github.com/jhonathanqz).
