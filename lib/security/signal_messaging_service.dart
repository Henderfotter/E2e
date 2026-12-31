import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'secure_signal_stores.dart';

/// Owns the PQXDH session setup and Double Ratchet operations for one device.
///
/// Callers must send only [encodeEnvelope] output through the relay. The relay
/// must never receive plaintext. Calls are serialized per remote protocol
/// address to prevent a Double Ratchet state rewind under concurrent sends.
class SignalMessagingService {
  SignalMessagingService({
    required this.localAddress,
    required this.stores,
  });

  final ProtocolAddress localAddress;
  final SecureSignalStores stores;
  final Map<String, Future<void>> _tails = {};

  String _lockKey(ProtocolAddress address) =>
      '${address.name()}/${address.deviceId()}';

  Future<T> _serialized<T>(
    ProtocolAddress address,
    Future<T> Function() action,
  ) async {
    final key = _lockKey(address);
    final previous = _tails[key] ?? Future<void>.value();
    final done = Completer<void>();
    _tails[key] = done.future;
    await previous;
    try {
      return await action();
    } finally {
      done.complete();
      if (identical(_tails[key], done.future)) _tails.remove(key);
    }
  }

  /// Establishes a PQXDH session from an authenticated remote pre-key bundle.
  ///
  /// The bundle must come from an authenticated directory and the remote
  /// identity must be verified by the user before this method is used for
  /// sensitive conversations. The current relay/key-directory work is not
  /// yet wired to this method.
  Future<void> establishSession(
    ProtocolAddress remoteAddress,
    PreKeyBundle bundle,
  ) => _serialized(remoteAddress, () async {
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
  ) => _serialized(remoteAddress, () async {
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
  ) => _serialized(remoteAddress, () async {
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
