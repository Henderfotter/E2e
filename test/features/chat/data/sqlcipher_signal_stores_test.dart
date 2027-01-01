import 'dart:typed_data';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_encrypted_database.dart';
import 'package:gost/features/chat/data/signal_storage_keys.dart';
import 'package:gost/features/chat/data/sqlcipher_signal_stores.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  setUpAll(() async {
    await LibSignal.init();
  });

  late SignalEncryptedDatabase database;
  late SqlCipherSignalStores stores;

  setUp(() {
    final random = Random(31);
    database = SignalEncryptedDatabase.openInMemory(
      keys: SignalStorageKeys(
        databaseKey: List<int>.generate(32, (_) => random.nextInt(256)),
        recordSealingKey: List<int>.generate(32, (_) => random.nextInt(256)),
      ),
    );
    stores = SqlCipherSignalStores(database);
  });

  tearDown(() async {
    await database.close();
  });

  test('persists local identity and registration ID', () async {
    final firstPair = await stores.identities.getIdentityKeyPair();
    final firstRegistrationId =
        await stores.identities.getLocalRegistrationId();

    final reopenedAdapter = SqlCipherIdentityKeyStore(database);
    final secondPair = await reopenedAdapter.getIdentityKeyPair();
    final secondRegistrationId = await reopenedAdapter.getLocalRegistrationId();

    expect(secondPair.serialize(), firstPair.serialize());
    expect(secondRegistrationId, firstRegistrationId);
    expect(firstRegistrationId, inInclusiveRange(1, 16380));
  });

  test('persists and compares remote identity keys', () async {
    final address = ProtocolAddress(name: 'alice', deviceId: 1);
    final keyPair = IdentityKeyPair.generate();
    final firstSave = await stores.identities.saveIdentity(
      address,
      PublicKey.deserialize(bytes: keyPair.publicKey),
    );
    final secondSave = await stores.identities.saveIdentity(
      address,
      PublicKey.deserialize(bytes: keyPair.publicKey),
    );

    expect(firstSave, isTrue);
    expect(secondSave, isFalse);
    expect(
      (await stores.identities.getIdentity(address))!
          .equals(other: PublicKey.deserialize(bytes: keyPair.publicKey)),
      isTrue,
    );
  });

  test('persists and durably removes one-time pre-keys', () async {
    final privateKey = PrivateKey.generate();
    final record = PreKeyRecord(
      id: 21,
      publicKey: privateKey.getPublicKey(),
      privateKey: privateKey,
    );

    await stores.preKeys.storePreKey(21, record);
    expect(await stores.preKeys.containsPreKey(21), isTrue);
    expect(
      (await stores.preKeys.loadPreKey(21))!.serialize(),
      record.serialize(),
    );
    expect(await stores.preKeys.getAllPreKeyIds(), [21]);

    await stores.preKeys.removePreKey(21);
    expect(await stores.preKeys.containsPreKey(21), isFalse);
  });

  test('persists signed pre-keys', () async {
    final identity = IdentityKeyPair.generate();
    final privateKey = PrivateKey.generate();
    final publicKey = privateKey.getPublicKey();
    final record = SignedPreKeyRecord(
      id: 22,
      timestamp: BigInt.from(123456),
      publicKey: publicKey,
      privateKey: privateKey,
      signature: identity.sign(message: publicKey.serialize()),
    );

    await stores.signedPreKeys.storeSignedPreKey(22, record);

    expect(await stores.signedPreKeys.containsSignedPreKey(22), isTrue);
    expect(
      (await stores.signedPreKeys.loadSignedPreKey(22))!.serialize(),
      record.serialize(),
    );
    expect(await stores.signedPreKeys.getAllSignedPreKeyIds(), [22]);
  });

  test('retires one-time Kyber keys and rejects replayed agreements', () async {
    final identity = IdentityKeyPair.generate();
    final keyPair = KyberKeyPair.generate();
    final publicKey = keyPair.getPublicKey();
    final oneTime = KyberPreKeyRecord.create(
      id: 31,
      timestamp: BigInt.from(123456),
      keyPair: keyPair,
      signature: identity.sign(message: publicKey.serialize()),
    );

    await stores.kyberPreKeys.storeKyberPreKey(31, oneTime);
    expect(await stores.kyberPreKeys.containsKyberPreKey(31), isTrue);

    final baseKey = PrivateKey.generate().getPublicKey();
    expect(
      await stores.kyberPreKeys.markKyberPreKeyUsed(31, 41, baseKey),
      isTrue,
    );
    expect(
      await stores.kyberPreKeys.markKyberPreKeyUsed(31, 41, baseKey),
      isFalse,
    );
    expect(await stores.kyberPreKeys.loadKyberPreKey(31), isNull);
  });

  test('keeps a last-resort Kyber key available but records each agreement',
      () async {
    final identity = IdentityKeyPair.generate();
    final keyPair = KyberKeyPair.generate();
    final publicKey = keyPair.getPublicKey();
    final lastResort = KyberPreKeyRecord.create(
      id: 32,
      timestamp: BigInt.from(123457),
      keyPair: keyPair,
      signature: identity.sign(message: publicKey.serialize()),
    );

    await stores.kyberPreKeys.storeLastResortKyberPreKey(32, lastResort);
    final baseKey = PrivateKey.generate().getPublicKey();

    expect(
      await stores.kyberPreKeys.markKyberPreKeyUsed(32, 42, baseKey),
      isTrue,
    );
    expect(await stores.kyberPreKeys.loadKyberPreKey(32), isNotNull);
    expect(
      await stores.kyberPreKeys.markKyberPreKeyUsed(32, 42, baseKey),
      isFalse,
    );
  });

  test('persists sender-key bytes by sender address and distribution ID',
      () async {
    final name = SenderKeyName(
      ProtocolAddress(name: 'group-sender', deviceId: 2),
      'distribution-uuid',
    );
    final record = [9, 8, 7, 6];

    await stores.senderKeys.storeSenderKey(name, Uint8List.fromList(record));

    expect(await stores.senderKeys.loadSenderKey(name), record);
  });
}
