import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';

/// Stores the Signal identity key pair in Android Keystore-backed secure storage.
/// Session/pre-key stores are deliberately not wired until durable atomic stores exist.
class SignalIdentityVault {
  SignalIdentityVault({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _identityKey = 'gost.signal.identity.v1';
  static const _registrationKey = 'gost.signal.registration.v1';

  final FlutterSecureStorage _storage;
  IdentityKeyPair? _identity;
  int? _registrationId;

  bool get isReady => _identity != null && _registrationId != null;
  int get registrationId {
    final value = _registrationId;
    if (value == null) throw StateError('Signal identity has not been initialized.');
    return value;
  }

  Uint8List get publicIdentityKey {
    final identity = _identity;
    if (identity == null) throw StateError('Signal identity has not been initialized.');
    return Uint8List.fromList(identity.publicKey);
  }

  Future<void> initialize() async {
    if (isReady) return;
    await LibSignal.init();
    final encoded = await _storage.read(key: _identityKey);
    final savedRegistration = await _storage.read(key: _registrationKey);

    if (encoded != null && savedRegistration != null) {
      try {
        _identity = IdentityKeyPair.deserialize(bytes: base64Decode(encoded));
        _registrationId = int.parse(savedRegistration);
        return;
      } catch (_) {
        // Do not silently replace a damaged identity: that would change the user's identity.
        throw StateError('The saved Signal identity is unreadable. Recovery is required.');
      }
    }

    final identity = IdentityKeyPair.generate();
    final registration = Random.secure().nextInt(16380) + 1;
    await _storage.write(key: _identityKey, value: base64Encode(identity.serialize()));
    await _storage.write(key: _registrationKey, value: registration.toString());
    _identity = identity;
    _registrationId = registration;
  }

  /// Public key bytes may be shared in a future authenticated key directory.
  /// Never export or log the private key or serialized identity pair.
  Uint8List exportPublicIdentity() => publicIdentityKey;

  void dispose() {
    _identity?.dispose();
    _identity = null;
    _registrationId = null;
  }
}
