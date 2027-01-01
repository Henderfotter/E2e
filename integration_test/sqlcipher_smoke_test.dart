import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:gost/security/gost_key_value_store.dart';
import 'package:gost/security/sqlcipher_profile_storage.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SQLCipher encrypts pages, commits atomically and rejects wrong keys', (_) async {
    final directory = await getDatabasesPath();
    final path = '$directory/gost_sqlcipher_integration_smoke.db';
    final file = File(path);
    if (await file.exists()) await file.delete();
    final password = base64UrlEncode(List<int>.generate(32, (i) => i + 1));
    const secret = 'gost-sqlcipher-plaintext-must-not-appear-on-disk';

    var database = await openDatabase(
      path,
      password: password,
      onConfigure: (db) async {
        await db.execute('PRAGMA cipher_memory_security = ON');
        await db.execute('PRAGMA secure_delete = ON');
        await db.execute('PRAGMA journal_mode = DELETE');
        await db.execute('PRAGMA synchronous = FULL');
      },
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE smoke (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
        );
      },
    );
    await database.insert('smoke', <String, Object>{'payload': secret});
    await expectLater(
      database.transaction((txn) async {
        await txn.insert('smoke', <String, Object>{'payload': 'must-rollback'});
        throw StateError('simulated process-state failure');
      }),
      throwsStateError,
    );
    expect(await database.query('smoke'), hasLength(1));
    await database.close();

    final bytes = await file.readAsBytes();
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains(secret)));

    database = await openDatabase(path, password: password);
    expect(await database.query('smoke'), hasLength(1));
    final integrity = await database.rawQuery('PRAGMA cipher_integrity_check');
    if (integrity.isNotEmpty) {
      expect(integrity.every((row) => row.values.every((value) => value == 'ok')), isTrue);
    }
    await database.close();

    var wrongKeyRejected = false;
    try {
      final wrong = await openDatabase(path, password: 'definitely-not-the-database-key');
      await wrong.close();
    } catch (_) {
      wrongKeyRejected = true;
    }
    expect(wrongKeyRejected, isTrue);
    if (await file.exists()) await file.delete();
  });
  testWidgets('profile store migrates legacy records and fails closed on a wrong profile key', (_) async {
    final profileKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 17));
    final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 91));
    final blobName = 'sqlcipher-integration-${DateTime.now().microsecondsSinceEpoch}';
    final legacy = ProfileScopedSecureStorage(
      blobKey: profileKey,
      blobName: blobName,
    );
    await legacy.write(key: 'migration-check', value: 'preserve-this-record');
    await legacy.write(key: 'conversation-record', value: 'ciphertext-only');
    await legacy.close();

    final store = SqlCipherProfileStorage(blobKey: profileKey, blobName: blobName);
    expect(await store.read(key: 'migration-check'), 'preserve-this-record');
    expect(await store.readAll(), <String, String>{
      'migration-check': 'preserve-this-record',
      'conversation-record': 'ciphertext-only',
    });
    await expectLater(
      store.transaction(() async {
        await store.write(key: 'ratchet-advance', value: 'not-committed');
        await store.delete(key: 'migration-check');
        throw StateError('rollback transaction');
      }),
      throwsStateError,
    );
    expect(await store.read(key: 'migration-check'), 'preserve-this-record');
    expect(await store.read(key: 'ratchet-advance'), isNull);
    await store.close();

    final reopened = SqlCipherProfileStorage(blobKey: profileKey, blobName: blobName);
    expect(await reopened.read(key: 'conversation-record'), 'ciphertext-only');
    await reopened.close();

    final wrongProfile = SqlCipherProfileStorage(blobKey: wrongKey, blobName: blobName);
    await expectLater(wrongProfile.read(key: 'migration-check'), throwsA(anything));
    await wrongProfile.close();
    profileKey.fillRange(0, profileKey.length, 0);
    wrongKey.fillRange(0, wrongKey.length, 0);
  });
}