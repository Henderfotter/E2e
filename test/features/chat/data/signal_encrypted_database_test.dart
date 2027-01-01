import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_encrypted_database.dart';
import 'package:gost/features/chat/data/signal_storage_keys.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  setUpAll(() async {
    await LibSignal.init();
  });

  group('SignalEncryptedDatabase', () {
    late SignalStorageKeys keys;

    setUp(() {
      final random = Random(23);
      keys = SignalStorageKeys(
        databaseKey: List<int>.generate(32, (_) => random.nextInt(256)),
        recordSealingKey:
            List<int>.generate(32, (_) => random.nextInt(256)),
      );
    });

    test('requires SQLCipher and round-trips sealed records', () async {
      final database = SignalEncryptedDatabase.openInMemory(keys: keys);
      addTearDown(database.close);

      final secret = <int>[0, 1, 2, 3, 250, 251, 252, 253];
      await database.putRecord(
        store: 'sessions',
        key: 'alice:1',
        value: secret,
      );

      expect(
        await database.getRecord(store: 'sessions', key: 'alice:1'),
        orderedEquals(secret),
      );
      expect(
        await database.getRecord(store: 'sessions', key: 'alice:2'),
        isNull,
      );
      expect(await database.listRecordKeys(store: 'sessions'), ['alice:1']);
    });

    test('binds ciphertext to its store and record key', () async {
      final database = SignalEncryptedDatabase.openInMemory(keys: keys);
      addTearDown(database.close);

      await database.putRecord(
        store: 'identities',
        key: 'bob:1',
        value: [10, 20, 30],
      );

      expect(
        await database.getRecord(store: 'sessions', key: 'bob:1'),
        isNull,
      );
      expect(
        await database.getRecord(store: 'identities', key: 'bob:2'),
        isNull,
      );
    });

    test('rolls back all writes when a transaction fails', () async {
      final database = SignalEncryptedDatabase.openInMemory(keys: keys);
      addTearDown(database.close);

      await expectLater(
        database.runInTransaction(() async {
          await database.putRecord(
            store: 'sessions',
            key: 'carol:1',
            value: [1, 2, 3],
          );
          throw StateError('injected operation failure');
        }),
        throwsStateError,
      );

      expect(
        await database.getRecord(store: 'sessions', key: 'carol:1'),
        isNull,
      );
    });

    test('commits writes made by callbacks in the active connection transaction',
        () async {
      final database = SignalEncryptedDatabase.openInMemory(keys: keys);
      addTearDown(database.close);

      await database.runInTransaction(() async {
        await database.putRecord(
          store: 'sessions',
          key: 'dave:1',
          value: [4, 5, 6],
        );
        await database.putMetadata('registration', [7, 8]);
      });

      expect(
        await database.getRecord(store: 'sessions', key: 'dave:1'),
        [4, 5, 6],
      );
      expect(await database.getMetadata('registration'), [7, 8]);
    });

    test('records each Kyber agreement once', () async {
      final database = SignalEncryptedDatabase.openInMemory(keys: keys);
      addTearDown(database.close);

      final first = await database.recordKyberAgreement(
        kyberPreKeyId: 7,
        signedPreKeyId: 8,
        baseKey: [1, 2, 3],
      );
      final duplicate = await database.recordKyberAgreement(
        kyberPreKeyId: 7,
        signedPreKeyId: 8,
        baseKey: [1, 2, 3],
      );
      final distinct = await database.recordKyberAgreement(
        kyberPreKeyId: 7,
        signedPreKeyId: 8,
        baseKey: [1, 2, 4],
      );

      expect(first, isTrue);
      expect(duplicate, isFalse);
      expect(distinct, isTrue);
    });

    test('database and WAL files do not contain a plaintext fixture',
        () async {
      final directory = await Directory.systemTemp.createTemp('gost-sealed-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/signal.db';
      final database = SignalEncryptedDatabase.open(path: path, keys: keys);
      addTearDown(database.close);
      const plaintext = 'GOST_KNOWN_PLAINTEXT_FIXTURE_8f71b2';
      await database.putRecord(
        store: 'sessions',
        key: 'fixture:1',
        value: utf8.encode(plaintext),
      );

      final contents = StringBuffer();
      await for (final entity in directory.list(recursive: true)) {
        if (entity is File) {
          contents.write(latin1.decode(await entity.readAsBytes()));
        }
      }
      expect(contents.toString(), isNot(contains(plaintext)));
    });

    test('persists sealed records across a database restart', () async {
      final directory = await Directory.systemTemp.createTemp('gost-restart-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/signal.db';
      final first = SignalEncryptedDatabase.open(path: path, keys: keys);
      await first.putRecord(
        store: 'sessions',
        key: 'restart:1',
        value: [11, 22, 33, 44],
      );
      await first.putMetadata('registration', [0, 0, 0, 42]);
      await first.close();

      final reopened = SignalEncryptedDatabase.open(path: path, keys: keys);
      addTearDown(reopened.close);
      expect(
        await reopened.getRecord(store: 'sessions', key: 'restart:1'),
        [11, 22, 33, 44],
      );
      expect(await reopened.getMetadata('registration'), [0, 0, 0, 42]);
    });

    test('a wrong database key cannot reopen an existing database', () async {
      final directory = await Directory.systemTemp.createTemp('gost-signal-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/signal.db';

      final database = SignalEncryptedDatabase.open(path: path, keys: keys);
      await database.putRecord(
        store: 'sessions',
        key: 'erin:1',
        value: [99, 98, 97],
      );
      await database.close();

      final wrongKeys = SignalStorageKeys(
        databaseKey: List<int>.filled(32, 0xA5),
        recordSealingKey: keys.recordSealingKey,
      );
      expect(
        () => SignalEncryptedDatabase.open(path: path, keys: wrongKeys),
        throwsA(anything),
      );
    });
  });
}
