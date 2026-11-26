import 'dart:async';

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:test/test.dart';

void main() {
  group('IsolateCancelToken', () {
    test('starts not cancelled', () {
      final token = IsolateCancelToken();
      expect(token.isCancelled, isFalse);
      expect(token.reason, isNull);
    });

    test('cancel notifies listeners once and stores the reason', () async {
      final token = IsolateCancelToken();
      var calls = 0;
      token.addListener(() => calls++);
      token.cancel('done');
      token.cancel('again');
      expect(calls, 1);
      expect(token.isCancelled, isTrue);
      expect(token.reason, 'done');
      await token.whenCancelled;
    });

    test('removed listeners are not called', () {
      final token = IsolateCancelToken();
      var calls = 0;
      final remove = token.addListener(() => calls++);
      remove();
      token.cancel();
      expect(calls, 0);
    });

    test('listeners added after cancel run immediately', () {
      final token = IsolateCancelToken()..cancel();
      var calls = 0;
      token.addListener(() => calls++);
      expect(calls, 1);
    });
  });

  group('exceptions', () {
    test('share a common base type and readable messages', () {
      final List<IsolateServiceException> all = [
        IsolateTimeoutException(const Duration(seconds: 1)),
        const IsolateCancelledException('why'),
        const IsolateExitedException('gone'),
        const IsolateMessageTypeException(expected: String, received: 1),
        const IsolateWorkerClosedException(),
      ];
      for (final exception in all) {
        expect(exception.message, isNotEmpty);
        expect(exception.toString(), contains(exception.message));
      }
      expect(all.first, isA<TimeoutException>());
      expect(
        const IsolateCancelledException('why').message,
        'Isolate task was cancelled: why',
      );
    });
  });
}
