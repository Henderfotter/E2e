import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'secure_signal_stores.dart';
import 'gost_key_value_store.dart';

/// Owns the PQXDH session setup and Double Ratchet operations for one device.
///
/// Callers must send only [encodeEnvelope] output through the relay. The relay
/// must never receive plaintext. Calls are serialized across the complete local
/// Signal account, including across runtime reinitialization, because sessions,
/// identity records and pre-key consumption share local store state.
class SignalMessagingService {
  SignalMessagingService({
    required this.localAddress,
    required this.stores,
  });

  final ProtocolAddress localAddress;
  final SecureSignalStores stores;
  static final Map<String, Future<void>> _tails = {};

  String _lockKey() =>
      '${localAddress.name()}/${localAddress.deviceId()}';

  Future<T> _serialized<T>(
    Future<T> Function() action,
  ) async {
    // All contacts on this local device share identity/pre-key state. A
    // per-remote-address lock would allow operations for different peers to
    // interleave mutations to that shared state.
    final key = _lockKey();
    final previous = _tails[key] ?? Future<void>.value();
    final done = Completer<void>();
    _tails[key] = done.future;
    await previous;
    try {
      return await runGostTransaction(stores.storage, action);
    } finally {
      done.complete();
      if (identical(_tails[key], done.future)) _tails.remove(key);
    }
  }

  /// Establishes a PQXDH session from an authenticated remote pre-key bundle.
  ///
  /// The bundle must come from the authenticated Gost directory and the
  /// remote identity must be explicitly approved by safety-number comparison.
  Future<void> establishSession(
    ProtocolAddress remoteAddress,
    PreKeyBundle bundle, {
    PublicKey? approvedIdentity,
  }) => _serialized(() async {
        if (approvedIdentity != null) {
          await stores.saveIdentity(remoteAddress, approvedIdentity);
        }
        final builder = SessionBuilder(
          localAddress: localAddress,
          sessionStore: stores,
          identityKeyStore: stores,
        );
        await builder.processPreKeyBundle(remoteAddress, bundle);
      });

  /// Encrypts plaintext and returns a versioned, transport-ready envelope.
  Future<String> encrypt(
    ProtocolAddress remoteAddress,
    String plaintext,
  ) => _serialized(() async {
        final cipher = _cipher();
        final result = await cipher.encrypt(
          remoteAddress,
          Uint8List.fromList(utf8.encode(plaintext)),
        );
        return encodeEnvelope(result);
      });

  /// Decrypts a received versioned envelope. Never display or acknowledge
  /// plaintext until this future completes and libsignal has persisted state.
  Future<String> decrypt(
    ProtocolAddress remoteAddress,
    String envelope,
  ) => _serialized(() async {
        final message = decodeEnvelope(envelope);
        final plaintext = await _cipher().decrypt(remoteAddress, message);
        return utf8.decode(plaintext, allowMalformed: false);
      });

  SessionCipher _cipher() => SessionCipher(
        localAddress: localAddress,
        sessionStore: stores,
        identityKeyStore: stores,
        preKeyStore: stores,
        signedPreKeyStore: stores,
        kyberPreKeyStore: stores,
      );

  static String encodeEnvelope(CiphertextMessage message) => jsonEncode({
        'version': 1,
        'type': message.type.value,
        'ciphertext': base64Encode(message.ciphertext),
      });

  static CiphertextMessage decodeEnvelope(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != 1 ||
        decoded['type'] is! int ||
        decoded['ciphertext'] is! String) {
      throw const FormatException('Invalid Gost encrypted message envelope.');
    }
    final type = CiphertextMessageType.fromValue(decoded['type'] as int);
    if (type != CiphertextMessageType.signal &&
        type != CiphertextMessageType.preKey) {
      throw const FormatException('Unsupported Signal message type.');
    }
    return CiphertextMessage(
      type: type,
      ciphertext: base64Decode(decoded['ciphertext'] as String),
    );
  }
}
