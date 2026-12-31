import 'dart:convert';
import 'package:http/http.dart' as http;
import 'ciphertext_envelope.dart';

/// Adapter for an untrusted mailbox. The API accepts ciphertext bytes only.
/// POST /v1/messages; GET /v1/messages/inbox?recipient_id=`authenticated-user-id`.
class CiphertextRelay {
  CiphertextRelay({required Uri baseUri, required String accessToken, String? apiKey, http.Client? client})
      : _baseUri = baseUri.path.endsWith('/') ? baseUri : baseUri.replace(path: '${baseUri.path}/'), _accessToken = accessToken, _apiKey = apiKey ?? '', _client = client ?? http.Client() {
    if (baseUri.scheme != 'https' && baseUri.host != 'localhost' && baseUri.host != '127.0.0.1') {
      throw ArgumentError('Ciphertext relay must use HTTPS.');
    }
    if (accessToken.trim().isEmpty) throw ArgumentError('An authenticated access token is required.');
  }

  final Uri _baseUri;
  final String _accessToken;
  final String _apiKey;
  final http.Client _client;
  Map<String, String> get _headers => {
    'authorization': 'Bearer $_accessToken',
    if (_apiKey.isNotEmpty) 'apikey': _apiKey,
    'content-type': 'application/json',
    'accept': 'application/json',
  };

  Future<void> enqueue(CiphertextEnvelope envelope) async {
    final result = await _client.post(_baseUri.resolve('v1/messages'),
      headers: _headers, body: jsonEncode(envelope.toJson()));
    if (result.statusCode < 200 || result.statusCode >= 300) {
      throw RelayException('Relay rejected message (${result.statusCode}).');
    }
  }

  Future<void> acknowledge(String messageId) async {
    final response = await _client.delete(
      _baseUri.resolve('v1/messages/${Uri.encodeComponent(messageId)}'),
      headers: _headers,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RelayException('Relay could not acknowledge message (${response.statusCode}).');
    }
  }

  Future<List<CiphertextEnvelope>> fetchInbox(String recipientDeviceId) async {
    if (recipientDeviceId.trim().isEmpty) throw ArgumentError('Recipient device ID cannot be empty.');
    final uri = _baseUri.resolve('v1/messages/inbox').replace(
      queryParameters: {'recipient_id': recipientDeviceId});
    final result = await _client.get(uri, headers: _headers);
    if (result.statusCode < 200 || result.statusCode >= 300) {
      throw RelayException('Relay inbox request failed (${result.statusCode}).');
    }
    final decoded = jsonDecode(result.body);
    // The relay API returns { "messages": [...] }; accept a bare list too
    // for compatibility with early development servers.
    final items = decoded is Map<String, dynamic> ? decoded['messages'] : decoded;
    if (items is! List) {
      throw const FormatException('Relay inbox response must contain a messages array.');
    }
    return items
        .map((item) => CiphertextEnvelope.fromJson(Map<String, dynamic>.from(item as Map)))
        .toList(growable: false);
  }

  void close() => _client.close();
}

class RelayException implements Exception {
  const RelayException(this.message);
  final String message;
  @override
  String toString() => 'RelayException: $message';
}
