// Browser only: CI runs it with flutter test --platform chrome <this file>.
@TestOn('browser')
library;

import 'dart:async';

import 'package:deadbug/sessions/storage_lock_web.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a switch waits for writes going, and writes wait for a switch',
    () async {
      final order = <String>[];
      final writeGoing = Completer<void>();
      final write = withStorageLock(exclusive: false, () async {
        order.add('write starts');
        await writeGoing.future;
        order.add('write ends');
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final switching = withStorageLock(exclusive: true, () async {
        order.add('switch');
      });
      final later = withStorageLock(exclusive: false, () async {
        order.add('later write');
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(order, ['write starts']);
      writeGoing.complete();
      await Future.wait([write, switching, later]);
      expect(order, ['write starts', 'write ends', 'switch', 'later write']);
    },
  );

  test("a failure inside the lock reaches the caller", () async {
    await expectLater(
      withStorageLock(exclusive: true, () async => throw StateError('disk')),
      throwsStateError,
    );
  });
}
