import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'signal_encrypted_database.dart';

/// The six durable libsignal stores backed by one encrypted SQLCipher
/// connection. Every value is authenticated-encrypted before it reaches
/// SQLite; all operations share the database transaction context.
final class SqlCipherSignalStores {
  SqlCipherSignalStores(this.database)
      : sessions = SqlCipherSessionStore(database),
        identities = SqlCipherIdentityKeyStore(database),
        preKeys = SqlCipherPreKeyStore(database),
        signedPreKeys = SqlCipherSignedPreKeyStore(database),
        kyberPreKeys = SqlCipherKyberPreKeyStore(database),
        senderKeys = SqlCipherSenderKeyStore(database);

  final SignalEncryptedDatabase database;
  final SqlCipherSessionStore sessions;
  final SqlCipherIdentityKeyStore identities;
  final SqlCipherPreKeyStore preKeys;
  final SqlCipherSignedPreKeyStore signedPreKeys;
  final SqlCipherKyberPreKeyStore kyberPreKeys;
  final SqlCipherSenderKeyStore senderKeys;
}

String _addressKey(ProtocolAddress address) =>
    _namedAddressKey(address.name(), address.deviceId());

String _namedAddressKey(String name, int deviceId) =>
    '${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}:$deviceId';

String _addressPrefix(String name) =>
    '${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}:';

int? _parseDeviceId(String key, String prefix) {
  if (!key.startsWith(prefix)) return null;
  return int.tryParse(key.substring(prefix.length));
}

final class SqlCipherSessionStore implements SessionStore {
  SqlCipherSessionStore(this.database);

  final SignalEncryptedDatabase database;
  static const _store = 'sessions';

  @override
  Future<SessionRecord?> loadSession(ProtocolAddress address) async {
    final bytes = await database.getRecord(
      store: _store,
      key: _addressKey(address),
    );
    return bytes == null ? null : SessionRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeSession(
    ProtocolAddress address,
    SessionRecord record,
  ) =>
      database.putRecord(
        store: _store,
        key: _addressKey(address),
        value: record.serialize(),
      );

  @override
  Future<bool> containsSession(ProtocolAddress address) async =>
      await database.getRecord(
        store: _store,
        key: _addressKey(address),
      ) !=
      null;

  @override
  Future<void> deleteSession(ProtocolAddress address) =>
      database.deleteRecord(store: _store, key: _addressKey(address));

  @override
  Future<void> deleteAllSessions(String name) async {
    final prefix = _addressPrefix(name);
    await database.runInTransaction(() async {
      final keys = await database.listRecordKeys(store: _store);
      for (final key in keys.where((key) => key.startsWith(prefix))) {
        await database.deleteRecord(store: _store, key: key);
      }
    });
  }

  @override
  Future<List<int>> getSubDeviceSessions(String name) async {
    final prefix = _addressPrefix(name);
    final keys = await database.listRecordKeys(store: _store);
    return keys
        .map((key) => _parseDeviceId(key, prefix))
        .whereType<int>()
        .toList()
      ..sort();
  }
}

final class SqlCipherIdentityKeyStore implements IdentityKeyStore {
  SqlCipherIdentityKeyStore(
    this.database, {
    Random? random,
  }) : _random = random ?? Random.secure();

  final SignalEncryptedDatabase database;
  final Random _random;
  static const _identityPairKey = 'local.identity-key-pair.v1';
  static const _registrationIdKey = 'local.registration-id.v1';
  static const _remoteStore = 'remote-identities';

  @override
  Future<IdentityKeyPair> getIdentityKeyPair() =>
      database.runInTransaction(() async {
        final bytes = await database.getMetadata(_identityPairKey);
        if (bytes != null) return IdentityKeyPair.deserialize(bytes: bytes);
        final pair = IdentityKeyPair.generate();
        await database.putMetadata(_identityPairKey, pair.serialize());
        return pair;
      });

