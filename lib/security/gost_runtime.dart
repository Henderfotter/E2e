import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/transport/ciphertext_envelope.dart';
import '../features/transport/ciphertext_relay.dart';
import 'secure_signal_stores.dart';
import 'signal_directory_client.dart';
import 'signal_identity_vault.dart';
import 'signal_messaging_service.dart';
import 'signal_prekey_manager.dart';

class GostRuntime {
  GostRuntime._();
  static final GostRuntime instance = GostRuntime._();

  static const relayUrl = String.fromEnvironment('GOST_RELAY_URL');
  final SignalIdentityVault identityVault = SignalIdentityVault();
  final SignalPreKeyManager preKeyManager = SignalPreKeyManager();
  late final SecureSignalStores stores = SecureSignalStores(identityVault: identityVault);
  final SecureConversationStore conversations = SecureConversationStore();
  SignalMessagingService? _messaging;
  String? _userId;

  bool get isConfigured => relayUrl.isNotEmpty;

  Future<void> initialize() async {
    await identityVault.initialize();
    await preKeyManager.initialize(identityVault: identityVault);
  }

  Future<void> activate(String userId) async {
    if (!isConfigured) throw StateError('GOST_RELAY_URL saknas i appbygget.');
    _userId = userId;
    _messaging = SignalMessagingService(
      localAddress: ProtocolAddress(name: userId, deviceId: 1),
      stores: stores,
    );
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) throw StateError('Du är inte inloggad.');
    final directory = SignalDirectoryClient(
      baseUri: Uri.parse(relayUrl),
      accessToken: session.accessToken,
    );
    try {
      await directory.publish(preKeyManager.publicBundle);
    } finally {
      directory.close();
    }
  }

  String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0,8)}-${hex.substring(8,12)}-${hex.substring(12,16)}-${hex.substring(16,20)}-${hex.substring(20)}';
  }

  Future<void> send(String recipientUserId, String plaintext) async {
    final userId = _userId;
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || messaging == null || session == null) {
      throw StateError('Gost är inte ansluten. Logga in igen.');
    }
    if (recipientUserId == userId) throw ArgumentError('Du kan inte skicka till dig själv.');
    final remote = ProtocolAddress(name: recipientUserId, deviceId: 1);
    if (!await stores.containsSession(remote)) {
      final directory = SignalDirectoryClient(
        baseUri: Uri.parse(relayUrl),
        accessToken: session.accessToken,
      );
      try {
        final bundle = await directory.fetchBundle(recipientUserId);
        await messaging.establishSession(remote, bundle);
      } finally {
        directory.close();
      }
    }
    final encodedCiphertext = await messaging.encrypt(remote, plaintext);
    final envelope = CiphertextEnvelope(
      id: _newUuid(),
      senderId: userId,
      recipientId: recipientUserId,
      ciphertext: Uint8List.fromList(utf8.encode(encodedCiphertext)),
      createdAt: DateTime.now().toUtc(),
    );
    final relay = CiphertextRelay(
      baseUri: Uri.parse(relayUrl),
      accessToken: session.accessToken,
    );
    try {
      await relay.enqueue(envelope);
    } finally {
      relay.close();
    }
    await conversations.append(recipientUserId, {
      'id': envelope.id,
      'text': plaintext,
      'createdAt': envelope.createdAt.millisecondsSinceEpoch,
      'isMine': true,
      'verified': false,
    });
  }

  Future<List<Map<String, dynamic>>> messages(String contactId) =>
      conversations.messages(contactId);

  Future<List<Map<String, dynamic>>> receive() async {
    final userId = _userId;
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || messaging == null || session == null) return const [];
    final relay = CiphertextRelay(baseUri: Uri.parse(relayUrl), accessToken: session.accessToken);
    try {
      final envelopes = await relay.fetchInbox(userId);
      final received = <Map<String, dynamic>>[];
      for (final envelope in envelopes) {
        if (await conversations.containsMessage(envelope.senderId, envelope.id)) continue;
        try {
          final remote = ProtocolAddress(name: envelope.senderId, deviceId: 1);
          final encoded = utf8.decode(envelope.ciphertext, allowMalformed: false);
          final plaintext = await messaging.decrypt(remote, encoded);
          final item = {
            'id': envelope.id,
            'text': plaintext,
            'createdAt': envelope.createdAt.millisecondsSinceEpoch,
            'isMine': false,
            'verified': false,
          };
          await conversations.append(envelope.senderId, item);
          received.add(item);
        } catch (_) {
          // Un-decryptable data is never displayed as plaintext.
          continue;
        }
      }
      return received;
    } finally {
      relay.close();
    }
  }
}

class SecureConversationStore {
  SecureConversationStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  String _key(String contactId) => 'gost.conversation.secure.v1.${base64Url.encode(utf8.encode(contactId))}';

  Future<List<Map<String, dynamic>>> messages(String contactId) async {
    final raw = await _storage.read(key: _key(contactId));
    if (raw == null) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<bool> containsMessage(String contactId, String messageId) async {
    final items = await messages(contactId);
    return items.any((item) => item['id'] == messageId);
  }

  Future<void> append(String contactId, Map<String, dynamic> message) async {
    final items = await messages(contactId);
    if (items.any((item) => item['id'] == message['id'])) return;
    items.add(message);
    await _storage.write(key: _key(contactId), value: jsonEncode(items));
  }
}
