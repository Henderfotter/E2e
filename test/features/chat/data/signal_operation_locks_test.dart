import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_operation_locks.dart';

void main() {
  group('SignalOperationLocks', () {
    late SignalOperationLocks locks;

    setUp(() {
      locks = SignalOperationLocks();
    });

    test('serializes operations for the same remote device', () async {
      const remoteName = 'alice';
      const deviceId = 1;
      final firstGate = Completer<void>();
      final events = <String>[];

      final first = locks.synchronized(
        remoteName: remoteName,
        deviceId: deviceId,
        operation: () async {
          events.add('first-start');
          await firstGate.future;
          events.add('first-end');
        },
      );
      final second = locks.synchronized(
        remoteName: remoteName,
        deviceId: deviceId,
        operation: () async {
          events.add('second-start');
        },
      );

      await Future<void>.delayed(Duration.zero);
      expect(events, ['first-start']);

      firstGate.complete();
      await Future.wait([first, second]);

      expect(events, ['first-start', 'first-end', 'second-start']);
    });

    test('serializes different remote devices on the shared database', () async {
      final gate = Completer<void>();
      var secondStarted = false;

      final first = locks.synchronized(
        remoteName: 'alice',
        deviceId: 1,
        operation: () async {
          await gate.future;
        },
      );
      final second = locks.synchronized(
        remoteName: 'alice',
        deviceId: 2,
        operation: () async {
          secondStarted = true;
        },
      );

      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isFalse);

      gate.complete();
      await Future.wait([first, second]);
    });

    test('still serializes distinct address keys that contain separators', () async {
      final gate = Completer<void>();
      var secondStarted = false;

      final first = locks.synchronized(
        remoteName: 'alice:1',
        deviceId: 2,
        operation: () async {
          await gate.future;
        },
      );
      final second = locks.synchronized(
        remoteName: 'alice',
        deviceId: 1,
        operation: () async {
          secondStarted = true;
        },
      );

      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isFalse);

      gate.complete();
      await Future.wait([first, second]);
    });

    test('releases the global operation lock when an operation throws', () async {
      await expectLater(
        locks.synchronized<void>(
          remoteName: 'alice',
          deviceId: 1,
          operation: () async {
            throw StateError('expected test failure');
          },
        ),
        throwsA(isA<StateError>()),
      );

      var secondOperationRan = false;
      await locks.synchronized<void>(
        remoteName: 'alice',
        deviceId: 1,
        operation: () async {
          secondOperationRan = true;
        },
      );

      expect(secondOperationRan, isTrue);
    });
  });
}
