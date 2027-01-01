import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SQLCipher encrypts pages, commits atomically and rejects wrong keys', (tester) async {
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
}