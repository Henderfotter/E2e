import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/security/gost_key_value_store.dart';
import 'package:gost/security/secure_signal_stores.dart';
import 'package:gost/security/signal_identity_vault.dart';
import 'package:gost/security/signal_messaging_service.dart';
import 'package:gost/security/signal_prekey_manager.dart';
import 'package:gost/security/sqlcipher_profile_storage.dart';
import 'package:integration_test/integration_test.dart';
import 'package:libsignal/libsignal.dart';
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
      version: 1,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA cipher_memory_security = ON');
        await db.rawQuery('PRAGMA secure_delete = ON');
        await db.rawQuery('PRAGMA journal_mode = DELETE');
        await db.rawQuery('PRAGMA synchronous = FULL');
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
  testWidgets('profile store migrates Signal identity and prekeys and fails closed on a wrong profile key', (_) async {
    await LibSignal.init();
    final profileKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 17));
    final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 91));
    final blobName = 'sqlcipher-integration-${DateTime.now().microsecondsSinceEpoch}';
    final legacy = ProfileScopedSecureStorage(
      blobKey: profileKey,
      blobName: blobName,
    );
    final legacyIdentity = SignalIdentityVault(keyValueStore: legacy);
    await legacyIdentity.initialize();
    final legacyPreKeys = SignalPreKeyManager(keyValueStore: legacy);
    await legacyPreKeys.initialize(identityVault: legacyIdentity);
    final expectedPublicBundle = jsonEncode(legacyPreKeys.publicBundle);
    await legacy.write(key: 'migration-check', value: 'preserve-this-record');
    await legacy.write(key: 'conversation-record', value: 'ciphertext-only');
    legacyIdentity.dispose();
    await legacy.close();

    final store = SqlCipherProfileStorage(blobKey: profileKey, blobName: blobName);
    final migratedIdentity = SignalIdentityVault(keyValueStore: store);
    await migratedIdentity.initialize();
    final migratedPreKeys = SignalPreKeyManager(keyValueStore: store);
    await migratedPreKeys.initialize(identityVault: migratedIdentity);
    expect(jsonEncode(migratedPreKeys.publicBundle), expectedPublicBundle);
    expect(await store.read(key: 'migration-check'), 'preserve-this-record');
    final migratedValues = await store.readAll();
    expect(migratedValues['migration-check'], 'preserve-this-record');
    expect(migratedValues['conversation-record'], 'ciphertext-only');
    expect(migratedValues.containsKey('gost.signal.identity.v1'), isTrue);
    expect(migratedValues.containsKey('gost.signal.prekeys.public.v1'), isTrue);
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
    migratedIdentity.dispose();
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
  testWidgets('two SQLCipher-backed Signal profiles exchange messages and resume the ratchet after reopen', (_) async {
    await LibSignal.init();
    final aliceKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 21));
    final bobKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 121));
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final aliceStorage = SqlCipherProfileStorage(blobKey: aliceKey, blobName: 'sqlcipher-alice-$suffix');
    final bobStorage = SqlCipherProfileStorage(blobKey: bobKey, blobName: 'sqlcipher-bob-$suffix');
    final aliceIdentity = SignalIdentityVault(keyValueStore: aliceStorage);
    final bobIdentity = SignalIdentityVault(keyValueStore: bobStorage);
    await aliceIdentity.initialize();
    await bobIdentity.initialize();
    final alicePreKeys = SignalPreKeyManager(keyValueStore: aliceStorage);
    final bobPreKeys = SignalPreKeyManager(keyValueStore: bobStorage);
    await alicePreKeys.initialize(identityVault: aliceIdentity);
    await bobPreKeys.initialize(identityVault: bobIdentity);
    final aliceStores = SecureSignalStores(identityVault: aliceIdentity, keyValueStore: aliceStorage);
    final bobStores = SecureSignalStores(identityVault: bobIdentity, keyValueStore: bobStorage);
    final aliceAddress = ProtocolAddress(name: 'sqlcipher-alice-$suffix', deviceId: 1);
    final bobAddress = ProtocolAddress(name: 'sqlcipher-bob-$suffix', deviceId: 1);
    var aliceMessaging = SignalMessagingService(localAddress: aliceAddress, stores: aliceStores);
    var bobMessaging = SignalMessagingService(localAddress: bobAddress, stores: bobStores);
    final usedPreKeyId = ((bobPreKeys.publicBundle['oneTimePreKeys'] as List).first as Map)['id'] as int;
    final bobBundle = _preKeyBundle(bobPreKeys.publicBundle);
    final aliceRemote = PublicKey.deserialize(bytes: bobIdentity.exportPublicIdentity());
    final bobRemote = PublicKey.deserialize(bytes: aliceIdentity.exportPublicIdentity());
    await aliceStores.saveIdentity(bobAddress, aliceRemote);
    await bobStores.saveIdentity(aliceAddress, bobRemote);
    aliceRemote.dispose();
    bobRemote.dispose();
    await aliceMessaging.establishSession(bobAddress, bobBundle);
    const first = 'first encrypted SQLCipher message';
    final firstEnvelope = await aliceMessaging.encrypt(bobAddress, first);
    expect(firstEnvelope, isNot(contains(first)));
    expect(await bobMessaging.decrypt(aliceAddress, firstEnvelope), first);
    const reply = 'reply after PQXDH';
    final replyEnvelope = await bobMessaging.encrypt(aliceAddress, reply);
    expect(await aliceMessaging.decrypt(bobAddress, replyEnvelope), reply);
    aliceIdentity.dispose();
    bobIdentity.dispose();
    await aliceStorage.close();
    await bobStorage.close();

    final aliceStorageReopened = SqlCipherProfileStorage(blobKey: aliceKey, blobName: 'sqlcipher-alice-$suffix');
    final bobStorageReopened = SqlCipherProfileStorage(blobKey: bobKey, blobName: 'sqlcipher-bob-$suffix');
    final aliceIdentityReopened = SignalIdentityVault(keyValueStore: aliceStorageReopened);
    final bobIdentityReopened = SignalIdentityVault(keyValueStore: bobStorageReopened);
    await aliceIdentityReopened.initialize();
    await bobIdentityReopened.initialize();
    final aliceStoresReopened = SecureSignalStores(identityVault: aliceIdentityReopened, keyValueStore: aliceStorageReopened);
    final bobPreKeysReopened = SignalPreKeyManager(keyValueStore: bobStorageReopened);
    await bobPreKeysReopened.initialize(identityVault: bobIdentityReopened);
    final replenishedIds = (bobPreKeysReopened.publicBundle['oneTimePreKeys'] as List)
        .map((item) => (item as Map)['id'] as int)
        .toList();
    expect(replenishedIds, hasLength(SignalPreKeyManager.poolSize));
    expect(replenishedIds, contains(101));
    expect(replenishedIds, isNot(contains(usedPreKeyId)));
    final bobStoresReopened = SecureSignalStores(identityVault: bobIdentityReopened, keyValueStore: bobStorageReopened);
    aliceMessaging = SignalMessagingService(localAddress: aliceAddress, stores: aliceStoresReopened);
    bobMessaging = SignalMessagingService(localAddress: bobAddress, stores: bobStoresReopened);
    const followUp = 'ratchet continued after database reopen';
    final followUpEnvelope = await aliceMessaging.encrypt(bobAddress, followUp);
    expect(await bobMessaging.decrypt(aliceAddress, followUpEnvelope), followUp);
    aliceIdentityReopened.dispose();
    bobIdentityReopened.dispose();
    await aliceStorageReopened.close();
    await bobStorageReopened.close();
    bobBundle.dispose();
    aliceKey.fillRange(0, aliceKey.length, 0);
    bobKey.fillRange(0, bobKey.length, 0);
  });
}
PreKeyBundle _preKeyBundle(Map<String, dynamic> data) {
  final signed = Map<String, dynamic>.from(data['signedPreKey'] as Map);
  final kyber = Map<String, dynamic>.from(data['kyberPreKey'] as Map);
  final oneTime = Map<String, dynamic>.from((data['oneTimePreKeys'] as List).first as Map);
  return PreKeyBundle(
    registrationId: data['registrationId'] as int,
    deviceId: 1,
    preKeyId: oneTime['id'] as int,
    preKeyPublic: base64Decode(oneTime['publicKey'] as String),
    signedPreKeyId: signed['id'] as int,
    signedPreKeyPublic: base64Decode(signed['publicKey'] as String),
    signedPreKeySignature: base64Decode(signed['signature'] as String),
    identityKey: base64Decode(data['identityKey'] as String),
    kyberPreKeyId: kyber['id'] as int,
    kyberPreKeyPublic: base64Decode(kyber['publicKey'] as String),
    kyberPreKeySignature: base64Decode(kyber['signature'] as String),
  );
}