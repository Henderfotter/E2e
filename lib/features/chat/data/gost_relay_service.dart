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
  final String ciphertext;
  final DateTime createdAt;

  factory RelayEnvelope.fromJson(Map<String, dynamic> json) =>
      RelayEnvelope(
        id: json['id'] as String,
        senderId: json['sender_id'] as String,
        recipientId: json['recipient_id'] as String,
        ciphertext: json['ciphertext'] as String,
        createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
      );
}

/// Authenticated HTTP transport for the existing gost-relay Edge Function.
///
/// This is a ciphertext-only transport layer; it does not implement Signal
/// session creation, encryption, decryption, or private-key storage.
class GostRelayService {
  GostRelayService(this._client);

  final SupabaseClient _client;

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
      method: HttpMethod.put,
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
      method: HttpMethod.get,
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
      method: HttpMethod.get,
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
    required String ciphertext,
    required DateTime createdAt,
  }) async {
    _requireAuthenticated();
    if (ciphertext.isEmpty) {
      throw const GostRelayException('Det krypterade meddelandet är tomt.');
    }
    await _invoke(
      '/v1/messages',
      method: HttpMethod.post,
      body: {
        'id': id,
        'recipient_id': recipientId,
        'ciphertext': ciphertext,
        'created_at': createdAt.toUtc().toIso8601String(),
      },
    );
  }

  Future<void> acknowledge(String messageId) async {
    _requireAuthenticated();
    await _invoke(
      '/v1/messages/$messageId',
      method: HttpMethod.delete,
    );
  }

  Future<Map<String, dynamic>> _invoke(
    String path, {
    required HttpMethod method,
    Map<String, dynamic>? body,
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      final response = await _client.functions.invoke(
        'gost-relay$path',
        method: method,
        body: body,
        queryParameters: queryParameters,
      );
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      if (data == null) return <String, dynamic>{};
      throw const GostRelayException('Reläet returnerade ett oväntat svar.');
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw GostRelayException(details['error'] as String);
      }
      throw const GostRelayException('Reläbegäran misslyckades.');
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
