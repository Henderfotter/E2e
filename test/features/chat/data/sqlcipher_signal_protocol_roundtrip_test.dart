import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/chat/data/signal_encrypted_database.dart';
import 'package:gost/features/chat/data/signal_storage_keys.dart';
import 'package:gost/features/chat/data/sqlcipher_signal_stores.dart';
import 'package:gost/features/chat/data/signal_protocol_service.dart';
import 'package:gost/features/chat/data/signal_operation_locks.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  setUpAll(() async {
    await LibSignal.init();
  });

  test('two SQLCipher clients establish, encrypt and decrypt through all stores',
      () async {
    final aliceDb = _database(101);
    final bobDb = _database(202);
    addTearDown(aliceDb.close);
    addTearDown(bobDb.close);

    final alice = SqlCipherSignalStores(aliceDb);
    final bob = SqlCipherSignalStores(bobDb);
    final aliceAddress = ProtocolAddress(name: 'alice-device', deviceId: 1);
    final bobAddress = ProtocolAddress(name: 'bob-device', deviceId: 1);

    final bobIdentity = await bob.identities.getIdentityKeyPair();
    final bobRegistrationId = await bob.identities.getLocalRegistrationId();

    final bobPreKeyPrivate = PrivateKey.generate();
    final bobPreKey = PreKeyRecord(
      id: 101,
      publicKey: bobPreKeyPrivate.getPublicKey(),
      privateKey: bobPreKeyPrivate,
    );
    await bob.preKeys.storePreKey(101, bobPreKey);

    final bobSignedPrivate = PrivateKey.generate();
    final bobSignedPublic = bobSignedPrivate.getPublicKey();
    final bobSignedPreKey = SignedPreKeyRecord(
      id: 102,
      timestamp: BigInt.from(123456789),
      publicKey: bobSignedPublic,
      privateKey: bobSignedPrivate,
      signature: bobIdentity.sign(message: bobSignedPublic.serialize()),
    );
    await bob.signedPreKeys.storeSignedPreKey(102, bobSignedPreKey);

    final bobKyberPair = KyberKeyPair.generate();
    final bobKyberPublic = bobKyberPair.getPublicKey();
    final bobKyberPreKey = KyberPreKeyRecord.create(
      id: 103,
      timestamp: BigInt.from(123456789),
      keyPair: bobKyberPair,
      signature: bobIdentity.sign(message: bobKyberPublic.serialize()),
    );
    await bob.kyberPreKeys.storeKyberPreKey(103, bobKyberPreKey);

    final bundle = PreKeyBundle(
      registrationId: bobRegistrationId,
      deviceId: 1,
      preKeyId: 101,
      preKeyPublic: bobPreKey.publicKey(),
      signedPreKeyId: 102,
      signedPreKeyPublic: bobSignedPreKey.publicKey(),
      signedPreKeySignature: bobSignedPreKey.signature(),
      identityKey: bobIdentity.publicKey,
      kyberPreKeyId: 103,
      kyberPreKeyPublic: bobKyberPublic.serialize(),
      kyberPreKeySignature: bobKyberPreKey.signature(),
    );

    final aliceProtocol = SignalProtocolService(
      localAddress: aliceAddress,
      stores: alice,
      operationLocks: SignalOperationLocks(),
    );
    final bobProtocol = SignalProtocolService(
      localAddress: bobAddress,
      stores: bob,
      operationLocks: SignalOperationLocks(),
    );

    // This verifies that Rust-to-Dart callbacks join the connection-scoped
    // transaction and that the complete protocol operation commits atomically.
    await aliceProtocol.establishSession(bobAddress, bundle);

    expect(await alice.sessions.containsSession(bobAddress), isTrue);
    expect(await alice.identities.getIdentity(bobAddress), isNotNull);

    const message = 'durable Signal storage round-trip';
    final encrypted = await aliceProtocol.encrypt(
      bobAddress,
      Uint8List.fromList(utf8.encode(message)),
    ).timeout(const Duration(seconds: 15));

    expect(encrypted.isPreKeyMessage, isTrue);

    final plaintext = await bobProtocol
        .decrypt(aliceAddress, encrypted)
        .timeout(const Duration(seconds: 15));

    expect(utf8.decode(plaintext), message);
    expect(await bob.sessions.containsSession(aliceAddress), isTrue);
    expect(await bob.preKeys.containsPreKey(101), isFalse);
    expect(await bob.kyberPreKeys.containsKyberPreKey(103), isFalse);
    expect(await bob.identities.getIdentity(aliceAddress), isNotNull);
  });
}

SignalEncryptedDatabase _database(int seed) {
  final random = Random(seed);
  return SignalEncryptedDatabase.openInMemory(
    keys: SignalStorageKeys(
      databaseKey: List<int>.generate(32, (_) => random.nextInt(256)),
      recordSealingKey: List<int>.generate(32, (_) => random.nextInt(256)),
    ),
  );
}
