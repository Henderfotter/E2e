import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';

import 'signal_identity_vault.dart';
import 'gost_key_value_store.dart';

/// Creates and persists the local public-key material needed for a future
/// authenticated Signal pre-key directory.
///
/// Private serialized records are kept only in the active encrypted vault profile store.
/// This class does not create sessions or encrypt/decrypt chat messages.
class SignalPreKeyManager {
  SignalPreKeyManager({
    FlutterSecureStorage? storage,
    GostKeyValueStore? keyValueStore,
  }) : _storage = keyValueStore ?? FlutterGostKeyValueStore(storage: storage);

  static const int poolSize = 100;
  static const int _initialSignedPreKeyId = 1;
  static const int _initialKyberPreKeyId = 1;
  static const String _manifestKey = 'gost.signal.prekeys.public.v1';
  static const String _signedPreKeyPrefix = 'gost.signal.signed-prekey.';
  static const String _kyberPreKeyPrefix = 'gost.signal.kyber-prekey.';
  static const String _legacySignedPreKeyStorageKey = 'gost.signal.signed-prekey.v1';
  static const String _legacyKyberPreKeyStorageKey = 'gost.signal.kyber-prekey.v1';
  static const String _oneTimePreKeyPrefix = 'gost.signal.prekey.';

  final GostKeyValueStore _storage;
  Map<String, dynamic>? _publicBundle;

  bool get isReady => _publicBundle != null;

  /// Contains only public material. Safe to pass to a future authenticated
  /// directory after account/device authentication has been implemented.
  Map<String, dynamic> get publicBundle {
    final bundle = _publicBundle;
    if (bundle == null) {
      throw StateError('Signal pre-keys have not been initialized.');
    }
    return Map<String, dynamic>.unmodifiable(bundle);
  }

  Future<void> initialize({required SignalIdentityVault identityVault}) async {
    if (_publicBundle != null) return;
    try {
      await runGostTransaction(_storage, () => _initialize(identityVault: identityVault));
    } catch (_) {
      _publicBundle = null;
      rethrow;
    }
  }

