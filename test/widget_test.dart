import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gost/theme/gost_theme.dart';
import 'package:gost/features/chat/data/gost_relay_service.dart';
import 'package:libsignal/libsignal.dart';

void main() {
  relayModelTests();
  test('Gost uses the intended dark theme and emerald accent', () {
    final theme = GostTheme.dark;

    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, GostTheme.background);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(GostTheme.accent, const Color(0xFF8BE0BD));
  });
}

void relayModelTests() {
  group('Signal relay transport models', () {
    test('public bundle serializes public key material', () {
      const bundle = SignalPublicBundle(
        registrationId: 7,
        identityKey: 'identity-public',
        signedPreKey: SignalPreKey(id: 2, publicKey: 'signed-public', signature: 'signature'),
        kyberPreKey: SignalPreKey(id: 3, publicKey: 'kyber-public', signature: 'kyber-signature'),
        oneTimePreKeys: [SignalPreKey(id: 4, publicKey: 'one-time-public')],
      );

      expect(bundle.toJson(), {
        'registrationId': 7,
        'identityKey': 'identity-public',
        'signedPreKey': {'id': 2, 'publicKey': 'signed-public', 'signature': 'signature'},
        'kyberPreKey': {'id': 3, 'publicKey': 'kyber-public', 'signature': 'kyber-signature'},
        'oneTimePreKeys': [{'id': 4, 'publicKey': 'one-time-public'}],
      });
    });

    test('remote bundle accepts an absent one-time pre-key', () {
      final bundle = RemoteSignalBundle.fromJson({
        'registrationId': 9,
        'identityKey': 'identity',
        'signedPreKey': {'id': 1, 'publicKey': 'signed', 'signature': 'signed-signature'},
        'kyberPreKey': {'id': 2, 'publicKey': 'kyber', 'signature': 'kyber-signature'},
        'oneTimePreKey': null,
      });
      expect(bundle.registrationId, 9);
      expect(bundle.oneTimePreKey, isNull);
    });

    test('typed Signal ciphertext round-trips with its message type', () {
      final original = RelayCiphertext.fromSignalMessage(
        CiphertextMessage(
          type: CiphertextMessageType.signal,
          ciphertext: Uint8List.fromList([1, 2]),
        ),
      );

      expect(original.toWire(), 'gost-signal-v1:2:AQI');
      final decoded = RelayCiphertext.fromWire(original.toWire());
      expect(decoded.message.type, CiphertextMessageType.signal);
      expect(decoded.message.ciphertext, orderedEquals([1, 2]));
    });

    test('relay ciphertext rejects libsignal plaintext-content messages', () {
      final plaintextContent = CiphertextMessage(
        type: CiphertextMessageType.plaintextContent,
        ciphertext: Uint8List.fromList([65, 66]),
      );

      expect(
        () => RelayCiphertext.fromSignalMessage(plaintextContent),
        throwsA(isA<GostRelayException>()),
      );
      expect(
        () => RelayCiphertext.fromWire('gost-signal-v1:8:QUI'),
        throwsA(isA<GostRelayException>()),
      );
    });

    test('relay envelope parses typed ciphertext and UTC timestamps', () {
      final envelope = RelayEnvelope.fromJson({
        'id': 'message-id',
        'sender_id': 'sender-id',
        'recipient_id': 'recipient-id',
        'ciphertext': 'gost-signal-v1:3:AQI',
        'created_at': '2027-01-01T10:00:00+01:00',
      });
      expect(envelope.senderId, 'sender-id');
      expect(envelope.recipientId, 'recipient-id');
      expect(envelope.ciphertext.message.type, CiphertextMessageType.preKey);
      expect(envelope.ciphertext.message.ciphertext, orderedEquals([1, 2]));
      expect(envelope.createdAt, DateTime.utc(2027, 1, 1, 9));
    });
  });
}
