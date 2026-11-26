@TestOn('vm')
library;

import 'dart:async';
import 'dart:isolate';

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:test/test.dart';

// --- Functions executed inside isolates (top-level, so always sendable). ---

int sumUpTo(int n) {
  var total = 0;
  for (var i = 1; i <= n; i++) {
    total += i;
  }
  return total;
}

Future<String> delayedEcho(String value) async {
  await Future<void>.delayed(const Duration(milliseconds: 10));
  return value;
}

Never throwsState() => throw StateError('boom inside isolate');

Never spinForever() {
  while (true) {}
}

Future<int> sleepThenReturn(int ms) async {
  await Future<void>.delayed(Duration(milliseconds: ms));
  return ms;
}

class Unsendable {
  Unsendable() : port = ReceivePort();
  final ReceivePort port;
  @override
  String toString() => 'Unsendable';
}

Never throwsUnsendable() => throw Unsendable();

Unsendable returnsUnsendable() => Unsendable();

int killsItself() {
  Isolate.current.kill(priority: Isolate.immediate);
  return 1;
}

Future<int> uncaughtAsyncError() async {
  unawaited(Future<void>(() => throw StateError('uncaught')));
  await Future<void>.delayed(const Duration(seconds: 5));
  return 1;
}

void sendsGreeting(SendPort port) => port.send('hello');

String returnsWithoutSending(SendPort port) => 'returned';

void sendsNothing(SendPort port) {}

void sendsInt(SendPort port) => port.send(42);

void spawnThrows(SendPort port) => throw ArgumentError('bad spawn');

void spawnSpins(SendPort port) {
  while (true) {}
}

void sendsMap(SendPort port) => port.send(<String, int>{'a': 1});