  Future<void> _initialize({required SignalIdentityVault identityVault}) async {
    if (_publicBundle != null) return;

    final existing = await _storage.read(key: _manifestKey);
    if (existing != null) {
      try {
        final decoded = jsonDecode(existing);
        if (decoded is! Map<String, dynamic> ||
            decoded['version'] != 1 ||
            decoded['oneTimePreKeys'] is! List ||
            (decoded['oneTimePreKeys'] as List).length != poolSize) {
          throw StateError('Saved Signal pre-key manifest is invalid.');
        }
        final signedMeta = decoded['signedPreKey'];
        final kyberMeta = decoded['kyberPreKey'];
        if (decoded['registrationId'] != identityVault.registrationId ||
            decoded['identityKey'] != base64Encode(identityVault.exportPublicIdentity()) ||
            signedMeta is! Map ||
            kyberMeta is! Map ||
            signedMeta['id'] is! int ||
            (signedMeta['id'] as int) < 1 ||
            kyberMeta['id'] is! int ||
            (kyberMeta['id'] as int) < 1 ||
            signedMeta['publicKey'] is! String ||
            signedMeta['signature'] is! String ||
            kyberMeta['publicKey'] is! String ||
            kyberMeta['signature'] is! String) {
          throw StateError('Saved Signal pre-key manifest does not match the identity.');
        }
        if (base64Decode(signedMeta['publicKey'] as String).isEmpty ||
            base64Decode(signedMeta['signature'] as String).isEmpty ||
            base64Decode(kyberMeta['publicKey'] as String).isEmpty ||
            base64Decode(kyberMeta['signature'] as String).isEmpty) {
          throw StateError('Saved signed or Kyber public material is invalid.');
        }
        final signedId = signedMeta['id'] as int;
        final kyberId = kyberMeta['id'] as int;
        var signedRecord = await _storage.read(key: _signedPreKeyKey(signedId));
        var kyberRecord = await _storage.read(key: _kyberPreKeyKey(kyberId));
        if (signedRecord == null && signedId == _initialSignedPreKeyId) {
          signedRecord = await _storage.read(key: _legacySignedPreKeyStorageKey);
          if (signedRecord != null) {
            await _storage.write(key: _signedPreKeyKey(signedId), value: signedRecord);
          }
        }
        if (kyberRecord == null && kyberId == _initialKyberPreKeyId) {
          kyberRecord = await _storage.read(key: _legacyKyberPreKeyStorageKey);
          if (kyberRecord != null) {
            await _storage.write(key: _kyberPreKeyKey(kyberId), value: kyberRecord);
          }
        }
        final complete = signedRecord != null && kyberRecord != null;
        // One-time pre-keys are deleted by libsignal after successful
        // consumption. Their absence is expected and must not trigger
        // regeneration or reuse of already-published IDs.
        if (complete) {
          final oneTimeEntries = (decoded['oneTimePreKeys'] as List);
          final manifestIds = oneTimeEntries
              .whereType<Map>()
              .map((item) => item['id'])
              .whereType<int>()
              .toList();
          for (final item in oneTimeEntries.whereType<Map>()) {
            if (item['id'] is! int ||
                item['publicKey'] is! String ||
                base64Decode(item['publicKey'] as String).isEmpty) {
              throw StateError('Saved one-time pre-key public material is invalid.');
            }
          }
          final manifestIdSet = manifestIds.toSet();
          if (manifestIds.length != poolSize ||
              manifestIdSet.length != poolSize ||
              manifestIds.any((id) => id < 1)) {
            throw StateError('Saved one-time pre-key IDs are invalid.');
          }

          // Keep unconsumed keys and replace consumed IDs with fresh IDs
          // above the largest ID ever published in this manifest.
          final retainedEntries = <Map<String, dynamic>>[];
          for (final item in oneTimeEntries.whereType<Map>()) {
            final id = item['id'] as int;
            final encodedRecord = await _storage.read(
              key: '$_oneTimePreKeyPrefix$id',
            );
            if (encodedRecord == null) continue;
            final record = PreKeyRecord.deserialize(
              bytes: base64Decode(encodedRecord),
            );
            try {
              if (record.id() != id ||
                  base64Encode(record.publicKey()) != item['publicKey']) {
                throw StateError('A saved one-time pre-key does not match its public manifest.');
              }
            } finally {
              record.dispose();
            }
            retainedEntries.add(Map<String, dynamic>.from(item));
          }
          final missingCount = poolSize - retainedEntries.length;
          if (missingCount > 0) {
            final maxPublishedId = manifestIds.reduce((a, b) => a > b ? a : b);
            final replacementIds = nextPreKeyIds(
              startId: maxPublishedId + 1,
              count: missingCount,
            );
            for (final id in replacementIds) {
              final privateKey = PrivateKey.generate();
              final publicKey = privateKey.getPublicKey();
              final record = PreKeyRecord(
                id: id,
                publicKey: publicKey,
                privateKey: privateKey,
              );
              await _storage.write(
                key: '$_oneTimePreKeyPrefix$id',
                value: base64Encode(record.serialize()),
              );
              retainedEntries.add(<String, dynamic>{
                'id': id,
                'publicKey': base64Encode(publicKey.serialize()),
              });
            }
          }
          final updatedBundle = Map<String, dynamic>.from(decoded)
            ..['oneTimePreKeys'] = retainedEntries;
          if (missingCount > 0) {
            await _storage.write(
              key: _manifestKey,
              value: jsonEncode(updatedBundle),
            );
          }
          final allowedIds = retainedEntries
              .map((item) => item['id'] as int)
              .toSet();

          final parsedSigned = SignedPreKeyRecord.deserialize(
            bytes: base64Decode(signedRecord!),
          );
          try {
            if (parsedSigned.id() != signedId ||
                base64Encode(parsedSigned.publicKey()) !=
                    signedMeta['publicKey'] ||
                base64Encode(parsedSigned.signature()) !=
                    signedMeta['signature']) {
              throw StateError('The saved signed pre-key does not match its public manifest.');
            }
          } finally {
            parsedSigned.dispose();
          }
          final parsedKyber = KyberPreKeyRecord.deserialize(
            bytes: base64Decode(kyberRecord!),
          );
          try {
            final kyberPublic = parsedKyber.getPublicKey();
            try {
              if (parsedKyber.id() != kyberId ||
                  base64Encode(kyberPublic.serialize()) !=
                      kyberMeta['publicKey'] ||
                  base64Encode(parsedKyber.signature()) !=
                      kyberMeta['signature']) {
                throw StateError('The saved Kyber pre-key does not match its public manifest.');
              }
            } finally {
              kyberPublic.dispose();
            }
          } finally {
            parsedKyber.dispose();
          }

          await _cleanupOldPreKeys(
            allowedOneTimeIds: allowedIds,
            signedId: signedId,
            kyberId: kyberId,
          );
          _publicBundle = updatedBundle;
          return;
        }
        throw StateError('Saved Signal pre-key material is incomplete. Recovery is required.');
      } catch (_) {
        throw StateError('Saved Signal pre-key material is unreadable. Recovery is required.');
      }
    }


    final existingKeys = await _storage.readAll();
    if (existingKeys.keys.any((key) =>
        key.startsWith(_oneTimePreKeyPrefix) ||
        key.startsWith(_signedPreKeyPrefix) ||
        key.startsWith(_kyberPreKeyPrefix) ||
        key == _legacySignedPreKeyStorageKey ||
        key == _legacyKyberPreKeyStorageKey)) {
      throw StateError('Orphaned Signal pre-key material exists without a manifest. Recovery is required.');
    }

    final oneTimePublicKeys = <Map<String, dynamic>>[];
    for (final id in nextPreKeyIds(startId: 1, count: poolSize)) {
      final privateKey = PrivateKey.generate();
      final publicKey = privateKey.getPublicKey();
      final record = PreKeyRecord(
        id: id,
        publicKey: publicKey,
        privateKey: privateKey,
      );
      await _storage.write(
        key: '$_oneTimePreKeyPrefix$id',
        value: base64Encode(record.serialize()),
      );
      oneTimePublicKeys.add({
        'id': id,
        'publicKey': base64Encode(publicKey.serialize()),
      });
    }

    final signedPrivateKey = PrivateKey.generate();
    final signedPublicKey = signedPrivateKey.getPublicKey();
    final signedSignature = identityVault.sign(signedPublicKey.serialize());
    final signedRecord = SignedPreKeyRecord(
      id: _initialSignedPreKeyId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      publicKey: signedPublicKey,
      privateKey: signedPrivateKey,
      signature: signedSignature.toList(),
    );
    await _storage.write(
      key: _signedPreKeyKey(_initialSignedPreKeyId),
      value: base64Encode(signedRecord.serialize()),
    );

    final kyberKeyPair = KyberKeyPair.generate();
    final kyberPublicKey = kyberKeyPair.getPublicKey();
    final kyberSignature = identityVault.sign(kyberPublicKey.serialize());
    final kyberRecord = KyberPreKeyRecord.create(
      id: _initialKyberPreKeyId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      keyPair: kyberKeyPair,
      signature: kyberSignature.toList(),
    );
    await _storage.write(
      key: _kyberPreKeyKey(_initialKyberPreKeyId),
      value: base64Encode(kyberRecord.serialize()),
    );

    // Commit the public manifest last. If generation is interrupted before
    // this point, startup fails closed rather than guessing whether orphaned
    // keys may already have been published.
    final bundle = <String, dynamic>{
      'version': 1,
      'registrationId': identityVault.registrationId,
      'identityKey': base64Encode(identityVault.exportPublicIdentity()),
      'oneTimePreKeys': oneTimePublicKeys,
      'signedPreKey': {
        'id': _initialSignedPreKeyId,
        'publicKey': base64Encode(signedPublicKey.serialize()),
        'signature': base64Encode(signedSignature),
        'timestamp': signedRecord.timestamp.toString(),
      },
      'kyberPreKey': {
        'id': _initialKyberPreKeyId,
        'publicKey': base64Encode(kyberPublicKey.serialize()),
        'signature': base64Encode(kyberSignature),
        'timestamp': kyberRecord.timestamp.toString(),
      },
    };
    await _storage.write(key: _manifestKey, value: jsonEncode(bundle));
    _publicBundle = bundle;
  }

