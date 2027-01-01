import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';
import 'package:gost/security/gost_key_value_store.dart';
import 'package:gost/security/gost_runtime.dart';
import 'package:gost/security/secure_signal_stores.dart';
import 'package:gost/security/signal_identity_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('concurrent conversation appends do not overwrite each other', () async {
    final storage = _MemoryKeyValueStore();
    final conversations = SecureConversationStore(keyValueStore: storage);
    final secondRuntimeStore = SecureConversationStore(keyValueStore: storage);

    await Future.wait([
      conversations.append('alice', {'id': 'one', 'text': 'first'}),
      secondRuntimeStore.append('alice', {'id': 'two', 'text': 'second'}),
      conversations.append('alice', {'id': 'one', 'text': 'duplicate'}),
    ]);

    final messages = await conversations.messages('alice');
    expect(messages.map((message) => message['id']).toSet(), {'one', 'two'});
    expect(messages, hasLength(2));
  });

  test('encrypted outgoing messages remain queued until relay delivery is confirmed', () async {
    final storage = _MemoryKeyValueStore();
    final conversations = SecureConversationStore(keyValueStore: storage);
    const envelope = <String, Object>{
      'id': 'message-1',
      'sender_id': 'me',
      'recipient_id': 'alice',
      'ciphertext': 'AQIDBA==',
      'created_at': '2026-12-31T12:00:00.000Z',
    };
    const message = <String, dynamic>{
      'id': 'message-1',
      'text': 'secret message',
      'createdAt': 1798718400000,
      'isMine': true,
      'verified': true,
    };

    await conversations.queueOutgoing(
      'alice',
      envelope: envelope,
      message: message,
    );
    await conversations.queueOutgoing(
      'alice',
      envelope: envelope,
      message: message,
    );

    expect(await conversations.pendingContacts(), ['alice']);
    expect(await conversations.pendingOutgoing('alice'), hasLength(1));
    expect((await conversations.messages('alice')).single['deliveryState'], 'pending');

    await conversations.markOutgoingSent('alice', 'message-1');

    expect(await conversations.pendingOutgoing('alice'), isEmpty);
    expect(await conversations.pendingContacts(), isEmpty);
    final saved = await conversations.messages('alice');
    expect(saved, hasLength(1));
    expect(saved.single['text'], 'secret message');
    expect(saved.single['deliveryState'], 'sent');
  });

  test('Signal transaction rolls back every staged mutation after failure', () async {
    final storage = _MemoryKeyValueStore();
    await storage.write(key: 'before', value: 'stable');
    await expectLater(
      runGostTransaction(storage, () async {
        await storage.write(key: 'session', value: 'advanced');
        await storage.delete(key: 'before');
        throw StateError('simulated ratchet persistence failure');
      }),
      throwsStateError,
    );
    expect(await storage.read(key: 'before'), 'stable');
    expect(await storage.read(key: 'session'), isNull);
  });

  test('a trusted remote Signal identity cannot be silently replaced', () async {
    await LibSignal.init();
    final storage = _MemoryKeyValueStore();
    final identityVault = SignalIdentityVault(keyValueStore: storage);
    final stores = SecureSignalStores(
      identityVault: identityVault,
      keyValueStore: storage,
    );
    final address = ProtocolAddress(name: 'alice', deviceId: 1);
    final first = PrivateKey.generate().getPublicKey();
    final replacement = PrivateKey.generate().getPublicKey();

    expect(await stores.saveIdentity(address, first), isTrue);
    await expectLater(
      stores.saveIdentity(address, replacement),
      throwsStateError,
    );
    final saved = await stores.getIdentity(address);
    expect(saved?.serialize(), first.serialize());
    saved?.dispose();
    first.dispose();
    replacement.dispose();
  });

  test('signed and Kyber pre-key stores support the IDs written by the manager', () async {
    await LibSignal.init();
    final storage = _MemoryKeyValueStore();
    final identityVault = SignalIdentityVault(keyValueStore: storage);
    final stores = SecureSignalStores(
      identityVault: identityVault,
      keyValueStore: storage,
    );
    final identity = IdentityKeyPair.generate();

    final signedPrivate = PrivateKey.generate();
    final signedPublic = signedPrivate.getPublicKey();
    final signed = SignedPreKeyRecord(
      id: 7,
      timestamp: BigInt.from(1),
      publicKey: signedPublic,
      privateKey: signedPrivate,
      signature: identity.sign(message: signedPublic.serialize().toList()),
    );

    final kyberPair = KyberKeyPair.generate();
    final kyberPublic = kyberPair.getPublicKey();
    final kyber = KyberPreKeyRecord.create(
      id: 9,
      timestamp: BigInt.from(1),
      keyPair: kyberPair,
      signature: identity.sign(message: kyberPublic.serialize().toList()),
    );

    await stores.storeSignedPreKey(7, signed);
    await stores.storeKyberPreKey(9, kyber);

    expect(await stores.containsSignedPreKey(7), isTrue);
    expect(await stores.containsKyberPreKey(9), isTrue);
    expect((await stores.loadSignedPreKey(7))?.id(), 7);
    expect((await stores.loadKyberPreKey(9))?.id(), 9);
    expect(await stores.getAllSignedPreKeyIds(), contains(7));
    expect(await stores.getAllKyberPreKeyIds(), contains(9));

    await stores.removeSignedPreKey(7);
    await stores.removeKyberPreKey(9);
    expect(await stores.containsSignedPreKey(7), isFalse);
    expect(await stores.containsKyberPreKey(9), isFalse);
  });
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
