import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:libsignal/libsignal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Public Signal key material exchanged through gost-relay.
///
/// Private keys must never be placed in this model or sent to the relay.
class SignalPreKey {
  const SignalPreKey({
    required this.id,
    required this.publicKey,
    this.signature,
  });

  final int id;
  final String publicKey;
  final String? signature;

  Map<String, dynamic> toJson() => {
        'id': id,
        'publicKey': publicKey,
        if (signature != null) 'signature': signature,
      };

  factory SignalPreKey.fromJson(Map<String, dynamic> json,
          {bool signed = false}) =>
      SignalPreKey(
        id: json['id'] as int,
        publicKey: json['publicKey'] as String,
        signature: signed ? json['signature'] as String : null,
      );
}

/// The public portion of a device's Signal pre-key bundle.
class SignalPublicBundle {
  const SignalPublicBundle({
    required this.registrationId,
    required this.identityKey,
    required this.signedPreKey,
    required this.kyberPreKey,
    required this.oneTimePreKeys,
  });

  final int registrationId;
  final String identityKey;
  final SignalPreKey signedPreKey;
  final SignalPreKey kyberPreKey;
  final List<SignalPreKey> oneTimePreKeys;

  Map<String, dynamic> toJson() => {
        'registrationId': registrationId,
        'identityKey': identityKey,
        'signedPreKey': signedPreKey.toJson(),
        'kyberPreKey': kyberPreKey.toJson(),
        'oneTimePreKeys': oneTimePreKeys.map((key) => key.toJson()).toList(),
      };
}

/// Typed wire representation of an encrypted Signal Protocol message.
///
/// Construct outbound values from the result of [SessionCipher.encrypt].
/// Raw strings cannot be passed to the relay API. This wrapper rejects
/// libsignal's explicit plaintext-content message type. It cannot prove that
/// callers did not manually construct a [CiphertextMessage] with arbitrary
/// bytes, so encryption must still happen in the trusted Signal service.
class RelayCiphertext {
  const RelayCiphertext._(this.message);

  static const _prefix = 'gost-signal-v1';

  final CiphertextMessage message;

  factory RelayCiphertext.fromSignalMessage(CiphertextMessage message) {
    if (!_isEncryptedType(message.type) || message.ciphertext.isEmpty) {
      throw const GostRelayException(
        'Reläet accepterar endast krypterade Signal-meddelanden.',
      );
    }
    return RelayCiphertext._(message);
  }

  factory RelayCiphertext.fromWire(String value) {
    final parts = value.split(':');
    if (parts.length != 3 || parts[0] != _prefix) {
      throw const GostRelayException('Ogiltigt Signal-meddelandeformat.');
    }

    final typeValue = int.tryParse(parts[1]);
    if (typeValue == null) {
      throw const GostRelayException('Ogiltig Signal-meddelandetyp.');
    }

    late final CiphertextMessageType type;
    late final Uint8List bytes;
    try {
      type = CiphertextMessageType.fromValue(typeValue);
      if (!_isEncryptedType(type)) {
        throw const GostRelayException(
          'Okrypterade meddelanden accepteras inte.',
        );
      }
      bytes = base64Url.decode(base64Url.normalize(parts[2]));
    } on GostRelayException {
      rethrow;
    } catch (_) {
      throw const GostRelayException('Ogiltig Signal-ciphertext.');
    }

    if (bytes.isEmpty) {
      throw const GostRelayException('Signal-ciphertext får inte vara tom.');
    }
    return RelayCiphertext._(
      CiphertextMessage(type: type, ciphertext: bytes),
    );
  }

  static bool _isEncryptedType(CiphertextMessageType type) =>
      type == CiphertextMessageType.signal ||
      type == CiphertextMessageType.preKey ||
      type == CiphertextMessageType.senderKey;

  String toWire() =>
      '$_prefix:${message.type.value}:${base64Url.encode(message.ciphertext).replaceAll('=', '')}';
}

/// A remote device bundle returned by gost-relay.
///
/// The relay atomically claims at most one one-time pre-key per request.
class RemoteSignalBundle {
  const RemoteSignalBundle({
    required this.registrationId,
    required this.identityKey,
    required this.signedPreKey,
    required this.kyberPreKey,
    this.oneTimePreKey,
  });

  final int registrationId;
  final String identityKey;
  final SignalPreKey signedPreKey;
  final SignalPreKey kyberPreKey;
  final SignalPreKey? oneTimePreKey;

  factory RemoteSignalBundle.fromJson(Map<String, dynamic> json) =>
      RemoteSignalBundle(
        registrationId: json['registrationId'] as int,
        identityKey: json['identityKey'] as String,
        signedPreKey: SignalPreKey.fromJson(
          Map<String, dynamic>.from(json['signedPreKey'] as Map),
          signed: true,
        ),
        kyberPreKey: SignalPreKey.fromJson(
          Map<String, dynamic>.from(json['kyberPreKey'] as Map),
          signed: true,
        ),
        oneTimePreKey: json['oneTimePreKey'] == null
            ? null
            : SignalPreKey.fromJson(
                Map<String, dynamic>.from(json['oneTimePreKey'] as Map),
              ),
      );
}

/// An encrypted envelope waiting in the authenticated user's relay inbox.
///
/// [ciphertext] must be produced by an established Signal session. This
/// transport class deliberately has no plaintext send method.
class RelayEnvelope {
  const RelayEnvelope({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.ciphertext,
    required this.createdAt,
  });

