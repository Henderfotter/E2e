import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';
import 'package:gost/features/chat/data/gost_relay_service.dart';

void main() {
  group('Signal public bundle serialization', () {
    test('serializes only public key material in the relay contract', () {
      const bundle = SignalPublicBundle(
        registrationId: 42,
        identityKey: 'identity-public',
        signedPreKey: SignalPreKey(
          id: 7,
          publicKey: 'signed-public',
          signature: 'signed-proof',
        ),
        kyberPreKey: SignalPreKey(
          id: 8,
          publicKey: 'kyber-public',
          signature: 'kyber-proof',
        ),
        oneTimePreKeys: [
          SignalPreKey(id: 9, publicKey: 'one-time-public'),
        ],
      );

      expect(bundle.toJson(), {
        'registrationId': 42,
        'identityKey': 'identity-public',
        'signedPreKey': {
          'id': 7,
          'publicKey': 'signed-public',
          'signature': 'signed-proof',
        },
        'kyberPreKey': {
          'id': 8,
          'publicKey': 'kyber-public',
          'signature': 'kyber-proof',
        },
        'oneTimePreKeys': [
          {'id': 9, 'publicKey': 'one-time-public'},
        ],
      });
    });

    test('parses a remote bundle without an available one-time pre-key', () {
      final bundle = RemoteSignalBundle.fromJson({
        'registrationId': 12,
        'identityKey': 'identity',
        'signedPreKey': {
          'id': 1,
          'publicKey': 'signed',
          'signature': 'signature',
        },
        'kyberPreKey': {
          'id': 2,
          'publicKey': 'kyber',
          'signature': 'kyber-signature',
        },
        'oneTimePreKey': null,
      });

      expect(bundle.registrationId, 12);
      expect(bundle.oneTimePreKey, isNull);
      expect(bundle.signedPreKey.signature, 'signature');
    });
  });

  test('parses an encrypted relay envelope as UTC', () {
    final message = RelayEnvelope.fromJson({
      'id': '00000000-0000-4000-8000-000000000001',
      'sender_id': '00000000-0000-4000-8000-000000000002',
      'recipient_id': '00000000-0000-4000-8000-000000000003',
      'ciphertext': 'gost-signal-v1:3:AQI',
      'created_at': '2027-01-01T10:00:00+02:00',
    });

    expect(message.ciphertext.message.type, CiphertextMessageType.preKey);
    expect(message.ciphertext.message.ciphertext, [1, 2]);
    expect(message.createdAt, DateTime.utc(2027, 1, 1, 8));
  });
}