/// Sends a result, then keeps sending heartbeats to [heartbeat] forever.
/// Used to check that the isolate is killed after the result arrives.
void Function(SendPort) resultThenHeartbeats(SendPort heartbeat) => (
  SendPort port,
) async {
  port.send('result');
  while (true) {
    heartbeat.send(1);
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
};

int doubleIt(int value) => value * 2;

dynamic decodeUpper(dynamic value) => (value as String).toUpperCase();

void main() {
  group('IsolateService.instance', () {
    test('is a singleton', () {
      expect(IsolateService.instance, same(IsolateService.instance));
      expect(IsolateService.isSupported, isTrue);
      expect(
        IsolateService.instance.maxConcurrent,
        IsolateService.defaultMaxConcurrent,
      );
    });
  });

  group('run', () {
    late IsolateService service;
    setUp(() => service = IsolateService());

    test('returns a typed result of a sync function', () async {
      final result = await service.run(() => sumUpTo(100));
      expect(result, 5050);
    });

    test('returns the result of an async function', () async {
      final result = await service.run(() => delayedEcho('hi'));
      expect(result, 'hi');
    });

    test(
      'propagates the original error with the isolate stack trace',
      () async {
        Object? error;
        StackTrace? stackTrace;
        try {
          await service.run(throwsState);
        } catch (e, s) {
          error = e;
          stackTrace = s;
        }
        expect(error, isA<StateError>());
        expect((error as StateError).message, 'boom inside isolate');
        expect(stackTrace.toString(), contains('throwsState'));
        expect(service.runningCount, 0);
      },
    );

    test('wraps unsendable errors in a RemoteError', () async {
      await expectLater(
        service.run(throwsUnsendable),
        throwsA(
          isA<RemoteError>().having((e) => e.toString(), 'text', 'Unsendable'),
        ),
      );
    });

    test('fails when the result cannot be sent back', () async {
      // The ArgumentError references the unsendable value itself, so it
      // reaches the caller as a RemoteError with the original message.
      await expectLater(
        service.run(returnsUnsendable),
        throwsA(
          isA<RemoteError>().having(
            (e) => e.toString(),
            'text',
            contains('unsendable'),
          ),
        ),
      );
    });

    test('fails when the closure cannot be sent to the isolate', () async {
      final port = ReceivePort();
      addTearDown(port.close);
      await expectLater(
        service.run(() => port.hashCode),
        throwsA(isA<ArgumentError>()),
      );
      expect(service.runningCount, 0);
    });

    test('fails with IsolateExitedException when the isolate dies', () async {
      await expectLater(
        service.run(killsItself),
        throwsA(isA<IsolateExitedException>()),
      );
    });

    test('reports uncaught async errors as RemoteError', () async {
      await expectLater(
        service.run(uncaughtAsyncError),
        throwsA(
          isA<RemoteError>().having(
            (e) => e.toString(),
            'text',
            contains('uncaught'),
          ),
        ),
      );
    });

    test('times out and kills a runaway isolate', () async {
      final stopwatch = Stopwatch()..start();
      await expectLater(
        service.run(spinForever, timeout: const Duration(milliseconds: 200)),
        throwsA(
          isA<IsolateTimeoutException>()
              .having(
                (e) => e.duration,
                'duration',
                const Duration(milliseconds: 200),
              )
              .having(
                (e) => e,
                'is a TimeoutException',
                isA<TimeoutException>(),
              ),
        ),
      );
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(service.runningCount, 0);
    });

    test('does not time out when the task finishes in time', () async {
      final result = await service.run(
        () => sumUpTo(10),
        timeout: const Duration(seconds: 10),
      );
      expect(result, 55);
    });

    test('rejects negative timeouts', () {
      expect(
        () => service.run(() => 1, timeout: const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });

    test('can be cancelled while running', () async {
      final token = IsolateCancelToken();
      final future = service.run(spinForever, cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.runningCount, 1);
      token.cancel('stop');
      await expectLater(
        future,
        throwsA(
          isA<IsolateCancelledException>().having(
            (e) => e.reason,
            'reason',
            'stop',
          ),
        ),
      );
      expect(service.runningCount, 0);
    });

    test('fails immediately with an already cancelled token', () async {
      final token = IsolateCancelToken()..cancel();
      await expectLater(
        service.run(() => 1, cancelToken: token),
        throwsA(isA<IsolateCancelledException>()),
      );
      expect(service.isBusy, isFalse);
    });

    test('one token cancels several tasks', () async {
      final token = IsolateCancelToken();
      final futures = [
        for (var i = 0; i < 3; i++)
          service.run(spinForever, cancelToken: token),
      ];
      token.cancel();
      await Future.wait([
        for (final future in futures)
          expectLater(future, throwsA(isA<IsolateCancelledException>())),
      ]);
      expect(service.isBusy, isFalse);
    });
  });

  group('concurrency limit', () {
    test(
      'queues tasks beyond maxConcurrent instead of dropping them',
      () async {
        final service = IsolateService(maxConcurrent: 2);
        final futures = [
          for (var i = 0; i < 5; i++) service.run(() => sleepThenReturn(100)),
        ];
        expect(service.runningCount, 2);
        expect(service.pendingCount, 3);
        expect(service.isBusy, isTrue);
        expect(service.hasCapacity, isFalse);

        var maxSeen = 0;
        final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
          if (service.runningCount > maxSeen) maxSeen = service.runningCount;
        });
        final results = await Future.wait(futures);
        timer.cancel();

        expect(results, everyElement(100));
        expect(maxSeen, lessThanOrEqualTo(2));
        expect(service.runningCount, 0);
        expect(service.pendingCount, 0);
        expect(service.isBusy, isFalse);
        expect(service.hasCapacity, isTrue);
      },
    );

    test('frees the slot when a task fails', () async {
      final service = IsolateService(maxConcurrent: 1);
      final failing = service.run(throwsState);
      final next = service.run(() => sumUpTo(3));
      await expectLater(failing, throwsStateError);
      expect(await next, 6);
    });

    test('cancelling a queued task removes it from the queue', () async {
      final service = IsolateService(maxConcurrent: 1);
      final token = IsolateCancelToken();
      final first = service.run(() => sleepThenReturn(100));
      final queued = service.run(() => sumUpTo(3), cancelToken: token);
      expect(service.pendingCount, 1);
      token.cancel();
      expect(service.pendingCount, 0);
      await expectLater(queued, throwsA(isA<IsolateCancelledException>()));
      expect(await first, 100);
    });

    test('raising maxConcurrent starts queued tasks', () async {
      final service = IsolateService(maxConcurrent: 1);
      final futures = [
        for (var i = 0; i < 3; i++) service.run(() => sleepThenReturn(100)),
      ];
      expect(service.runningCount, 1);
      service.maxConcurrent = 3;
      expect(service.runningCount, 3);
      expect(service.pendingCount, 0);
      await Future.wait(futures);
    });

    test('rejects invalid limits', () {
      expect(() => IsolateService(maxConcurrent: 0), throwsRangeError);
      expect(() => IsolateService().maxConcurrent = -1, throwsRangeError);
    });

    test('cancelAll cancels running and queued tasks', () async {
      final service = IsolateService(maxConcurrent: 1);
      final running = service.run(spinForever);
      final queued = service.run(() => sumUpTo(3));
      service.cancelAll('shutdown');
      final runningExpectation = expectLater(
        running,
        throwsA(isA<IsolateCancelledException>()),
      );
      await expectLater(
        queued,
        throwsA(
          isA<IsolateCancelledException>().having(
            (e) => e.reason,
            'reason',
            'shutdown',
          ),
        ),
      );
      await runningExpectation;
      expect(service.isBusy, isFalse);
    });
  });

  group('compute / computeParse', () {
    test('compute passes the message to the callback', () async {
      expect(await IsolateService().compute(doubleIt, 21), 42);
    });

    test('computeParse keeps working', () async {
      final result = await IsolateService().computeParse<String>(
        (value) => decodeUpper(value) as String,
        'abc',
      );
      expect(result, 'ABC');
    });

    test('compute propagates errors', () async {
      await expectLater(
        IsolateService().compute<String, int>(int.parse, 'not a number'),
        throwsFormatException,
      );
    });
  });

  group('spawn', () {
    late IsolateService service;
    setUp(() => service = IsolateService());

    test('completes with the first message sent', () async {
      expect(await service.spawn<String>(sendsGreeting), 'hello');
    });

    test('accepts closures', () async {
      final result = await service.spawn<String>(
        (port) => port.send('from closure'),
      );
      expect(result, 'from closure');
    });

    test('uses the return value when nothing was sent', () async {
      expect(await service.spawn<String>(returnsWithoutSending), 'returned');
    });

    test(
      'completes with null for nullable types when nothing is sent',
      () async {
        expect(await service.spawn<String?>(sendsNothing), isNull);
      },
    );

    test('fails when nothing is sent for a non-nullable type', () async {
      await expectLater(
        service.spawn<String>(sendsNothing),
        throwsA(isA<IsolateExitedException>()),
      );
    });

    test('fails when the message has the wrong type', () async {
      await expectLater(
        service.spawn<String>(sendsInt),
        throwsA(
          isA<IsolateMessageTypeException>()
              .having((e) => e.expected, 'expected', String)
              .having((e) => e.received, 'received', 42),
        ),
      );
    });

    test('propagates errors thrown by the entry point', () async {
      Object? error;
      StackTrace? stackTrace;
      try {
        await service.spawn<String>(spawnThrows);
      } catch (e, s) {
        error = e;
        stackTrace = s;
      }
      expect(error, isA<ArgumentError>());
      expect(stackTrace.toString(), contains('spawnThrows'));
      expect(service.runningCount, 0);
    });

    test('times out and kills the isolate', () async {
      await expectLater(
        service.spawn<String>(
          spawnSpins,
          timeout: const Duration(milliseconds: 200),
        ),
        throwsA(isA<IsolateTimeoutException>()),
      );
      expect(service.runningCount, 0);
    });

    test('can be cancelled', () async {
      final token = IsolateCancelToken();
      final future = service.spawn<String>(spawnSpins, cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      token.cancel();
      await expectLater(future, throwsA(isA<IsolateCancelledException>()));
    });

    test('kills the isolate after the result arrives', () async {
      final heartbeats = ReceivePort();
      addTearDown(heartbeats.close);
      var beats = 0;
      heartbeats.listen((_) => beats++);

      final result = await service.spawn<String>(
        resultThenHeartbeats(heartbeats.sendPort),
      );
      expect(result, 'result');
      // Let in-flight heartbeats arrive, then make sure no new ones do.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final afterKill = beats;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(beats, afterKill);
      expect(service.runningCount, 0);
    });

    test('counts towards the concurrency limit while running', () async {
      final limited = IsolateService(maxConcurrent: 1);
      final first = limited.spawn<String>(sendsGreeting);
      final second = limited.spawn<String>(sendsGreeting);
      expect(limited.runningCount, 1);
      expect(limited.pendingCount, 1);
      expect(await Future.wait([first, second]), ['hello', 'hello']);
      expect(limited.isBusy, isFalse);
    });
  });

  group('spawnParse', () {
    test('returns the first message', () async {
      final result = await IsolateService().spawnParse<Map<String, int>>(
        sendsMap,
      );
      expect(result, {'a': 1});
    });

    test('propagates errors instead of hanging', () async {
      await expectLater(
        IsolateService().spawnParse<String>(spawnThrows),
        throwsArgumentError,
      );
    });
  });

  group('kill', () {
    test('kills an isolate created elsewhere', () async {
      final exit = ReceivePort();
      final isolate = await Isolate.spawn(
        spawnSpins,
        exit.sendPort,
        onExit: exit.sendPort,
      );
      expect(
        await IsolateService.instance.kill(
          isolate,
          priority: Isolate.immediate,
        ),
        isTrue,
      );
      await exit.first.timeout(const Duration(seconds: 5));
    });
  });
}