  @override
  Future<int> getLocalRegistrationId() =>
      database.runInTransaction(() async {
        final bytes = await database.getMetadata(_registrationIdKey);
        if (bytes != null) {
          if (bytes.length != 4) {
            throw const SignalStorageDatabaseException(
              'Stored Signal registration ID is malformed.',
            );
          }
          return ByteData.sublistView(Uint8List.fromList(bytes)).getUint32(0);
        }
        final id = 1 + _random.nextInt(16380);
        final data = ByteData(4)..setUint32(0, id);
        await database.putMetadata(_registrationIdKey, data.buffer.asUint8List());
        return id;
      });

  @override
  Future<bool> saveIdentity(
    ProtocolAddress address,
    PublicKey identityKey,
  ) async {
    final key = _addressKey(address);
    final existing = await database.getRecord(store: _remoteStore, key: key);
    final changed = existing == null ||
        !PublicKey.deserialize(bytes: existing).equals(other: identityKey);
    await database.putRecord(
      store: _remoteStore,
      key: key,
      value: identityKey.serialize(),
    );
    return changed;
  }

  @override
  Future<PublicKey?> getIdentity(ProtocolAddress address) async {
    final bytes = await database.getRecord(
      store: _remoteStore,
      key: _addressKey(address),
    );
    return bytes == null ? null : PublicKey.deserialize(bytes: bytes);
  }

  @override
  Future<bool> isTrustedIdentity(
    ProtocolAddress address,
    PublicKey identityKey,
    Direction direction,
  ) async {
    final existing = await getIdentity(address);
    return existing == null || existing.equals(other: identityKey);
  }
}

final class SqlCipherPreKeyStore implements PreKeyStore {
  SqlCipherPreKeyStore(this.database);

  final SignalEncryptedDatabase database;
  static const _store = 'pre-keys';

  @override
  Future<PreKeyRecord?> loadPreKey(int preKeyId) async {
    final bytes = await database.getRecord(store: _store, key: '$preKeyId');
    return bytes == null ? null : PreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storePreKey(int preKeyId, PreKeyRecord record) =>
      database.putRecord(
        store: _store,
        key: '$preKeyId',
        value: record.serialize(),
      );

  @override
  Future<bool> containsPreKey(int preKeyId) async =>
      await database.getRecord(store: _store, key: '$preKeyId') != null;

  @override
  Future<void> removePreKey(int preKeyId) =>
      database.deleteRecord(store: _store, key: '$preKeyId');

  @override
  Future<List<int>> getAllPreKeyIds() async {
    final keys = await database.listRecordKeys(store: _store);
    return keys.map(int.parse).toList()..sort();
  }
}

final class SqlCipherSignedPreKeyStore implements SignedPreKeyStore {
  SqlCipherSignedPreKeyStore(this.database);

  final SignalEncryptedDatabase database;
  static const _store = 'signed-pre-keys';

  @override
  Future<SignedPreKeyRecord?> loadSignedPreKey(int signedPreKeyId) async {
    final bytes = await database.getRecord(
      store: _store,
      key: '$signedPreKeyId',
    );
    return bytes == null ? null : SignedPreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeSignedPreKey(
    int signedPreKeyId,
    SignedPreKeyRecord record,
  ) =>
      database.putRecord(
        store: _store,
        key: '$signedPreKeyId',
        value: record.serialize(),
      );

  @override
  Future<bool> containsSignedPreKey(int signedPreKeyId) async =>
      await database.getRecord(
        store: _store,
        key: '$signedPreKeyId',
      ) !=
      null;

  @override
  Future<void> removeSignedPreKey(int signedPreKeyId) =>
      database.deleteRecord(store: _store, key: '$signedPreKeyId');

  @override
  Future<List<int>> getAllSignedPreKeyIds() async {
    final keys = await database.listRecordKeys(store: _store);
    return keys.map(int.parse).toList()..sort();
  }
}

final class SqlCipherKyberPreKeyStore implements KyberPreKeyStore {
  SqlCipherKyberPreKeyStore(this.database);

  final SignalEncryptedDatabase database;
  static const _store = 'kyber-pre-keys';
  static const _metadataStore = 'kyber-key-metadata';

