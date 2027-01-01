import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Small interface so key lifecycle behaviour can be tested without invoking
/// platform channels.
abstract interface class SignalKeyVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Platform-backed implementation for Android and iOS.
///
/// Android uses the KeyStore-backed RSA-OAEP key-wrapping configuration
/// with AES-GCM data encryption, which supports the app's Android API 24 floor. iOS uses a non-synchronizable ThisDeviceOnly Keychain
/// item. Other platforms are intentionally not treated as equivalent security
/// boundaries.
class PlatformSignalKeyVault implements SignalKeyVault {
  PlatformSignalKeyVault()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(
            enforceBiometrics: false,
            resetOnError: false,
            migrateOnAlgorithmChange: false,
            migrateWithBackup: false,
            storageNamespace: 'gost_signal_v1',
          ),
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.first_unlock_this_device,
            synchronizable: false,
            accountName: 'gost_signal_v1',
          ),
        );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Independent secrets used for SQLCipher and per-record AEAD sealing.
///
/// A partial key set is treated as corruption, not silently regenerated:
/// generating replacement keys would make existing encrypted state
/// inaccessible and could disguise a rollback or storage-loss event.
final class SignalStorageKeys {
  const SignalStorageKeys({
    required this.databaseKey,
    required this.recordSealingKey,
  });

  final List<int> databaseKey;
  final List<int> recordSealingKey;
}

final class SignalStorageKeyProvider {
  SignalStorageKeyProvider(
    this._vault, {
    Random? random,
  }) : _random = random ?? Random.secure();

  static const _databaseKeyName = 'signal.database-key.v1';
  static const _recordKeyName = 'signal.record-sealing-key.v1';

  final SignalKeyVault _vault;
  final Random _random;

  /// Whether any part of the key set already exists in platform storage.
  /// Used to detect loss of both the database and device-local marker.
  Future<bool> hasAnyKeyMaterial() async =>
      await _vault.read(_databaseKeyName) != null ||
      await _vault.read(_recordKeyName) != null;

  /// Loads existing keys or provisions both on a genuinely new installation.
  ///
  /// The two values are generated independently and never written to ordinary
  /// preferences or application files. The caller must still establish and
  /// verify the separate non-backed-up rollback marker before opening a
  /// previously existing database.
  Future<SignalStorageKeys> loadOrCreate({bool databaseExists = false}) async {
    final databaseValue = await _vault.read(_databaseKeyName);
    final recordValue = await _vault.read(_recordKeyName);

    if (databaseValue == null && recordValue == null) {
      if (databaseExists) {
        throw const SignalStorageKeyException(
          'Signal database exists but platform keys are missing; refusing to create replacement keys.',
        );
      }
      final databaseKey = _newKey();
      final recordKey = _newKey();

      // Write the second key first. If provisioning is interrupted, the next
      // launch observes a partial set and fails closed instead of replacing it.
      await _vault.write(_recordKeyName, base64UrlEncode(recordKey));
      await _vault.write(_databaseKeyName, base64UrlEncode(databaseKey));

      return SignalStorageKeys(
        databaseKey: databaseKey,
        recordSealingKey: recordKey,
      );
    }

    if (databaseValue == null || recordValue == null) {
      throw const SignalStorageKeyException(
        'Signal storage key set is incomplete; refusing to regenerate keys.',
      );
    }

    final databaseKey = _decodeKey(databaseValue);
    final recordKey = _decodeKey(recordValue);
    return SignalStorageKeys(
      databaseKey: databaseKey,
      recordSealingKey: recordKey,
    );
  }

  List<int> _newKey() =>
      List<int>.generate(32, (_) => _random.nextInt(256), growable: false);

  List<int> _decodeKey(String value) {
    try {
      final decoded = base64Url.decode(base64Url.normalize(value));
      if (decoded.length != 32) {
        throw const FormatException('Expected a 32-byte key.');
      }
      return decoded;
    } on FormatException {
      throw const SignalStorageKeyException(
        'Signal storage key is malformed; refusing to reset encrypted state.',
      );
    }
  }
}

final class SignalStorageKeyException implements Exception {
  const SignalStorageKeyException(this.message);

  final String message;

  @override
  String toString() => 'SignalStorageKeyException: $message';
}
