import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_storage_keys.dart';

void main() {
  group('SignalStorageKeyProvider', () {
    test('provisions two independent 32-byte keys', () async {
      final vault = _MemoryKeyVault();
      final provider = SignalStorageKeyProvider(vault, random: Random(7));

      final keys = await provider.loadOrCreate();

      expect(keys.databaseKey, hasLength(32));
      expect(keys.recordSealingKey, hasLength(32));
      expect(keys.databaseKey, isNot(equals(keys.recordSealingKey)));
      expect(vault.values, hasLength(2));
    });

    test('loads the same keys on subsequent launches', () async {
      final vault = _MemoryKeyVault();
      final first = await SignalStorageKeyProvider(
        vault,
        random: Random(11),
      ).loadOrCreate();

      final second = await SignalStorageKeyProvider(
        vault,
        random: Random(99),
      ).loadOrCreate();

      expect(second.databaseKey, first.databaseKey);
      expect(second.recordSealingKey, first.recordSealingKey);
    });

    test('refuses to create new keys when an existing database has lost both keys',
        () async {
      final vault = _MemoryKeyVault();
      final provider = SignalStorageKeyProvider(vault);

      await expectLater(
        provider.loadOrCreate(databaseExists: true),
        throwsA(isA<SignalStorageKeyException>()),
      );
      expect(vault.values, isEmpty);
    });

    test('detects partial or complete platform key material', () async {
      final vault = _MemoryKeyVault();
      final provider = SignalStorageKeyProvider(vault);
      expect(await provider.hasAnyKeyMaterial(), isFalse);

      vault.values['signal.record-sealing-key.v1'] =
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      expect(await provider.hasAnyKeyMaterial(), isTrue);
    });

    test('fails closed when only one key exists', () async {
      final vault = _MemoryKeyVault()
        ..values['signal.database-key.v1'] = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

      await expectLater(
        SignalStorageKeyProvider(vault).loadOrCreate(),
        throwsA(isA<SignalStorageKeyException>()),
      );
    });

    test('fails closed for malformed key material', () async {
      final vault = _MemoryKeyVault()
        ..values['signal.database-key.v1'] = 'not-a-key'
        ..values['signal.record-sealing-key.v1'] =
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

      await expectLater(
        SignalStorageKeyProvider(vault).loadOrCreate(),
        throwsA(isA<SignalStorageKeyException>()),
      );
    });

    test('does not silently replace keys if provisioning is interrupted',
        () async {
      final vault = _FailSecondWriteVault();

      await expectLater(
        SignalStorageKeyProvider(vault).loadOrCreate(),
        throwsStateError,
      );

      await expectLater(
        SignalStorageKeyProvider(vault).loadOrCreate(),
        throwsA(isA<SignalStorageKeyException>()),
      );
    });
  });
}

class _MemoryKeyVault implements SignalKeyVault {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class _FailSecondWriteVault extends _MemoryKeyVault {
  int _writes = 0;

  @override
  Future<void> write(String key, String value) async {
    _writes++;
    if (_writes == 2) throw StateError('simulated secure-storage failure');
    await super.write(key, value);
  }
}
