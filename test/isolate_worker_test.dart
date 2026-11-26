@TestOn('vm')
library;

import 'dart:async';
import 'dart:isolate';

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:test/test.dart';

int square(int value) => value * value;

Future<int> slowSquare(int value) async {
  await Future<void>.delayed(Duration(milliseconds: value));
  return value * value;
}

int failOnNegative(int value) {
  if (value < 0) throw ArgumentError.value(value, 'value', 'negative');
  return value;
}

int crashOnZero(int value) {
  if (value == 0) Isolate.current.kill(priority: Isolate.immediate);
  return value;
}

Object returnsPort(int value) => ReceivePort();

void main() {
  group('IsolateWorker', () {
    test('answers many requests with the same isolate', () async {
      final worker = await IsolateWorker.spawn<int, int>(
        square,
        debugName: 'squares',
      );
      addTearDown(() => worker.close(force: true));

      expect(worker.debugName, 'squares');
      final results = await Future.wait([
        for (var i = 0; i < 20; i++) worker.execute(i),
      ]);
      expect(results, [for (var i = 0; i < 20; i++) i * i]);
      expect(worker.pendingCount, 0);
    });

    test('propagates errors per request and keeps working', () async {
      final worker = await IsolateWorker.spawn<int, int>(failOnNegative);
      addTearDown(() => worker.close(force: true));

      Object? error;
      StackTrace? stackTrace;
      try {
        await worker.execute(-1);
      } catch (e, s) {
        error = e;
        stackTrace = s;
      }
      expect(error, isA<ArgumentError>());
      expect(stackTrace.toString(), contains('failOnNegative'));
      expect(await worker.execute(3), 3);
      expect(worker.isClosed, isFalse);
    });

    test('times out a single request without killing the worker', () async {
      final worker = await IsolateWorker.spawn<int, int>(slowSquare);
      addTearDown(() => worker.close(force: true));

      await expectLater(
        worker.execute(500, timeout: const Duration(milliseconds: 50)),
        throwsA(isA<IsolateTimeoutException>()),
      );
      expect(await worker.execute(2), 4);
    });

    test('graceful close waits for pending requests', () async {
      final worker = await IsolateWorker.spawn<int, int>(slowSquare);
      final pending = worker.execute(50);
      final closing = worker.close();
      expect(worker.isClosed, isTrue);
      await expectLater(
        worker.execute(1),
        throwsA(isA<IsolateWorkerClosedException>()),
      );
      expect(await pending, 2500);
      await closing;
      await worker.done;
      expect(identical(worker.close(), closing), isTrue);
    });

    test('forced close fails pending requests', () async {
      final worker = await IsolateWorker.spawn<int, int>(slowSquare);
      final pending = expectLater(
        worker.execute(1000),
        throwsA(isA<IsolateWorkerClosedException>()),
      );
      await worker.close(force: true);
      await pending;
    });

    test('fails pending requests and closes when the isolate dies', () async {
      final worker = await IsolateWorker.spawn<int, int>(crashOnZero);
      await expectLater(
        worker.execute(0),
        throwsA(isA<IsolateExitedException>()),
      );
      await worker.done.timeout(const Duration(seconds: 5));
      expect(worker.isClosed, isTrue);
      await expectLater(
        worker.execute(1),
        throwsA(isA<IsolateWorkerClosedException>()),
      );
    });

    test('rejects messages that cannot be sent', () async {
      final worker = await IsolateWorker.spawn<Object, Object>(
        (message) => message,
      );
      addTearDown(() => worker.close(force: true));
      final port = ReceivePort();
      addTearDown(port.close);
      await expectLater(worker.execute(port), throwsArgumentError);
      expect(worker.pendingCount, 0);
      expect(await worker.execute('still works'), 'still works');
    });

    test('reports results that cannot be sent back', () async {
      final worker = await IsolateWorker.spawn<int, Object>(returnsPort);
      addTearDown(() => worker.close(force: true));
      await expectLater(worker.execute(1), throwsArgumentError);
    });

    test('spawn fails when the handler cannot be sent', () async {
      final port = ReceivePort();
      addTearDown(port.close);
      await expectLater(
        IsolateWorker.spawn<int, int>((value) => value + port.hashCode),
        throwsArgumentError,
      );
    });
  });
}
