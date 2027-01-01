import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';

import 'signal_identity_vault.dart';
import 'gost_key_value_store.dart';

/// Secure-storage-backed implementations of libsignal's direct-message stores.
///
/// All callbacks await the platform storage write before returning. The app
/// must additionally serialize complete cipher operations per remote address.
/// This storage adapter is a first integration step; backup rollback protection
/// and a transactional durable database are still required before production.
class SecureSignalStores implements SessionStore, IdentityKeyStore,
    PreKeyStore, SignedPreKeyStore, KyberPreKeyStore, SenderKeyStore {
  SecureSignalStores({
    required this.identityVault,
    FlutterSecureStorage? storage,
    GostKeyValueStore? keyValueStore,
  }) : storage = keyValueStore ?? FlutterGostKeyValueStore(storage: storage);

  final SignalIdentityVault identityVault;
  final GostKeyValueStore storage;

  static const _sessionPrefix = 'gost.signal.session.v1.';
  static const _remoteIdentityPrefix = 'gost.signal.remote-identity.v1.';
  static const _preKeyPrefix = 'gost.signal.prekey.';
  static const _signedKeyPrefix = 'gost.signal.signed-prekey.';
  static const _kyberKeyPrefix = 'gost.signal.kyber-prekey.';
  static const _kyberUsedPrefix = 'gost.signal.kyber-used.v1.';
  static const _kyberAgreementPrefix = 'gost.signal.kyber-agreement.v1.';
  static const _senderKeyPrefix = 'gost.signal.sender-key.v1.';

  String _address(ProtocolAddress address) =>
      '${Uri.encodeComponent(address.name())}.${address.deviceId()}';
  String _sessionKey(ProtocolAddress address) =>
      '$_sessionPrefix${_address(address)}';
  String _identityKey(ProtocolAddress address) =>
      '$_remoteIdentityPrefix${Uri.encodeComponent(address.name())}';

  @override
  Future<SessionRecord?> loadSession(ProtocolAddress address) async {
    final raw = await storage.read(key: _sessionKey(address));
    return raw == null
        ? null
        : SessionRecord.deserialize(bytes: base64Decode(raw));
  }

  @override
  Future<void> storeSession(ProtocolAddress address, SessionRecord record) =>
      storage.write(
        key: _sessionKey(address),
        value: base64Encode(record.serialize()),
      );

  @override
  Future<bool> containsSession(ProtocolAddress address) async =>
      await storage.containsKey(key: _sessionKey(address));

  @override
  Future<void> deleteSession(ProtocolAddress address) =>
      storage.delete(key: _sessionKey(address));

  @override
  Future<void> deleteAllSessions(String name) async {
    final all = await storage.readAll();
    final prefix = '$_sessionPrefix${Uri.encodeComponent(name)}.';
    for (final key in all.keys.where((key) => key.startsWith(prefix))) {
      await storage.delete(key: key);
    }
  }

  @override
  Future<List<int>> getSubDeviceSessions(String name) async {
    final all = await storage.readAll();
    final prefix = '$_sessionPrefix${Uri.encodeComponent(name)}.';
    return all.keys
        .where((key) => key.startsWith(prefix))
        .map((key) => int.tryParse(key.substring(prefix.length)))
        .whereType<int>()
        .toList();
  }

  @override
  Future<IdentityKeyPair> getIdentityKeyPair() async =>
      identityVault.identityKeyPair;

  @override
  Future<int> getLocalRegistrationId() async => identityVault.registrationId;

  @override
  Future<bool> saveIdentity(
    ProtocolAddress address,
    PublicKey identityKey,
  ) async {
    final key = _identityKey(address);
    final encoded = base64Encode(identityKey.serialize());
    final old = await storage.read(key: key);
    if (old == encoded) return false;
    if (old != null) {
      throw StateError('A trusted Signal identity cannot be replaced implicitly.');
    }
    await storage.write(key: key, value: encoded);
    return true;
  }

  @override
  Future<PublicKey?> getIdentity(ProtocolAddress address) async {
    final raw = await storage.read(key: _identityKey(address));
    return raw == null
        ? null
        : PublicKey.deserialize(bytes: base64Decode(raw));
  }

  @override
  Future<bool> isTrustedIdentity(
    ProtocolAddress address,
    PublicKey identityKey,
    Direction direction,
  ) async {
    final old = await storage.read(key: _identityKey(address));
    // No implicit trust on first use. The UI must compare the Signal safety
    // number and save the identity before a session can be established.
    return old != null && old == base64Encode(identityKey.serialize());
  }

  @override
  Future<PreKeyRecord?> loadPreKey(int preKeyId) async {
    final raw = await storage.read(key: '$_preKeyPrefix$preKeyId');
    return raw == null ? null : PreKeyRecord.deserialize(bytes: base64Decode(raw));
  }

  @override
  Future<void> storePreKey(int preKeyId, PreKeyRecord record) =>
      storage.write(
        key: '$_preKeyPrefix$preKeyId',
        value: base64Encode(record.serialize()),
      );

  @override
  Future<bool> containsPreKey(int preKeyId) async =>
      await storage.containsKey(key: '$_preKeyPrefix$preKeyId');

  @override
  Future<void> removePreKey(int preKeyId) =>
      storage.delete(key: '$_preKeyPrefix$preKeyId');

  @override
  Future<List<int>> getAllPreKeyIds() async {
    final all = await storage.readAll();
    return all.keys
        .where((key) => key.startsWith(_preKeyPrefix))
        .map((key) => int.tryParse(key.substring(_preKeyPrefix.length)))
        .whereType<int>()
        .toList();
  }

  @override
  Future<SignedPreKeyRecord?> loadSignedPreKey(int signedPreKeyId) async {
    final raw = await storage.read(key: '$_signedKeyPrefix$signedPreKeyId');
    return raw == null
        ? null
        : SignedPreKeyRecord.deserialize(bytes: base64Decode(raw));
  }

  @override
  Future<void> storeSignedPreKey(
    int signedPreKeyId,
    SignedPreKeyRecord record,
  ) => storage.write(
        key: '$_signedKeyPrefix$signedPreKeyId',
        value: base64Encode(record.serialize()),
      );

  @override
  Future<bool> containsSignedPreKey(int signedPreKeyId) =>
      storage.containsKey(key: '$_signedKeyPrefix$signedPreKeyId');

  @override
  Future<void> removeSignedPreKey(int signedPreKeyId) =>
      storage.delete(key: '$_signedKeyPrefix$signedPreKeyId');

  @override
  Future<List<int>> getAllSignedPreKeyIds() async {
    final all = await storage.readAll();
    return all.keys
        .where((key) => key.startsWith(_signedKeyPrefix))
        .map((key) => int.tryParse(key.substring(_signedKeyPrefix.length)))
        .whereType<int>()
        .toList();
  }

  @override
  Future<KyberPreKeyRecord?> loadKyberPreKey(int kyberPreKeyId) async {
    final raw = await storage.read(key: '$_kyberKeyPrefix$kyberPreKeyId');
    return raw == null
        ? null
        : KyberPreKeyRecord.deserialize(bytes: base64Decode(raw));
  }

  @override
  Future<void> storeKyberPreKey(
    int kyberPreKeyId,
    KyberPreKeyRecord record,
  ) => storage.write(
        key: '$_kyberKeyPrefix$kyberPreKeyId',
        value: base64Encode(record.serialize()),
      );

  @override
  Future<bool> containsKyberPreKey(int kyberPreKeyId) =>
      storage.containsKey(key: '$_kyberKeyPrefix$kyberPreKeyId');

  @override
  Future<bool> markKyberPreKeyUsed(
    int kyberPreKeyId,
    int signedPreKeyId,
    PublicKey baseKey,
  ) async {
    final agreement = '$_kyberAgreementPrefix$kyberPreKeyId.$signedPreKeyId.'
        '${base64Url.encode(baseKey.serialize())}';
    if (await storage.containsKey(key: agreement)) return false;
    // A Kyber pre-key can support multiple distinct agreements. Only reject
    // a repeated (key ID, signed-prekey ID, base-key) agreement to prevent replay.
    await storage.write(key: agreement, value: '1');
    return true;
  }

  @override
  Future<void> removeKyberPreKey(int kyberPreKeyId) async {
    await storage.delete(key: '$_kyberKeyPrefix$kyberPreKeyId');
    await storage.delete(key: '$_kyberUsedPrefix$kyberPreKeyId');
  }

  @override
  Future<List<int>> getAllKyberPreKeyIds() async {
    final all = await storage.readAll();
    return all.keys
        .where((key) => key.startsWith(_kyberKeyPrefix))
        .map((key) => int.tryParse(key.substring(_kyberKeyPrefix.length)))
        .whereType<int>()
        .toList();
  }

  String _senderKeyName(SenderKeyName name) =>
      '$_senderKeyPrefix${Uri.encodeComponent(name.sender.name())}.'
      '${name.sender.deviceId()}.${Uri.encodeComponent(name.distributionId)}';

  @override
  Future<Uint8List?> loadSenderKey(SenderKeyName senderKeyName) async {
    final raw = await storage.read(key: _senderKeyName(senderKeyName));
    return raw == null ? null : Uint8List.fromList(base64Decode(raw));
  }

  @override
  Future<void> storeSenderKey(
    SenderKeyName senderKeyName,
    Uint8List record,
  ) => storage.write(
        key: _senderKeyName(senderKeyName),
        value: base64Encode(record),
      );
}
