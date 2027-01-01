import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';
import 'package:gost/features/chat/data/gost_relay_service.dart';

void main() {
  group('Signal public bundle models', () {
    test('serializes only public key material', () {
      const bundle = SignalPublicBundle(
        registrationId: 42,
        identityKey: 'identity-public',
        signedPreKey: SignalPreKey(
          id: 1,
          publicKey: 'signed-public',
          signature: 'signed-proof',
        ),
        kyberPreKey: SignalPreKey(
          id: 2,
          publicKey: 'kyber-public',
          signature: 'kyber-proof',
        ),
        oneTimePreKeys: [
          SignalPreKey(id: 3, publicKey: 'one-time-public'),
        ],
      );

      final json = bundle.toJson();
      expect(json['registrationId'], 42);
      expect(json['identityKey'], 'identity-public');
      expect(json['signedPreKey']['signature'], 'signed-proof');
      expect(json['kyberPreKey']['signature'], 'kyber-proof');
      expect(json['oneTimePreKeys'], [
        {'id': 3, 'publicKey': 'one-time-public'},
      ]);
      expect(json.toString(), isNot(contains('privateKey')));
    });

    test('parses a claimed one-time pre-key bundle', () {
      final bundle = RemoteSignalBundle.fromJson({
        'registrationId': 7,
        'identityKey': 'identity',
        'signedPreKey': {
          'id': 10,
          'publicKey': 'signed',
          'signature': 'signature',
        },
        'kyberPreKey': {
          'id': 11,
          'publicKey': 'kyber',
          'signature': 'signature',
        },
        'oneTimePreKey': {'id': 12, 'publicKey': 'one-time'},
      });

      expect(bundle.registrationId, 7);
      expect(bundle.signedPreKey.signature, 'signature');
      expect(bundle.oneTimePreKey?.id, 12);
      expect(bundle.oneTimePreKey?.signature, isNull);
    });

    test('parses an empty one-time pre-key result', () {
      final bundle = RemoteSignalBundle.fromJson({
        'registrationId': 7,
        'identityKey': 'identity',
        'signedPreKey': {
          'id': 10,
          'publicKey': 'signed',
          'signature': 'signature',
        },
        'kyberPreKey': {
          'id': 11,
          'publicKey': 'kyber',
          'signature': 'signature',
        },
        'oneTimePreKey': null,
      });

      expect(bundle.oneTimePreKey, isNull);
    });
  });

  test('normalizes relay envelope timestamps to UTC', () {
    final envelope = RelayEnvelope.fromJson({
      'id': 'message-id',
      'sender_id': 'sender-id',
      'recipient_id': 'recipient-id',
      'ciphertext': 'gost-signal-v1:2:AQI',
      'created_at': '2027-01-01T10:00:00+01:00',
    });

    expect(envelope.ciphertext.message.type, CiphertextMessageType.signal);
    expect(envelope.ciphertext.message.ciphertext, orderedEquals([1, 2]));
    expect(envelope.createdAt.isUtc, isTrue);
    expect(envelope.createdAt.toIso8601String(), '2027-01-01T09:00:00.000Z');
  });

  test('rejects explicit plaintext-content Signal message type', () {
    final plaintext = CiphertextMessage(
      type: CiphertextMessageType.plaintextContent,
      ciphertext: Uint8List.fromList([65]),
    );
    expect(() => RelayCiphertext.fromSignalMessage(plaintext), throwsA(isA<GostRelayException>()));
  });
}
