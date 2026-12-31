import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal/libsignal.dart';
import 'package:gost/security/signal_messaging_service.dart';

void main() {
  test('Signal envelope round-trips pre-key ciphertext', () {
    final message = CiphertextMessage(
      type: CiphertextMessageType.preKey,
      ciphertext: Uint8List.fromList([1, 2, 3, 250]),
    );

    final encoded = SignalMessagingService.encodeEnvelope(message);
    final decoded = SignalMessagingService.decodeEnvelope(encoded);

    expect(decoded.type, CiphertextMessageType.preKey);
    expect(decoded.ciphertext, orderedEquals([1, 2, 3, 250]));
  });

  test('Signal envelope round-trips regular ciphertext', () {
    final message = CiphertextMessage(
      type: CiphertextMessageType.signal,
      ciphertext: Uint8List.fromList(utf8.encode('opaque')),
    );

    final decoded = SignalMessagingService.decodeEnvelope(
      SignalMessagingService.encodeEnvelope(message),
    );

    expect(decoded.type, CiphertextMessageType.signal);
    expect(utf8.decode(decoded.ciphertext), 'opaque');
  });

  test('Signal envelope rejects malformed and non-message types', () {
    expect(
      () => SignalMessagingService.decodeEnvelope('not-json'),
      throwsFormatException,
    );
    expect(
      () => SignalMessagingService.decodeEnvelope(
        '{"version":1,"type":8,"ciphertext":"AQ=="}',
      ),
      throwsFormatException,
    );
  });
}