  final String id;
  final String senderId;
  final String recipientId;
  final RelayCiphertext ciphertext;
  final DateTime createdAt;

  factory RelayEnvelope.fromJson(Map<String, dynamic> json) =>
      RelayEnvelope(
        id: json['id'] as String,
        senderId: json['sender_id'] as String,
        recipientId: json['recipient_id'] as String,
        ciphertext: RelayCiphertext.fromWire(json['ciphertext'] as String),
        createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
      );
}

/// Authenticated HTTP transport for the existing gost-relay Edge Function.
///
/// This is a ciphertext-only transport layer; it does not implement Signal
/// session creation, encryption, decryption, or private-key storage.
class GostRelayService {
  GostRelayService(
    this._client, {
    required String supabaseUrl,
    required String publishableKey,
    http.Client? httpClient,
  })  : _supabaseUrl = supabaseUrl,
        _publishableKey = publishableKey,
        _httpClient = httpClient ?? http.Client();

  final SupabaseClient _client;
  final String _supabaseUrl;
  final String _publishableKey;
  final http.Client _httpClient;

  void _requireAuthenticated() {
    if (_client.auth.currentUser == null ||
        _client.auth.currentSession == null) {
      throw const GostRelayException(
        'Du måste vara inloggad för att använda reläet.',
      );
    }
  }

  Future<void> publishBundle(SignalPublicBundle bundle) async {
    _requireAuthenticated();
    await _invoke(
      '/v1/devices/me/bundle',
      method: 'PUT',
      body: {'bundle': bundle.toJson()},
    );
  }

  Future<RemoteSignalBundle> fetchBundle(
    String targetUserId, {
    bool claimOneTimePreKey = true,
  }) async {
    _requireAuthenticated();
    final data = await _invoke(
      '/v1/devices/$targetUserId/bundle',
      method: 'GET',
      queryParameters: {'claim_prekey': claimOneTimePreKey.toString()},
    );
    return RemoteSignalBundle.fromJson(data);
  }

  Future<List<RelayEnvelope>> fetchInbox({int limit = 50}) async {
    _requireAuthenticated();
    final userId = _client.auth.currentUser!.id;
    if (limit < 1 || limit > 100) {
      throw const GostRelayException('Inkorgens gräns måste vara mellan 1 och 100.');
    }
    final data = await _invoke(
      '/v1/messages/inbox',
      method: 'GET',
      queryParameters: {'recipient_id': userId, 'limit': limit.toString()},
    );
    final rows = data['messages'];
    if (rows is! List) {
      throw const GostRelayException('Reläet returnerade en ogiltig inkorg.');
    }
    return rows
        .map((row) => RelayEnvelope.fromJson(
              Map<String, dynamic>.from(row as Map),
            ))
        .toList(growable: false);
  }

  Future<void> sendCiphertext({
    required String id,
    required String recipientId,
    required RelayCiphertext ciphertext,
    required DateTime createdAt,
  }) async {
    _requireAuthenticated();
    if (ciphertext.isEmpty) {
      throw const GostRelayException('Det krypterade meddelandet är tomt.');
    }
    await _invoke(
      '/v1/messages',
      method: 'POST',
      body: {
        'id': id,
        'recipient_id': recipientId,
        'ciphertext': ciphertext.toWire(),
        'created_at': createdAt.toUtc().toIso8601String(),
      },
    );
  }

  Future<void> acknowledge(String messageId) async {
    _requireAuthenticated();
    await _invoke(
      '/v1/messages/$messageId',
      method: 'DELETE',
    );
  }

  Future<Map<String, dynamic>> _invoke(
    String path, {
    required String method,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
  }) async {
    final session = _client.auth.currentSession;
    if (session == null) {
      throw const GostRelayException(
        'Du måste vara inloggad för att använda reläet.',
      );
    }
    try {
      final base = Uri.parse(_supabaseUrl);
      final uri = base.replace(
        path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/functions/v1/gost-relay$path',
        queryParameters: queryParameters,
      );
      final request = http.Request(method, uri)
        ..headers.addAll({
          'apikey': _publishableKey,
          'authorization': 'Bearer ${session.accessToken}',
          'content-type': 'application/json',
          'accept': 'application/json',
        });
      if (body != null) request.body = jsonEncode(body);
      final streamed = await _httpClient.send(request);
      final response = await http.Response.fromStream(streamed);
      dynamic decoded;
      if (response.body.isNotEmpty) {
        try {
          decoded = jsonDecode(response.body);
        } on FormatException {
          throw const GostRelayException('Reläet returnerade ett ogiltigt svar.');
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (decoded is Map && decoded['error'] is String) {
          throw GostRelayException(decoded['error'] as String);
        }
        throw const GostRelayException('Reläbegäran misslyckades.');
      }
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      if (decoded == null) return <String, dynamic>{};
      throw const GostRelayException('Reläet returnerade ett oväntat svar.');
    } on GostRelayException {
      rethrow;
    } catch (_) {
      throw const GostRelayException(
        'Kunde inte nå reläet. Kontrollera anslutningen och försök igen.',
      );
    }
  }
}

class GostRelayException implements Exception {
  const GostRelayException(this.message);

  final String message;

  @override
  String toString() => message;
}