  /// Stores a one-time Kyber key. It is retired durably on first use.
  @override
  Future<void> storeKyberPreKey(
    int kyberPreKeyId,
    KyberPreKeyRecord record,
  ) =>
      _storeKyberKey(kyberPreKeyId, record, oneTime: true);

  /// Explicitly stores a reusable last-resort key.
  ///
  /// The libsignal interface has no parameter for the key kind, so callers
  /// publishing a last-resort key must use this method rather than
  /// [storeKyberPreKey].
  Future<void> storeLastResortKyberPreKey(
    int kyberPreKeyId,
    KyberPreKeyRecord record,
  ) =>
      _storeKyberKey(kyberPreKeyId, record, oneTime: false);

  Future<void> _storeKyberKey(
    int id,
    KyberPreKeyRecord record, {
    required bool oneTime,
  }) =>
      database.runInTransaction(() async {
        await database.putRecord(
          store: _store,
          key: '$id',
          value: record.serialize(),
        );
        await database.putRecord(
          store: _metadataStore,
          key: '$id',
          value: [oneTime ? 0 : 1, 0],
        );
      });

  @override
  Future<KyberPreKeyRecord?> loadKyberPreKey(int kyberPreKeyId) async {
    final metadata = await database.getRecord(
      store: _metadataStore,
      key: '$kyberPreKeyId',
    );
    if (metadata == null || metadata.length != 2) return null;
    if (metadata[0] == 0 && metadata[1] == 1) return null;

    final bytes = await database.getRecord(
      store: _store,
      key: '$kyberPreKeyId',
    );
    return bytes == null ? null : KyberPreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<bool> containsKyberPreKey(int kyberPreKeyId) async =>
      await loadKyberPreKey(kyberPreKeyId) != null;

  @override
  Future<bool> markKyberPreKeyUsed(
    int kyberPreKeyId,
    int signedPreKeyId,
    PublicKey baseKey,
  ) async {
    try {
      return await database.runInTransaction(() async {
        final isNew = await database.recordKyberAgreement(
          kyberPreKeyId: kyberPreKeyId,
          signedPreKeyId: signedPreKeyId,
          baseKey: baseKey.serialize(),
        );
        if (!isNew) return false;

        final metadata = await database.getRecord(
          store: _metadataStore,
          key: '$kyberPreKeyId',
        );
        if (metadata != null &&
            metadata.length == 2 &&
            metadata[0] == 0) {
          await database.putRecord(
            store: _metadataStore,
            key: '$kyberPreKeyId',
            value: [0, 1],
          );
        }
        return true;
      });
    } catch (_) {
      // The Rust callback must not receive a Dart exception. Failure is
      // fail-closed and indistinguishable from a refused/replayed agreement.
      return false;
    }
  }

  @override
  Future<void> removeKyberPreKey(int kyberPreKeyId) =>
      database.runInTransaction(() async {
        await database.deleteRecord(store: _store, key: '$kyberPreKeyId');
        await database.deleteRecord(
          store: _metadataStore,
          key: '$kyberPreKeyId',
        );
      });

  @override
  Future<List<int>> getAllKyberPreKeyIds() async {
    final keys = await database.listRecordKeys(store: _store);
    final ids = <int>[];
    for (final key in keys) {
      final id = int.tryParse(key);
      if (id != null && await containsKyberPreKey(id)) ids.add(id);
    }
    ids.sort();
    return ids;
  }
}

final class SqlCipherSenderKeyStore implements SenderKeyStore {
  SqlCipherSenderKeyStore(this.database);

  final SignalEncryptedDatabase database;
  static const _store = 'sender-keys';

  String _key(SenderKeyName name) =>
      '${_namedAddressKey(name.sender.name(), name.sender.deviceId())}:'
      '${base64Url.encode(utf8.encode(name.distributionId)).replaceAll('=', '')}';

  @override
  Future<Uint8List?> loadSenderKey(SenderKeyName senderKeyName) =>
      database.getRecord(store: _store, key: _key(senderKeyName));

  @override
  Future<void> storeSenderKey(
    SenderKeyName senderKeyName,
    Uint8List record,
  ) =>
      database.putRecord(
        store: _store,
        key: _key(senderKeyName),
        value: record,
      );
}
