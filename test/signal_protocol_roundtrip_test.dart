import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  setUpAll(() async {
    await LibSignal.init();
  });

  test('two independent Signal clients establish PQXDH and exchange ratcheted messages', () async {
    final aliceAddress = ProtocolAddress(name: 'alice-test', deviceId: 1);
    final bobAddress = ProtocolAddress(name: 'bob-test', deviceId: 1);

    final aliceIdentity = IdentityKeyPair.generate();
    final bobIdentity = IdentityKeyPair.generate();
    final aliceSessions = InMemorySessionStore();
    final bobSessions = InMemorySessionStore();
    final aliceIdentities = InMemoryIdentityKeyStore(aliceIdentity, 101);
    final bobIdentities = InMemoryIdentityKeyStore(bobIdentity, 202);
    final alicePreKeys = InMemoryPreKeyStore();
    final bobPreKeys = InMemoryPreKeyStore();
    final aliceSigned = InMemorySignedPreKeyStore();
    final bobSigned = InMemorySignedPreKeyStore();
    final aliceKyber = InMemoryKyberPreKeyStore();
    final bobKyber = InMemoryKyberPreKeyStore();

    const preKeyId = 42;
    const signedPreKeyId = 7;
    const kyberPreKeyId = 1;

    final preKeyPrivate = PrivateKey.generate();
    final preKeyPublic = preKeyPrivate.getPublicKey();
    await bobPreKeys.storePreKey(preKeyId, PreKeyRecord(
      id: preKeyId, publicKey: preKeyPublic, privateKey: preKeyPrivate,
    ));

    final signedPrivate = PrivateKey.generate();
    final signedPublic = signedPrivate.getPublicKey();
    final signedSignature = bobIdentity.sign(message: signedPublic.serialize().toList());
    await bobSigned.storeSignedPreKey(signedPreKeyId, SignedPreKeyRecord(
      id: signedPreKeyId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      publicKey: signedPublic,
      privateKey: signedPrivate,
      signature: signedSignature.toList(),
    ));

    final kyberPair = KyberKeyPair.generate();
    final kyberPublic = kyberPair.getPublicKey();
    final kyberSignature = bobIdentity.sign(message: kyberPublic.serialize().toList());
    await bobKyber.storeKyberPreKey(kyberPreKeyId, KyberPreKeyRecord.create(
      id: kyberPreKeyId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      keyPair: kyberPair,
      signature: kyberSignature.toList(),
    ));

    final bundle = PreKeyBundle(
      registrationId: 202,
      deviceId: bobAddress.deviceId(),
      preKeyId: preKeyId,
      preKeyPublic: preKeyPublic.serialize(),
      signedPreKeyId: signedPreKeyId,
      signedPreKeyPublic: signedPublic.serialize().toList(),
      signedPreKeySignature: signedSignature.toList(),
      identityKey: bobIdentity.publicKey.toList(),
      kyberPreKeyId: kyberPreKeyId,
      kyberPreKeyPublic: kyberPublic.serialize().toList(),
      kyberPreKeySignature: kyberSignature.toList(),
    );

    await SessionBuilder(
      localAddress: aliceAddress,
      sessionStore: aliceSessions,
      identityKeyStore: aliceIdentities,
    ).processPreKeyBundle(bobAddress, bundle);

    final aliceCipher = SessionCipher(
      localAddress: aliceAddress,
      sessionStore: aliceSessions,
      identityKeyStore: aliceIdentities,
      preKeyStore: alicePreKeys,
      signedPreKeyStore: aliceSigned,
      kyberPreKeyStore: aliceKyber,
    );
    final bobCipher = SessionCipher(
      localAddress: bobAddress,
      sessionStore: bobSessions,
      identityKeyStore: bobIdentities,
      preKeyStore: bobPreKeys,
      signedPreKeyStore: bobSigned,
      kyberPreKeyStore: bobKyber,
    );

    final first = await aliceCipher.encrypt(
      bobAddress, Uint8List.fromList(utf8.encode('Hej från Alice')),
    );
    expect(utf8.decode(await bobCipher.decrypt(aliceAddress, first)), 'Hej från Alice');

    final reply = await bobCipher.encrypt(
      aliceAddress, Uint8List.fromList(utf8.encode('Hej från Bob')),
    );

    // libsignal 9.1.1 embeds Signal's SPQR ratchet in the normal
    // SessionCipher path. The PQ ratchet header must accompany a regular
    // Signal message; the relay envelope does not implement crypto itself.
    expect(reply.type, CiphertextMessageType.signal);
    final replySignal = SignalMessage.deserialize(data: reply.ciphertext);
    final replyPqRatchet = replySignal.pqRatchet();
    expect(replyPqRatchet, isNotNull);
    expect(replyPqRatchet!, isNotEmpty);

    expect(utf8.decode(await aliceCipher.decrypt(bobAddress, reply)), 'Hej från Bob');

    final followUp = await aliceCipher.encrypt(
      bobAddress, Uint8List.fromList(utf8.encode('Ratchet fortsätter')),
    );
    expect(followUp.type, CiphertextMessageType.signal);
    final followUpSignal = SignalMessage.deserialize(data: followUp.ciphertext);
    final followUpPqRatchet = followUpSignal.pqRatchet();
    expect(followUpPqRatchet, isNotNull);
    expect(followUpPqRatchet!, isNotEmpty);
    expect(utf8.decode(await bobCipher.decrypt(aliceAddress, followUp)), 'Ratchet fortsätter');
  });
}
