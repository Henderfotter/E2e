import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/transport/ciphertext_envelope.dart';
import 'package:gost/features/transport/ciphertext_relay.dart';
import 'package:http/http.dart' as http;

void main() {
  test('ciphertext envelope round-trips bytes without text conversion', () {
    final original = CiphertextEnvelope(
      id: 'm-1',
      senderId: 'device-a',
      recipientId: 'device-b',
      ciphertext: Uint8List.fromList([0, 1, 2, 127, 255]),
      createdAt: DateTime.utc(2026, 12, 31),
    );
    final decoded = CiphertextEnvelope.fromJson(original.toJson());
    expect(decoded.id, original.id);
    expect(decoded.senderId, original.senderId);
    expect(decoded.recipientId, original.recipientId);
    expect(decoded.ciphertext, orderedEquals(original.ciphertext));
    expect(decoded.createdAt, original.createdAt);
  });

  test('relay refuses cleartext HTTP endpoints', () {
    final client = http.Client();
    expect(
      () => CiphertextRelay(
        baseUri: Uri.parse('http://example.com'),
        accessToken: 'test-token',
        client: client,
      ),
      throwsArgumentError,
    );
    client.close();
  });
}