  /// Reissue one-time, signed and Kyber pre-keys after restoring a backup.
  /// IDs advance beyond every ID in the snapshot so a previously published
  /// pre-key can never be reused on the replacement device.
  Future<void> rotateAfterRestore({
    required SignalIdentityVault identityVault,
  }) async {
    try {
      await runGostTransaction(_storage, () => _rotateAfterRestore(identityVault: identityVault));
    } catch (_) {
      _publicBundle = null;
      rethrow;
    }
  }

  Future<void> _rotateAfterRestore({
    required SignalIdentityVault identityVault,
  }) async {
    final raw = await _storage.read(key: _manifestKey);
    if (raw == null) throw StateError('No restored pre-key manifest exists.');
    final old = jsonDecode(raw);
    if (old is! Map ||
        old['version'] != 1 ||
        old['oneTimePreKeys'] is! List ||
        (old['oneTimePreKeys'] as List).length != poolSize ||
        old['signedPreKey'] is! Map ||
        old['kyberPreKey'] is! Map ||
        old['registrationId'] != identityVault.registrationId ||
        old['identityKey'] != base64Encode(identityVault.exportPublicIdentity())) {
      throw StateError('Restored pre-key manifest is invalid.');
    }
    final oldIds = (old['oneTimePreKeys'] as List)
        .whereType<Map>()
        .map((item) => item['id'])
        .whereType<int>()
        .toList();
    if (oldIds.length != poolSize ||
        oldIds.toSet().length != poolSize ||
        oldIds.any((id) => id < 1)) {
      throw StateError('Restored one-time pre-key pool is incomplete.');
    }
    final maxOneTimeId = oldIds.reduce((a, b) => a > b ? a : b);
    final oldSignedId = old['signedPreKey']['id'];
    final oldKyberId = old['kyberPreKey']['id'];
    if (oldSignedId is! int ||
        oldSignedId < 1 ||
        oldKyberId is! int ||
        oldKyberId < 1 ||
        maxOneTimeId >= 0x7fffffff - poolSize ||
        oldSignedId >= 0x7ffffffe ||
        oldKyberId >= 0x7ffffffe) {
      throw StateError('Restored pre-key ID space is exhausted or invalid.');
    }

    final oneTimePublicKeys = <Map<String, dynamic>>[];
    final nextIds = nextPreKeyIds(startId: maxOneTimeId + 1, count: poolSize);
    for (final id in nextIds) {
      final privateKey = PrivateKey.generate();
      final publicKey = privateKey.getPublicKey();
      final record = PreKeyRecord(id: id, publicKey: publicKey, privateKey: privateKey);
      await _storage.write(
        key: '$_oneTimePreKeyPrefix$id',
        value: base64Encode(record.serialize()),
      );
      oneTimePublicKeys.add({
        'id': id,
        'publicKey': base64Encode(publicKey.serialize()),
      });
    }

    final signedId = oldSignedId + 1;
    final signedPrivateKey = PrivateKey.generate();
    final signedPublicKey = signedPrivateKey.getPublicKey();
    final signedSignature = identityVault.sign(signedPublicKey.serialize());
    final signedRecord = SignedPreKeyRecord(
      id: signedId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      publicKey: signedPublicKey,
      privateKey: signedPrivateKey,
      signature: signedSignature.toList(),
    );
    await _storage.write(
      key: _signedPreKeyKey(signedId),
      value: base64Encode(signedRecord.serialize()),
    );

    final kyberId = oldKyberId + 1;
    final kyberKeyPair = KyberKeyPair.generate();
    final kyberPublicKey = kyberKeyPair.getPublicKey();
    final kyberSignature = identityVault.sign(kyberPublicKey.serialize());
    final kyberRecord = KyberPreKeyRecord.create(
      id: kyberId,
      timestamp: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      keyPair: kyberKeyPair,
      signature: kyberSignature.toList(),
    );
    await _storage.write(
      key: _kyberPreKeyKey(kyberId),
      value: base64Encode(kyberRecord.serialize()),
    );

    final bundle = <String, dynamic>{
      'version': 1,
      'registrationId': identityVault.registrationId,
      'identityKey': base64Encode(identityVault.exportPublicIdentity()),
      'oneTimePreKeys': oneTimePublicKeys,
      'signedPreKey': {
        'id': signedId,
        'publicKey': base64Encode(signedPublicKey.serialize()),
        'signature': base64Encode(signedSignature),
        'timestamp': signedRecord.timestamp.toString(),
      },
      'kyberPreKey': {
        'id': kyberId,
        'publicKey': base64Encode(kyberPublicKey.serialize()),
        'signature': base64Encode(kyberSignature),
        'timestamp': kyberRecord.timestamp.toString(),
      },
    };

    // Commit the new public manifest only after every new private record exists.
    await _storage.write(key: _manifestKey, value: jsonEncode(bundle));
    await _cleanupOldPreKeys(
      allowedOneTimeIds: nextIds.toSet(),
      signedId: signedId,
      kyberId: kyberId,
    );
    _publicBundle = bundle;
  }

