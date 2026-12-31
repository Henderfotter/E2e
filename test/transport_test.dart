import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gost/features/transport/ciphertext_envelope.dart';
import 'package:gost/features/transport/ciphertext_relay.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

  test('relay inbox accepts the server messages response object', () async {
    final client = MockClient((request) async => http.Response(
      '{"messages":[{"id":"m-2","sender_id":"alice","recipient_id":"bob","ciphertext":"AQID","created_at":"2026-12-31T12:00:00Z"}]}',
      200,
      headers: {'content-type': 'application/json'},
    ));
    final relay = CiphertextRelay(
      baseUri: Uri.parse('https://relay.example'),
      accessToken: 'test-token',
      client: client,
    );

    final messages = await relay.fetchInbox('bob');
    expect(messages, hasLength(1));
    expect(messages.single.id, 'm-2');
    expect(messages.single.ciphertext, orderedEquals([1, 2, 3]));
    relay.close();
  });
}
