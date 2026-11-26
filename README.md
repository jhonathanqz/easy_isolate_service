<h1 align="center">Easy Isolate Service</h1>

<p align="center">
  <strong>Run heavy work in background isolates with typed results, real stack traces, timeouts, cancellation, a concurrency limit and long-lived workers.</strong>
</p>

<p align="center">
  <a href="https://pub.dev/packages/easy_isolate_service"><img src="https://img.shields.io/pub/v/easy_isolate_service.svg?label=pub&color=0175C2" alt="pub version"></a>
  <a href="https://pub.dev/packages/easy_isolate_service/score"><img src="https://img.shields.io/pub/likes/easy_isolate_service?color=0175C2" alt="pub likes"></a>
  <a href="https://pub.dev/packages/easy_isolate_service/score"><img src="https://img.shields.io/pub/points/easy_isolate_service?color=0175C2" alt="pub points"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
  <a href="https://dart.dev"><img src="https://img.shields.io/badge/Dart-3.7%2B-0175C2?logo=dart&logoColor=white" alt="Dart 3.7+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.29%2B-02569B?logo=flutter&logoColor=white" alt="Flutter 3.29+"></a>
</p>

---

Dart runs your code on a single thread per isolate. In a Flutter app that
thread also builds and paints the UI, so any task that takes longer than a
frame (about 16 ms at 60 Hz) makes animations stutter and taps feel ignored,
which is the "jank" users notice. Parsing a large JSON response, resizing an
image or hashing a file can easily take hundreds of milliseconds. Moving that
work to a background isolate keeps the UI thread free, and
`easy_isolate_service` makes doing so a one-liner while handling the parts
that are easy to get wrong: errors, timeouts, cancellation, limits and
cleanup.

## Features

- **Typed results**: `run<R>`, `compute<Q, R>` and `spawn<T>` return a `Future`
  of the exact type you expect.
- **Real errors**: exceptions thrown inside the isolate are re-thrown on your
  side as the original object (or a `RemoteError`), with the isolate's stack
  trace.
- **Timeouts that kill the isolate**: runaway work does not keep burning CPU.
- **Cancellation** with `IsolateCancelToken` (one token, many tasks) or
  `cancelAll()`.
- **Concurrency limit with a FIFO queue**: at most `maxConcurrent` isolates at
  once; extra calls wait, they are never dropped. Inspect `runningCount`,
  `pendingCount`, `isBusy` and `hasCapacity`.
- **Long-lived workers**: `IsolateWorker<Q, R>` keeps one isolate alive to
  answer many requests without paying the spawn cost each time.
- **No Flutter dependency**: works in Flutter apps and in plain Dart (CLI,
  server).
- **Web fallback**: on the web, `run`, `compute` and `IsolateWorker` run on
  the main thread, so the same code compiles everywhere.
- **Automatic cleanup**: every task closes its ports and kills its isolate on
  success, failure, timeout or cancellation.

## Table of contents

