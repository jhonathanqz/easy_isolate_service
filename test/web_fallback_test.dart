// Runs only on JavaScript / Wasm platforms, e.g. `dart test -p node` or
// `dart test -p chrome`.
@TestOn('!vm')
library;

import 'package:easy_isolate_service/easy_isolate_service.dart';
import 'package:test/test.dart';

int doubleIt(int value) => value * 2;

void main() {
  test('isolates are reported as unsupported', () {
    expect(IsolateService.isSupported, isFalse);
  });

  test('run and compute execute on the main thread', () async {
    final service = IsolateService();
    expect(await service.run(() => 21 * 2), 42);
    expect(await service.compute(doubleIt, 4), 8);
    await expectLater(
      service.run<int>(() => throw StateError('web error')),
      throwsStateError,
    );
  });

  test('timeouts complete the future', () async {
    await expectLater(
      IsolateService().run(
        () => Future<int>.delayed(const Duration(seconds: 2), () => 1),
        timeout: const Duration(milliseconds: 50),
      ),
      throwsA(isA<IsolateTimeoutException>()),
    );
  });

  test('spawn is unsupported', () async {
    await expectLater(
      IsolateService().spawn<String>((port) => port.send('x')),
      throwsUnsupportedError,
    );
  });

  test('workers run their handler inline', () async {
    final worker = await IsolateWorker.spawn<int, int>(doubleIt);
    expect(await worker.execute(5), 10);
    await worker.close();
    expect(worker.isClosed, isTrue);
  });
}