  Future<void> _cleanupOldPreKeys({
    required Set<int> allowedOneTimeIds,
    required int signedId,
    required int kyberId,
  }) async {
    final all = await _storage.readAll();
    for (final key in all.keys) {
      if (key.startsWith(_oneTimePreKeyPrefix)) {
        final id = int.tryParse(key.substring(_oneTimePreKeyPrefix.length));
        if (id == null || !allowedOneTimeIds.contains(id)) {
          await _storage.delete(key: key);
        }
      } else if (key.startsWith(_signedPreKeyPrefix) &&
          key != _signedPreKeyKey(signedId)) {
        await _storage.delete(key: key);
      } else if (key.startsWith(_kyberPreKeyPrefix) &&
          key != _kyberPreKeyKey(kyberId)) {
        await _storage.delete(key: key);
      }
    }
    await _storage.delete(key: _legacySignedPreKeyStorageKey);
    await _storage.delete(key: _legacyKyberPreKeyStorageKey);
  }

  static String _signedPreKeyKey(int id) => '$_signedPreKeyPrefix$id';
  static String _kyberPreKeyKey(int id) => '$_kyberPreKeyPrefix$id';

  /// Allocates monotonically increasing positive IDs without wrapping.
  static List<int> nextPreKeyIds({required int startId, int count = poolSize}) {
    if (startId < 1 || count < 1 || startId > 0x7fffffff - count + 1) {
      throw ArgumentError('Pre-key ID range is invalid.');
    }
    return List<int>.generate(count, (index) => startId + index);
  }
}
