import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';

import 'package:gost/security/gost_key_value_store.dart';
import 'package:gost/security/secure_signal_stores.dart';
import 'package:gost/security/signal_identity_vault.dart';
import 'package:gost/security/signal_messaging_service.dart';
import 'package:gost/security/signal_prekey_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Alice and Bob establish a Signal session and exchange messages both ways', () async {
    await LibSignal.init();

    final aliceStorage = _MemoryKeyValueStore();
    final bobStorage = _MemoryKeyValueStore();

    final aliceIdentity = SignalIdentityVault(keyValueStore: aliceStorage);
    final bobIdentity = SignalIdentityVault(keyValueStore: bobStorage);
    await aliceIdentity.initialize();
    await bobIdentity.initialize();

    final alicePreKeys = SignalPreKeyManager(keyValueStore: aliceStorage);
    final bobPreKeys = SignalPreKeyManager(keyValueStore: bobStorage);
    await alicePreKeys.initialize(identityVault: aliceIdentity);
    await bobPreKeys.initialize(identityVault: bobIdentity);

    final aliceStores = SecureSignalStores(
      identityVault: aliceIdentity,
      keyValueStore: aliceStorage,
    );
    final bobStores = SecureSignalStores(
      identityVault: bobIdentity,
      keyValueStore: bobStorage,
    );

    final aliceAddress = ProtocolAddress(name: 'alice', deviceId: 1);
    final bobAddress = ProtocolAddress(name: 'bob', deviceId: 1);
    final aliceMessaging = SignalMessagingService(
      localAddress: aliceAddress,
      stores: aliceStores,
    );
    final bobMessaging = SignalMessagingService(
      localAddress: bobAddress,
      stores: bobStores,
    );

    final aliceBundle = _bundle(alicePreKeys.publicBundle);
    final bobBundle = _bundle(bobPreKeys.publicBundle);

    // In production this trust decision is gated by safety-number confirmation.
    final aliceRemoteIdentity = PublicKey.deserialize(
      bytes: bobIdentity.exportPublicIdentity(),
    );
    final bobRemoteIdentity = PublicKey.deserialize(
      bytes: aliceIdentity.exportPublicIdentity(),
    );
    await aliceStores.saveIdentity(bobAddress, aliceRemoteIdentity);
    await bobStores.saveIdentity(aliceAddress, bobRemoteIdentity);
    aliceRemoteIdentity.dispose();
    bobRemoteIdentity.dispose();

    await aliceMessaging.establishSession(bobAddress, bobBundle);

    const first = 'Hej Bob – meddelande från Alice';
    final firstCiphertext = await aliceMessaging.encrypt(bobAddress, first);
    expect(firstCiphertext, isNot(contains(first)));
    expect(await bobMessaging.decrypt(aliceAddress, firstCiphertext), first);

    const reply = 'Hej Alice – svar från Bob';
    final replyCiphertext = await bobMessaging.encrypt(aliceAddress, reply);
    expect(replyCiphertext, isNot(contains(reply)));
    expect(await aliceMessaging.decrypt(bobAddress, replyCiphertext), reply);

    const followUp = 'Nästa meddelande efter ratchet-rotation';
    final followUpCiphertext = await aliceMessaging.encrypt(bobAddress, followUp);
    expect(await bobMessaging.decrypt(aliceAddress, followUpCiphertext), followUp);

    aliceBundle.dispose();
  });
}

PreKeyBundle _bundle(Map<String, dynamic> data) {
  final signed = Map<String, dynamic>.from(data['signedPreKey'] as Map);
  final kyber = Map<String, dynamic>.from(data['kyberPreKey'] as Map);
  final oneTime = Map<String, dynamic>.from(
    (data['oneTimePreKeys'] as List).first as Map,
  );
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

class _MemoryKeyValueStore implements TransactionalGostKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<bool> containsKey({required String key}) async => values.containsKey(key);

  @override
  Future<Map<String, String>> readAll() async => Map<String, String>.from(values);

  @override
  Future<void> replaceAll(Map<String, String> values) async {
    this.values
      ..clear()
      ..addAll(values);
  }

  @override
  Future<T> transaction<T>(Future<T> Function() action) async {
    final snapshot = Map<String, String>.from(values);
    try {
      return await action();
    } catch (_) {
      values
        ..clear()
        ..addAll(snapshot);
      rethrow;
    }
  }

  @override
  Future<void> close() async {}

  @override
  void dispose() {}
}
