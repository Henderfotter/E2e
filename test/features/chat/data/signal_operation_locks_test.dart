import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_operation_locks.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  group('SignalOperationLocks', () {
    late SignalOperationLocks locks;

    setUp(() {
      locks = SignalOperationLocks();
    });

    test('serializes operations for the same remote device', () async {
      final address = ProtocolAddress(name: 'alice', deviceId: 1);
      final firstGate = Completer<void>();
      final events = <String>[];

      final first = locks.synchronized(address, () async {
        events.add('first-start');
        await firstGate.future;
        events.add('first-end');
      });
      final second = locks.synchronized(address, () async {
        events.add('second-start');
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['first-start']);

      firstGate.complete();
      await Future.wait([first, second]);

      expect(events, ['first-start', 'first-end', 'second-start']);
    });

    test('allows different remote devices to proceed concurrently', () async {
      final firstAddress = ProtocolAddress(name: 'alice', deviceId: 1);
      final secondAddress = ProtocolAddress(name: 'alice', deviceId: 2);
      final gate = Completer<void>();
      var secondStarted = false;

      final first = locks.synchronized(firstAddress, () async {
        await gate.future;
      });
      final second = locks.synchronized(secondAddress, () async {
        secondStarted = true;
      });

      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isTrue);

      gate.complete();
      await Future.wait([first, second]);
    });

    test('does not collide when names contain separators', () async {
      final firstAddress = ProtocolAddress(name: 'alice:1', deviceId: 2);
      final secondAddress = ProtocolAddress(name: 'alice', deviceId: 1);
      final gate = Completer<void>();
      var secondStarted = false;

      final first = locks.synchronized(firstAddress, () async {
        await gate.future;
      });
      final second = locks.synchronized(secondAddress, () async {
        secondStarted = true;
      });

      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isTrue);

      gate.complete();
      await Future.wait([first, second]);
    });
  });
}