- [Installation](#installation)
- [Quick start](#quick-start)
- [Usage examples](#usage-examples)
  - [Parse a large JSON response off the UI thread](#parse-a-large-json-response-off-the-ui-thread)
  - [Process images and bytes](#process-images-and-bytes)
  - [Typed `compute<Q, R>`](#typed-computeq-r)
  - [`spawn` with a `SendPort` (and progress reporting)](#spawn-with-a-sendport-and-progress-reporting)
  - [Error handling](#error-handling)
  - [Timeouts](#timeouts)
  - [Cancellation from a Flutter widget](#cancellation-from-a-flutter-widget)
  - [Concurrency limit and queue inspection](#concurrency-limit-and-queue-inspection)
  - [Long-lived `IsolateWorker`](#long-lived-isolateworker)
  - [Inside a Flutter widget with `FutureBuilder`](#inside-a-flutter-widget-with-futurebuilder)
  - [Web behavior](#web-behavior)
- [What can be sent to an isolate?](#what-can-be-sent-to-an-isolate)
- [API reference](#api-reference)
- [When to use what](#when-to-use-what)
- [FAQ and troubleshooting](#faq-and-troubleshooting)
- [Migration from 1.x](#migration-from-1x)
- [Contributing](#contributing)
- [License](#license)

## Installation

```bash
flutter pub add easy_isolate_service
# or, in a pure Dart project:
dart pub add easy_isolate_service
```

Or add it to `pubspec.yaml` manually:

```yaml
dependencies:
  easy_isolate_service: ^2.0.1
```

Then import it:

```dart
import 'package:easy_isolate_service/easy_isolate_service.dart';
```

Requirements: Dart 3.7 or newer (Flutter 3.29 or newer).

## Quick start

```dart
import 'package:easy_isolate_service/easy_isolate_service.dart';

// Top-level (or static) functions can always be sent to an isolate.
int fibonacci(int n) => n < 2 ? n : fibonacci(n - 1) + fibonacci(n - 2);

Future<void> main() async {
  final service = IsolateService.instance;

  // Run a closure in a new isolate.
  final a = await service.run(() => fibonacci(35));

  // Pass a message to a function, like Flutter's `compute`.
  final b = await service.compute(fibonacci, 30);

  print('$a, $b');
}
```

`IsolateService.instance` is a shared service that is fine for most apps.
Create your own `IsolateService(maxConcurrent: n)` when you want a separate
queue with a different limit.

## Usage examples

### Parse a large JSON response off the UI thread

`jsonDecode` on a multi-megabyte body can block the UI thread for a long
time. Fetch the body as a string, then decode **and** map it to your models
in an isolate. Both steps are expensive, so do both there.

```dart
import 'dart:convert';

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:http/http.dart' as http;

class Product {
  Product({required this.id, required this.name, required this.price});

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: json['id'] as int,
    name: json['name'] as String,
    price: (json['price'] as num).toDouble(),
  );

  final int id;
  final String name;
  final double price;
}

// Top-level: runs inside the isolate.
List<Product> parseProducts(String body) => [
  for (final item in jsonDecode(body) as List<dynamic>)
    Product.fromJson(item as Map<String, dynamic>),
];

Future<List<Product>> fetchProducts() async {
  final response = await http.get(Uri.parse('https://api.example.com/products'));
  return IsolateService.instance.compute(parseProducts, response.body);
}
```

With **Dio**, ask for the raw string so Dio does not decode the JSON on the
main thread first:

```dart
import 'package:dio/dio.dart';

final dio = Dio();

Future<List<Product>> fetchProducts() async {
  final response = await dio.get<String>(
    'https://api.example.com/products',
    options: Options(responseType: ResponseType.plain),
  );
  return IsolateService.instance.compute(parseProducts, response.data!);
}
```

`Product` is a plain Dart class, so the list can be sent back to the main
isolate. See [What can be sent to an isolate?](#what-can-be-sent-to-an-isolate).

### Process images and bytes

`Uint8List` and other typed data can be sent to and from isolates. This
example uses [`package:image`](https://pub.dev/packages/image) to create a
thumbnail without freezing the UI:

```dart
import 'dart:typed_data';

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:image/image.dart' as img;

// Top-level: decode, resize and re-encode inside the isolate.
Uint8List makeThumbnail(Uint8List original) {
  final image = img.decodeImage(original);
  if (image == null) throw const FormatException('Unsupported image format');
  final thumbnail = img.copyResize(image, width: 320);
  return img.encodeJpg(thumbnail, quality: 85);
}

Future<Uint8List> thumbnailFor(Uint8List photoBytes) =>
    IsolateService.instance.compute(
      makeThumbnail,
      photoBytes,
      debugName: 'thumbnail', // shows up in DevTools
    );
```

Display the result with `Image.memory(bytes)`.

### Typed `compute<Q, R>`

`compute` takes a one-argument function and its message. The types are
inferred, but you can spell them out. Use a record when you need several
arguments:

```dart
// One argument.
int countWords(String text) => text.split(RegExp(r'\s+')).length;

final words = await IsolateService.instance.compute<String, int>(
  countWords,
  longText,
);

// Several arguments: pass a record.
List<String> search((List<String> lines, String query) args) {
  final (lines, query) = args;
  return [for (final line in lines) if (line.contains(query)) line];
}

final matches = await IsolateService.instance.compute(
  search,
  (logLines, 'ERROR'),
);
```

`callback` may also be `async`; the isolate awaits it:

```dart
import 'dart:io';

Future<int> checksum(String path) async {
  final bytes = await File(path).readAsBytes();
  return bytes.fold<int>(0, (sum, byte) => (sum + byte) & 0xFFFFFFFF);
}

final sum = await IsolateService.instance.compute(checksum, '/data/big.bin');
```

### `spawn` with a `SendPort` (and progress reporting)

`spawn<T>` passes a `SendPort` to your entry point. The future completes with
the **first** message of type `T` sent through that port, and the isolate is
killed right after. If the entry point sends nothing, its return value is used
instead.

```dart
import 'dart:isolate';

void loadConfig(SendPort port) {
  final config = parseHugeConfig(); // your own top-level function
  port.send(config);                // completes the future
}

final config = await IsolateService.instance.spawn<Map<String, dynamic>>(
  loadConfig,
);

// A closure works too, as long as it only captures sendable values.
final greeting = await IsolateService.instance.spawn<String>(
  (port) => port.send('Hello from another isolate'),
);
```

Because the first message is the result, `spawn`'s own port cannot carry
progress updates. To report progress, pass **your own** `SendPort` as part of
the message and listen on the matching `ReceivePort`:

```dart
import 'dart:isolate';

// Runs in the isolate: reports progress, then returns the result.
int indexDocuments((SendPort progress, List<String> paths) args) {
  final (progress, paths) = args;
  for (var i = 0; i < paths.length; i++) {
    indexOne(paths[i]); // your own top-level function
    progress.send((i + 1) / paths.length);
  }
  return paths.length;
}

Future<int> indexAll(List<String> paths) async {
  final progressPort = ReceivePort();
  progressPort.listen((value) {
    final percent = ((value as double) * 100).round();
    print('Indexing: $percent%'); // or update a ValueNotifier / setState
  });
  try {
    return await IsolateService.instance.compute(
      indexDocuments,
      (progressPort.sendPort, paths),
    );
  } finally {
    progressPort.close();
  }
}
```

Pass `progressPort.sendPort` in the message (as above) rather than
referencing `progressPort` inside a closure: a `ReceivePort` cannot be sent to
another isolate, but a `SendPort` can. Messages travel on different ports, so
the last progress update may arrive slightly after the result.

`spawn` is not available on the web (see [Web behavior](#web-behavior)).

### Error handling

Errors thrown by your code inside the isolate are re-thrown as the original
error object when it can be sent between isolates, otherwise as a
`RemoteError` with the same message. The stack trace always comes from the
isolate. Failures produced by the package itself implement
`IsolateServiceException`.

```dart
import 'dart:developer';

Future<List<Product>?> loadProducts(String body) async {
  try {
    return await IsolateService.instance.compute(
      parseProducts,
      body,
      timeout: const Duration(seconds: 5),
    );
  } on FormatException catch (e, stackTrace) {
    // Thrown by jsonDecode inside the isolate; stackTrace points there.
    log('Invalid JSON: ${e.message}', stackTrace: stackTrace);
  } on IsolateTimeoutException catch (e) {
    log('Parsing took longer than ${e.duration}');
  } on IsolateCancelledException catch (e) {
    log('Cancelled: ${e.reason}');
  } on IsolateExitedException catch (e) {
    log('The isolate died without a result: ${e.message}');
  } on RemoteError catch (e) {
    // Your error could not be sent between isolates; message and stack
    // trace are preserved as text.
    log('Remote failure: $e', stackTrace: e.stackTrace);
  } on IsolateServiceException catch (e) {
    // Any other failure produced by the package.
    log(e.message);
  }
  return null;
}
```

Notes:

- `IsolateTimeoutException` extends `TimeoutException`, so existing
  `on TimeoutException` handlers keep working.
- `spawn<T>` fails with an `IsolateMessageTypeException` when the first
  message is not a `T` (for example `spawn<int>` receiving a `String`).
- When the function or message cannot be sent (see
  [FAQ](#faq-and-troubleshooting)), the future fails with an
  `ArgumentError`.

### Timeouts

A `timeout` kills the isolate when it fires, and the future fails with an
`IsolateTimeoutException`. It is measured from the moment the isolate
starts; time spent waiting in the queue does not count.

```dart
try {
  final route = await IsolateService.instance.run(
    () => findShortestRoute(graph, from, to),
    timeout: const Duration(seconds: 3),
  );
  showRoute(route);
} on IsolateTimeoutException {
  showMessage('Route calculation took too long, showing a simpler route.');
}
```

Every method that starts an isolate accepts `timeout`: `run`, `compute`,
`computeParse`, `spawn` and `spawnParse`. `IsolateWorker.execute` accepts one
too, with a difference: the worker is **not** interrupted, only that request's
future fails (see [Long-lived `IsolateWorker`](#long-lived-isolateworker)).

### Cancellation from a Flutter widget

Cancel work that is no longer needed, for example when the user types a new
query or leaves the screen. Cancelling kills a running isolate (or removes a
queued task) and fails its future with an `IsolateCancelledException`.

```dart
import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:flutter/material.dart';

// Top-level: filters a large catalog inside the isolate.
List<Product> filterProducts((List<Product> products, String query) args) {
  final (products, query) = args;
  final q = query.toLowerCase();
  return [
    for (final p in products)
      if (p.name.toLowerCase().contains(q)) p,
  ];
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.products});

  final List<Product> products;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  IsolateCancelToken? _token;
  List<Product> _results = const [];

  Future<void> _onQueryChanged(String query) async {
    _token?.cancel('superseded by a new query');
    final token = _token = IsolateCancelToken();
    try {
      final results = await IsolateService.instance.compute(
        filterProducts,
        (widget.products, query),
        cancelToken: token,
      );
      if (mounted) setState(() => _results = results);
    } on IsolateCancelledException {
      // A newer query started, or the page was closed. Nothing to do.
    }
  }

  @override
  void dispose() {
    _token?.cancel('SearchPage disposed');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(onChanged: _onQueryChanged),
      Expanded(
        child: ListView(
          children: [for (final p in _results) ListTile(title: Text(p.name))],
        ),
      ),
    ],
  );
}
```

One token can cancel many tasks at once: pass the same token to several calls
and call `cancel()` once. A token can only be cancelled once; create a new
one for new work. To stop everything a service is doing, call
`service.cancelAll('reason')`.

`IsolateCancelToken` also exposes `isCancelled`, `reason`, a `whenCancelled`
future and `addListener`, which is handy to cancel other work (HTTP requests,
timers) with the same token.

### Concurrency limit and queue inspection

Each service runs at most `maxConcurrent` isolates at the same time (default
`IsolateService.defaultMaxConcurrent`, which is 5). Extra calls wait in a
FIFO queue.

```dart
// Isolates are not free: limit them to the number of cores you want to use.
final service = IsolateService(maxConcurrent: 2);

final futures = [
  for (final photo in photos) service.compute(makeThumbnail, photo),
];

print('running: ${service.runningCount}'); // 2
print('queued:  ${service.pendingCount}'); // photos.length - 2
print('busy:    ${service.isBusy}');       // true

final thumbnails = await Future.wait(futures);
```

Use `hasCapacity` to skip optional work instead of queueing it:

```dart
void prefetchNextPage(String body) {
  final service = IsolateService.instance;
  if (!service.hasCapacity) return; // all slots busy: not worth waiting
  service.compute(parseProducts, body).then(cache.store).ignore();
}
```

The limit can be changed at any time. Raising it starts queued tasks right
away; lowering it never stops tasks that are already running.

```dart
// import 'dart:io' for Platform (not available on the web).
service.maxConcurrent = (Platform.numberOfProcessors - 1).clamp(1, 8);
```

Values below 1 throw a `RangeError`.

### Long-lived `IsolateWorker`

Spawning an isolate costs a few milliseconds and some memory. When you run the
same kind of work many times, keep one isolate alive and send it messages.
Each `execute` call gets its own result or error, and an error in one request
does not affect the others.

```dart
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:easy_isolate_service/easy_isolate_service.dart';

// Top-level: runs inside the worker isolate for every request.
String sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

class FileHasher {
  // Started once; concurrent calls to `hash` share the same worker.
  final Future<IsolateWorker<Uint8List, String>> _worker =
      IsolateWorker.spawn<Uint8List, String>(sha256Hex, debugName: 'hasher');

  Future<String> hash(Uint8List bytes) async {
    final worker = await _worker;
    return worker.execute(bytes, timeout: const Duration(seconds: 10));
  }

  /// Waits for pending requests, then stops the isolate.
  Future<void> dispose() async => (await _worker).close();
}

Future<void> hashAll(List<Uint8List> fileContents) async {
  final hasher = FileHasher();
  try {
    final hashes = await Future.wait(fileContents.map(hasher.hash));
    print(hashes);
  } finally {
    await hasher.dispose();
  }
}
```

The handler can be `async` and can hold state in top-level or static
variables of the worker isolate (for example a cache), since the isolate stays
alive between requests.

Closing a worker:

```dart
await worker.close();             // graceful: waits for pending requests
await worker.close(force: true);  // kills now; pending requests fail with
                                  // IsolateWorkerClosedException
```

Useful properties: `isClosed`, `pendingCount`, `debugName` and the `done`
future, which completes when the worker shuts down (because of `close()` or
because the isolate crashed; in that case all pending requests fail).

Things to know:

- **Always call `close()`**, or the isolate stays alive. In Flutter, do it in
  `dispose()` of the widget or the object that owns the worker.
- `execute(message, timeout: ...)` fails that request with an
  `IsolateTimeoutException` but does **not** interrupt the worker; the late
  response is discarded. Use `IsolateService.run` with a timeout when the work
  itself must be killed.
- Calling `execute` on a closed worker fails with an
  `IsolateWorkerClosedException`.
- Requests are delivered in order; with an `async` handler, requests may
  interleave.
- Workers do not count towards `IsolateService.maxConcurrent`.

### Inside a Flutter widget with `FutureBuilder`

Create the future once (in `initState`), not in `build`, or a new isolate
would be started on every rebuild.

```dart
import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:flutter/material.dart';

class Report {
  const Report({required this.rows, required this.total});
  final int rows;
  final double total;
}

// Top-level: parses a big CSV export inside the isolate.
Report buildReport(String csv) {
  var rows = 0;
  var total = 0.0;
  for (final line in csv.split('\n').skip(1)) {
    if (line.trim().isEmpty) continue;
    total += double.parse(line.split(',').last);
    rows++;
  }
  return Report(rows: rows, total: total);
}

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.csv});

  final String csv;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final _cancelToken = IsolateCancelToken();
  late final Future<Report> _report;

  @override
  void initState() {
    super.initState();
    _report = IsolateService.instance.compute(
      buildReport,
      widget.csv, // pass the data, not `widget` or `this`
      cancelToken: _cancelToken,
      timeout: const Duration(seconds: 20),
    );
  }

  @override
  void dispose() {
    _cancelToken.cancel('ReportScreen disposed');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Report>(
    future: _report,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Text('Could not build report: ${snapshot.error}'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final report = snapshot.data!;
      return Center(
        child: Text('${report.rows} rows, total ${report.total.toStringAsFixed(2)}'),
      );
    },
  );
}
```

The spinner keeps animating while the report is built, because the UI thread
is free.

### Web behavior

Isolates do not exist on the web. To keep one code base, the package falls
back to the main thread there:

| API | Native (Android, iOS, macOS, Windows, Linux, Dart VM) | Web |
| --- | --- | --- |
| `run`, `compute`, `computeParse` | new isolate | main thread, after the current event (like Flutter's `compute`) |
| `IsolateWorker` | long-lived isolate | handler runs on the main thread |
| `timeout`, `cancelToken`, `cancelAll` | kill the isolate | complete the future, but cannot interrupt the running function |
| `spawn`, `spawnParse` | new isolate | fail with `UnsupportedError` |

Check `IsolateService.isSupported` to adapt, for example to skip optional
heavy work on the web:

```dart
if (IsolateService.isSupported) {
  _preview = await IsolateService.instance.compute(renderPreview, document);
} else {
  _preview = null; // would block the UI on the web; render on demand instead
}
```

## What can be sent to an isolate?

Functions must be top-level or static functions, or closures that only capture
values that can be sent between isolates (see
[`SendPort.send`](https://api.dart.dev/stable/dart-isolate/SendPort/send.html)).
A closure that captures a `BuildContext`, a `ReceivePort`, a `Socket` or an
object holding one of those fails with an `ArgumentError`. Results and
messages follow the same rules.

In practice:

- **Can be sent**: `null`, `bool`, numbers, `String`, `List`, `Map`, `Set`,
  records, typed data such as `Uint8List`, `SendPort`, `Capability`, and
  instances of your own classes whose fields are sendable.
- **Cannot be sent**: `ReceivePort`, `RawReceivePort`, `Socket`,
  `RandomAccessFile`, `DynamicLibrary`, `Pointer`, `UserTag`, `Finalizer`, and
  Flutter objects such as `BuildContext`, `State`, controllers and anything
  holding them.

## API reference

Full documentation is on
[pub.dev](https://pub.dev/documentation/easy_isolate_service/latest/).

### `IsolateService`

| Member | Description |
| --- | --- |
| `IsolateService({int maxConcurrent = 5})` | Creates a service with its own queue and limit. |
| `static IsolateService instance` | Shared service used by most apps. |
| `static bool isSupported` | `true` where real isolates exist; `false` on the web. |
| `static const int defaultMaxConcurrent` | Default limit: `5`. |
| `Future<R> run<R>(FutureOr<R> Function() function, {timeout, cancelToken, debugName})` | Runs `function` in a new isolate and returns its result. |
| `Future<R> compute<Q, R>(FutureOr<R> Function(Q) callback, Q message, {timeout, cancelToken, debugName})` | Runs `callback(message)` in a new isolate. Typed equivalent of Flutter's `compute`. |
| `Future<T> computeParse<T>(FutureOr<T> Function(dynamic) call, dynamic response, {...})` | 1.x compatible, untyped `compute`. Prefer `compute`. |
| `Future<T> spawn<T>(FutureOr<Object?> Function(SendPort) function, {timeout, cancelToken, debugName})` | Completes with the first `T` sent through the port (or the return value). Not on the web. |
| `Future<T> spawnParse<T>(dynamic Function(SendPort) call, {...})` | 1.x compatible `spawn`. Prefer `spawn`. |
| `void cancelAll([String? reason])` | Cancels every running and queued task of this service. |
| `Future<bool> kill(Isolate isolate, {int priority})` | Kills an isolate you created yourself. Tasks of the service never need it. |
| `int maxConcurrent` (getter and setter) | Maximum simultaneous isolates (1 or more). Raising it starts queued tasks. |
| `int runningCount` | Tasks running now. |
| `int pendingCount` | Tasks waiting in the queue. |
| `bool isBusy` | Whether anything is running or queued. |
| `bool hasCapacity` | Whether a new task would start immediately. |
| `Future<bool> exit()` | **Deprecated.** Terminates the *calling* isolate. Will be removed in 3.0.0. |

Shared named parameters:

| Parameter | Type | Description |
| --- | --- | --- |
| `timeout` | `Duration?` | Kills the isolate and fails with `IsolateTimeoutException` when it elapses. Counted from the isolate start, not from queueing. Must not be negative. |
| `cancelToken` | `IsolateCancelToken?` | Cancelling it kills the isolate (or dequeues the task) and fails with `IsolateCancelledException`. |
| `debugName` | `String?` | Name of the isolate in DevTools and the debugger. |

### `IsolateWorker<Q, R>`

| Member | Description |
| --- | --- |
| `static Future<IsolateWorker<Q, R>> spawn<Q, R>(FutureOr<R> Function(Q) handler, {String? debugName})` | Starts a worker isolate that answers each request with `handler`. |
| `Future<R> execute(Q message, {Duration? timeout})` | Sends a request and returns its response. A timeout fails the request without interrupting the worker. |
| `Future<void> close({bool force = false})` | Graceful close (waits for pending requests) or forced close (kills now, pending requests fail). |
| `bool isClosed` | Whether the worker no longer accepts requests. |
| `int pendingCount` | Requests sent and not answered yet. |
| `Future<void> done` | Completes when the worker has shut down (closed or crashed). |
| `String? debugName` | The worker isolate's name. |

### `IsolateCancelToken`

| Member | Description |
| --- | --- |
| `IsolateCancelToken()` | Creates a token that is not cancelled yet. |
| `void cancel([String? reason])` | Cancels every task using the token. Later calls have no effect. |
| `bool isCancelled` | Whether `cancel` was called. |
| `String? reason` | The reason passed to `cancel`. |
| `Future<void> whenCancelled` | Completes when the token is cancelled. |
| `void Function() addListener(void Function() callback)` | Calls `callback` synchronously on cancel (immediately if already cancelled). Returns a function that removes the listener. |

### Exceptions

Errors thrown by **your** code are not wrapped: you get the original error
(or a `RemoteError`) with the isolate's stack trace. The package's own
failures implement `IsolateServiceException`, which exposes a `message`.

```text
Exception
└── IsolateServiceException (interface, `String get message`)
    ├── IsolateTimeoutException       also extends TimeoutException
    ├── IsolateCancelledException
    ├── IsolateExitedException
    ├── IsolateMessageTypeException
    └── IsolateWorkerClosedException
```

| Exception | Thrown when | Extra fields |
| --- | --- | --- |
| `IsolateTimeoutException` | the `timeout` elapsed | `duration` (from `TimeoutException`) |
| `IsolateCancelledException` | the task was cancelled with a token or `cancelAll` | `reason` |
| `IsolateExitedException` | the isolate ended without producing a result (killed elsewhere, `spawn` entry point sent nothing, result could not be sent back) | - |
| `IsolateMessageTypeException` | `spawn<T>` received a first message that is not a `T` | `expected`, `received` |
| `IsolateWorkerClosedException` | an `IsolateWorker` was closed or crashed before answering, or used after `close()` | - |

## When to use what

Dart and Flutter already ship one-shot helpers. They are good tools; this
package adds control on top. An honest comparison:

| | `Isolate.run` (Dart) | `compute` (Flutter) | `easy_isolate_service` |
| --- | --- | --- | --- |
| Extra dependency | none | none (Flutter only) | this package |
| Works without Flutter | yes | no | yes |
| Typed result | yes | yes | yes |
| Errors re-thrown with isolate stack trace | yes | yes | yes |
| Timeout that kills the isolate | no | no | yes |
| Cancellation | no | no | yes (token or `cancelAll`) |
| Concurrency limit and queue | no | no | yes |
| Long-lived worker | no (use `Isolate.spawn` + ports) | no | yes (`IsolateWorker`) |
| Web | not supported | runs on the main thread | runs on the main thread (`spawn` unsupported) |

Recommendations:

- **One occasional computation, no timeout or cancellation needed**:
  `Isolate.run` or Flutter's `compute` is enough, and adds no dependency.
- **Work tied to a screen or a user action** (cancel on dispose or on a new
  query), **work that could hang**, or **many tasks at once** that should not
  flood the device with isolates: use `IsolateService`.
- **The same kind of work repeated many times** (hashing many files, parsing
  every page of a paginated API): use `IsolateWorker`.
- **Streams of data in both directions** or custom protocols between
  isolates: use `Isolate.spawn` with your own `ReceivePort`/`SendPort`
  directly; this package focuses on request/response work.

## FAQ and troubleshooting

**`ArgumentError: Illegal argument in isolate message` (or "object is
unsendable").** The function, its message or its result contains something
that cannot cross isolates, usually through a closure. Closures capture the
variables they reference, and in an instance method that often means `this`
(your `State`, bloc or repository, with its controllers and streams). Fix it
by passing only data:

```dart
// Bad: the closure references `widget`, and through it the State.
IsolateService.instance.run(() => buildReport(widget.csv));

// Good: a top-level function plus the data it needs.
IsolateService.instance.compute(buildReport, widget.csv);

// Also good: copy into a local variable first.
final csv = widget.csv;
IsolateService.instance.run(() => buildReport(csv));
```

**Why top-level or static functions?** They have no hidden context, so they
can always be sent. Instance methods and closures carry their receiver or
captured variables with them. When in doubt, write a top-level function and
use `compute`.

**The UI still janks.** Make sure the expensive part runs inside the isolate.
`jsonDecode` before calling `compute`, or Dio decoding the response for you,
still blocks the UI thread; pass the raw string instead. Sending a very large
object to the isolate is copied, so for huge inputs prefer passing a file
path or bytes and loading inside the isolate.

**My task never starts.** All `maxConcurrent` slots are busy and the task is
queued. Check `runningCount` / `pendingCount`, raise `maxConcurrent`, use a
separate `IsolateService` for long tasks, or add a `timeout` to tasks that
could hang.

**Cancellation does not stop the work on the web.** Expected: on the web the
function runs on the main thread and cannot be interrupted. The future still
completes with `IsolateCancelledException` and the late result is discarded.

**`UnsupportedError` on the web.** `spawn` and `spawnParse` need a real
`SendPort`. Use `run` or `compute` instead, or check
`IsolateService.isSupported`.

**Can I use plugins (platform channels) inside the isolate?** Background
isolates need extra setup to call Flutter plugins
(`BackgroundIsolateBinaryMessenger.ensureInitialized` with a
`RootIsolateToken` passed in the message), and many plugins do not support
background isolates at all. Prefer doing plugin calls on the main isolate and
sending the data to the isolate.

**Do I need to dispose `IsolateService.instance`?** No. One-off tasks clean
up after themselves. Only `IsolateWorker`s must be closed.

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

## Contributing

Contributions are welcome.

1. Open an [issue](https://github.com/jhonathanqz/easy_isolate_service/issues)
   to report a bug or discuss a feature before larger changes.
2. Fork the repository and create a branch.
3. Make your change with tests, then run:

   ```bash
   dart pub get
   dart format .
   dart analyze
   dart test
   ```

4. Open a pull request describing the change.

If this package saves you time, you can support it:

<a href="https://buymeacoffee.com/jhonathanqr" target="_blank">
  <img src="https://www.buymeacoffee.com/assets/img/custom_images/orange_img.png" alt="Buy Me A Coffee" height="41" width="174">
</a>

## License

MIT. See [LICENSE](LICENSE).

Made by [Jhonathan Queiroz](https://github.com/jhonathanqz).
