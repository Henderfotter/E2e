import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';
import 'gost_key_value_store.dart';

/// Stores the Signal identity key pair in the active vault profile store.
/// Session/pre-key stores are not wired until durable ratchet stores exist.
class SignalIdentityVault {
  SignalIdentityVault({
    FlutterSecureStorage? storage,
    GostKeyValueStore? keyValueStore,
  }) : _storage = keyValueStore ?? FlutterGostKeyValueStore(storage: storage);

  static const _identityKey = 'gost.signal.identity.v1';
  static const _registrationKey = 'gost.signal.registration.v1';

  final GostKeyValueStore _storage;
  IdentityKeyPair? _identity;
  int? _registrationId;

  bool get isReady => _identity != null && _registrationId != null;

  IdentityKeyPair get identityKeyPair {
    final identity = _identity;
    if (identity == null) {
      throw StateError('Signal identity has not been initialized.');
    }
    return identity;
  }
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

  /// Signs public pre-key material with this device's long-term Signal identity.
  Uint8List sign(Uint8List message) {
    final identity = _identity;
    if (identity == null) throw StateError('Signal identity has not been initialized.');
    return identity.sign(message: message.toList());
  }

  Future<void> initialize() async {
    if (isReady) return;
    try {
      await runGostTransaction(_storage, _initialize);
    } catch (_) {
      dispose();
      rethrow;
    }
  }

  Future<void> _initialize() async {
    await LibSignal.init();
    final encoded = await _storage.read(key: _identityKey);
    final savedRegistration = await _storage.read(key: _registrationKey);

    if (encoded != null && savedRegistration != null) {
      try {
        _identity = IdentityKeyPair.deserialize(bytes: base64Decode(encoded));
        final registrationId = int.parse(savedRegistration);
        if (registrationId < 1 || registrationId > 16380) {
          throw StateError('The saved Signal registration ID is invalid.');
        }
        _registrationId = registrationId;
        return;
      } catch (_) {
        throw StateError('The saved Signal identity is unreadable. Recovery is required.');
      }
    }

    // A half-written identity is not silently replaced.
    if (encoded != null || savedRegistration != null) {
      throw StateError('The saved Signal identity is incomplete. Recovery is required.');
    }

    final identity = IdentityKeyPair.generate();
    final registration = Random.secure().nextInt(16380) + 1;
    await _storage.write(key: _identityKey, value: base64Encode(identity.serialize()));
    await _storage.write(key: _registrationKey, value: registration.toString());
    _identity = identity;
    _registrationId = registration;
  }

  Uint8List exportPublicIdentity() => publicIdentityKey;

  void dispose() {
    _identity?.dispose();
    _identity = null;
    _registrationId = null;
  }
}
