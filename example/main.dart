// Run with: dart run example/main.dart
//
// In a Flutter app the API is exactly the same: call these methods from your
// widgets, blocs or repositories to keep heavy work off the UI thread.
import 'dart:convert';
import 'dart:isolate';

import 'package:easy_isolate_service/easy_isolate_service.dart';

/// Top-level functions can always be sent to another isolate.
int fibonacci(int n) => n < 2 ? n : fibonacci(n - 1) + fibonacci(n - 2);

List<String> parseNames(String json) => [
  for (final user in jsonDecode(json) as List<dynamic>)
    (user as Map<String, dynamic>)['name'] as String,
];

void sendGreeting(SendPort port) => port.send('Hello from another isolate');

Never spinForever() {
  while (true) {}
}

Future<void> main() async {
  final service = IsolateService.instance;

  // 1. run: execute a closure in a new isolate and get a typed result.
  final fib = await service.run(() => fibonacci(30));
  print('fibonacci(30) = $fib');

  // 2. compute: pass a message to a function, like Flutter's `compute`.
  const body = '[{"name": "Ada"}, {"name": "Linus"}]';
  final names = await service.compute(parseNames, body);
  print('names = $names');

  // 3. spawn: the isolate reports its result through a SendPort.
  final greeting = await service.spawn<String>(sendGreeting);
  print(greeting);

  // 4. Errors are re-thrown with the stack trace from the isolate.
  try {
    await service.compute(int.parse, 'not a number');
  } on FormatException catch (error) {
    print('caught: ${error.message}');
  }

  // 5. Timeouts and cancellation kill the isolate.
  try {
    await service.run(spinForever, timeout: const Duration(milliseconds: 300));
  } on IsolateTimeoutException catch (error) {
    print('timed out: ${error.message}');
  }

  final token = IsolateCancelToken();
  final cancelled = service.run(spinForever, cancelToken: token);
  token.cancel('no longer needed');
  try {
    await cancelled;
  } on IsolateCancelledException catch (error) {
    print('cancelled: ${error.reason}');
  }

  // 6. A long-lived worker answers many requests with the same isolate.
  final worker = await IsolateWorker.spawn<int, int>(fibonacci);
  final results = await Future.wait([
    for (var n = 20; n < 25; n++) worker.execute(n),
  ]);
  print('worker results = $results');
  await worker.close();
}
