import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:libsignal/libsignal.dart';

import 'signal_identity_transparency.dart';

class SignalDirectoryClient {
  SignalDirectoryClient({required this.baseUri, required this.accessToken, String? apiKey, http.Client? client})
      : _apiKey = apiKey ?? '', _client = client ?? http.Client() {
    if (baseUri.scheme != 'https' && baseUri.host != 'localhost' && baseUri.host != '127.0.0.1') {
      throw ArgumentError('Gost directory requires HTTPS.');
    }
    if (accessToken.isEmpty) throw ArgumentError('An access token is required.');
  }

  final Uri baseUri;
  final String accessToken;
  final String _apiKey;
  final http.Client _client;

  Map<String, String> get _headers => {
    'authorization': 'Bearer $accessToken',
    if (_apiKey.isNotEmpty) 'apikey': _apiKey,
    'content-type': 'application/json',
    'accept': 'application/json',
  };

  Future<void> publish(Map<String, dynamic> publicBundle) async {
    final response = await _client.put(
      (baseUri.path.endsWith('/') ? baseUri : baseUri.replace(path: '${baseUri.path}/')).resolve('v1/devices/me/bundle'),
      headers: _headers,
      body: jsonEncode({'bundle': publicBundle}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Surface the relay's small, non-secret validation message so a rejected
      // bundle can be diagnosed without logging any key material.
      var detail = '';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['error'] is String) {
          detail = (decoded['error'] as String).trim();
        }
      } catch (_) {
        // Keep the stable status-only message for non-JSON gateway responses.
      }
      final suffix = detail.isEmpty ? '' : ': $detail';
      throw SignalDirectoryException(
        'Kunde inte publicera publika nycklar (${response.statusCode})$suffix.',
      );
    }
  }

  Future<PreKeyBundle> fetchBundle(String userId, {bool claimPreKey = true}) async {
    if (userId.trim().isEmpty) throw ArgumentError('User ID is required.');
    final response = await _client.get(
      (baseUri.path.endsWith('/') ? baseUri : baseUri.replace(path: '${baseUri.path}/')).resolve('v1/devices/${Uri.encodeComponent(userId)}/bundle').replace(
        queryParameters: {'claim_prekey': claimPreKey.toString()},
      ),
      headers: _headers,
    );
    if (response.statusCode == 404) {
      throw const SignalDirectoryException('Kontot har inte registrerat några Signal-nycklar ännu.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SignalDirectoryException('Kunde inte hämta kontaktens nycklar (${response.statusCode}).');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) throw const FormatException('Ogiltigt nyckelpaket.');
    final signed = Map<String, dynamic>.from(decoded['signedPreKey'] as Map);
    final kyber = Map<String, dynamic>.from(decoded['kyberPreKey'] as Map);
    final oneTime = decoded['oneTimePreKey'];
    final oneTimeMap = oneTime == null ? null : Map<String, dynamic>.from(oneTime as Map);
    return PreKeyBundle(
      registrationId: decoded['registrationId'] as int,
      deviceId: 1,
      preKeyId: oneTimeMap?['id'] as int?,
      preKeyPublic: oneTimeMap == null ? null : base64Decode(oneTimeMap['publicKey'] as String),
      signedPreKeyId: signed['id'] as int,
      signedPreKeyPublic: base64Decode(signed['publicKey'] as String),
      signedPreKeySignature: base64Decode(signed['signature'] as String),
      identityKey: base64Decode(decoded['identityKey'] as String),
      kyberPreKeyId: kyber['id'] as int,
      kyberPreKeyPublic: base64Decode(kyber['publicKey'] as String),
      kyberPreKeySignature: base64Decode(kyber['signature'] as String),
    );
  }

  Future<List<SignalIdentityHistoryEntry>> fetchIdentityHistory(
    String userId,
  ) async {
    if (userId.trim().isEmpty) throw ArgumentError('User ID is required.');
    final response = await _client.get(
      (baseUri.path.endsWith('/') ? baseUri : baseUri.replace(path: '${baseUri.path}/'))
          .resolve('v1/devices/${Uri.encodeComponent(userId)}/identity-history'),
      headers: _headers,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SignalDirectoryException(
        'Kunde inte hämta kontaktens nyckelhistorik (${response.statusCode}).',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> || decoded['entries'] is! List) {
      throw const FormatException('Ogiltig Signal-nyckelhistorik.');
    }
    final items = decoded['entries'] as List;
    if (items.length >= 1000) {
      throw const FormatException('Signal-nyckelhistoriken överskrider verifieringsgränsen.');
    }
    return items
        .map((item) => SignalIdentityHistoryEntry.fromJson(
              Map<String, dynamic>.from(item as Map),
            ))
        .toList(growable: false);
  }

  void close() => _client.close();
}

class SignalDirectoryException implements Exception {
  const SignalDirectoryException(this.message);
  final String message;
  @override
  String toString() => message;
}
