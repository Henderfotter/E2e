import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_rollback_guard.dart';

void main() {
  group('SignalRollbackGuard', () {
    test('creates and verifies a device-local marker on a new install',
        () async {
      final store = _MemoryMarkerStore();
      final guard = SignalRollbackGuard(store, random: Random(4));

      await guard.verifyOrCreate(databaseExists: false);

      expect(store.value, isNotNull);
      expect(store.value, hasLength(43));
      await guard.verifyOrCreate(databaseExists: true);
    });

    test('refuses to open an existing database if marker is missing',
        () async {
      final guard = SignalRollbackGuard(_MemoryMarkerStore());

      await expectLater(
        guard.verifyOrCreate(databaseExists: true),
        throwsA(isA<SignalRollbackException>()),
      );
    });

    test('refuses a malformed marker', () async {
      final guard = SignalRollbackGuard(_MemoryMarkerStore()..value = 'bad');

      await expectLater(
        guard.verifyOrCreate(databaseExists: true),
        throwsA(isA<SignalRollbackException>()),
      );
    });

    test('refuses a missing database when a marker remains', () async {
      final guard = SignalRollbackGuard(
        _MemoryMarkerStore()..value = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await expectLater(
        guard.verifyOrCreate(databaseExists: false),
        throwsA(isA<SignalRollbackException>()),
      );
    });

    test('verifies marker write by reading it back', () async {
      final store = _ReadbackFailureMarkerStore();
      final guard = SignalRollbackGuard(store, random: Random(9));

      await expectLater(
        guard.verifyOrCreate(databaseExists: false),
        throwsA(isA<SignalRollbackException>()),
      );
    });
  });
}

class _MemoryMarkerStore implements SignalRollbackMarkerStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

class _ReadbackFailureMarkerStore extends _MemoryMarkerStore {
  @override
  Future<String?> read() async => null;
}
