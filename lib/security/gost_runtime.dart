import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../app_config.dart';
import 'package:libsignal/libsignal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/transport/ciphertext_envelope.dart';
import '../features/transport/ciphertext_relay.dart';
import 'secure_signal_stores.dart';
import 'gost_key_value_store.dart';
import 'signal_directory_client.dart';
import 'signal_identity_vault.dart';
import 'signal_messaging_service.dart';
import 'signal_prekey_manager.dart';

class GostRuntime {
  GostRuntime._();
  static final GostRuntime instance = GostRuntime._();

  static const relayUrl = String.fromEnvironment('GOST_RELAY_URL', defaultValue: GostAppConfig.relayUrl);
  SignalIdentityVault? _identityVault;
  SignalPreKeyManager? _preKeyManager;
  SecureSignalStores? _stores;
  SecureConversationStore? _conversations;
  GostKeyValueStore? _storage;
  SignalIdentityVault get identityVault =>
      _identityVault ?? (throw StateError('Profile storage is not initialized.'));
  SignalPreKeyManager get preKeyManager =>
      _preKeyManager ?? (throw StateError('Profile storage is not initialized.'));
  SecureSignalStores get stores =>
      _stores ?? (throw StateError('Profile storage is not initialized.'));
  SecureConversationStore get conversations =>
      _conversations ?? (throw StateError('Profile storage is not initialized.'));
  SignalMessagingService? _messaging;
  String? _userId;
  bool _directoryReady = false;
  bool get isDirectoryReady => _directoryReady;
  final Map<String, PeerVerificationProposal> _proposals = {};

  bool get isConfigured => relayUrl.isNotEmpty;

  Future<void> initialize({required GostKeyValueStore storage}) async {
    if (_identityVault?.isReady == true && identical(_storage, storage)) return;
    if (_identityVault != null) deactivate(disposeStorage: false);
    _storage = storage;
    _identityVault = SignalIdentityVault(keyValueStore: storage);
    _preKeyManager = SignalPreKeyManager(keyValueStore: storage);
    _stores = SecureSignalStores(
      identityVault: identityVault,
      keyValueStore: storage,
    );
    _conversations = SecureConversationStore(keyValueStore: storage);
    try {
      await identityVault.initialize();
      await preKeyManager.initialize(identityVault: identityVault);
    } catch (_) {
      deactivate(disposeStorage: false);
      rethrow;
    }
  }

  Future<void> rotateRestoredPreKeys() async {
    await preKeyManager.rotateAfterRestore(identityVault: identityVault);
  }

  /// Drop in-memory Signal identity material and pending proposals when the
  /// local duress gate locks. Persistent encrypted records remain on disk.
  void deactivate({bool disposeStorage = true}) {
    for (final proposal in _proposals.values) {
      proposal.dispose();
    }
    _proposals.clear();
    _messaging = null;
    _userId = null;
    _directoryReady = false;
    _identityVault?.dispose();
    _identityVault = null;
    _preKeyManager = null;
    _stores = null;
    _conversations = null;
    if (disposeStorage) {
      _storage?.dispose();
      _storage = null;
    }
  }

  Future<void> activate(String userId) async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) throw StateError('Du är inte inloggad.');
    _userId = userId;
    _messaging = SignalMessagingService(
      localAddress: ProtocolAddress(name: userId, deviceId: 1),
      stores: stores,
    );
    // Local vault and Signal identity readiness must not depend on network
    // availability. Publish the public bundle lazily/retry before directory use.
    _directoryReady = false;
    try {
      await ensureDirectoryReady();
    } catch (_) {
      // Keep local profile usable; directory-dependent actions retry and surface
      // their own actionable error instead of blocking PIN unlock.
    }
  }

  Future<void> ensureDirectoryReady() async {
    if (_directoryReady) return;
    if (!isConfigured) throw StateError('GOST_RELAY_URL saknas i appbygget.');
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) throw StateError('Du är inte inloggad.');
    final directory = _directory(session.accessToken);
    try {
      await directory.publish(preKeyManager.publicBundle);
      _directoryReady = true;
    } finally {
      directory.close();
    }
  }

  SignalDirectoryClient _directory(String token) => SignalDirectoryClient(
    baseUri: Uri.parse(relayUrl),
    accessToken: token,
    apiKey: GostAppConfig.supabasePublishableKey,
  );

  String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0,8)}-${hex.substring(8,12)}-${hex.substring(12,16)}-${hex.substring(16,20)}-${hex.substring(20)}';
  }

  Future<PeerVerificationProposal> preparePeer(String peerId, {bool claimPreKey = true}) async {
    final userId = _userId;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || session == null) throw StateError('Du är inte inloggad.');
    await ensureDirectoryReady();
    final remote = ProtocolAddress(name: peerId, deviceId: 1);
    final existing = await stores.getIdentity(remote);
    final directory = _directory(session.accessToken);
    PreKeyBundle? bundle;
    PublicKey? identity;
    try {
      bundle = await directory.fetchBundle(peerId, claimPreKey: claimPreKey);
      identity = PublicKey.deserialize(bytes: bundle.identityKey());
      if (existing != null && base64Encode(existing.serialize()) != base64Encode(identity.serialize())) {
        throw StateError('Kontaktens Signal-identitet har ändrats. Skicka inte meddelanden förrän nyckeln har verifierats och återställts säkert.');
      }
      final fingerprint = Fingerprint(
        iterations: 5200,
        version: 2,
        localIdentifier: utf8.encode(userId),
        localPublicKey: identityVault.publicIdentityKey,
        remoteIdentifier: utf8.encode(peerId),
        remotePublicKey: bundle.identityKey(),
      );
      try {
        final proposal = PeerVerificationProposal(
          peerId: peerId,
          bundle: bundle,
          safetyNumber: fingerprint.displayString(),
        );
        final previousProposal = _proposals.remove(peerId);
        previousProposal?.dispose();
        _proposals[peerId] = proposal;
        return proposal;
      } finally {
        fingerprint.dispose();
      }
    } catch (_) {
      bundle?.dispose();
      rethrow;
    } finally {
      identity?.dispose();
      existing?.dispose();
      directory.close();
    }
  }

  Future<bool> isPeerVerified(String peerId) async =>
      await stores.getIdentity(ProtocolAddress(name: peerId, deviceId: 1)) != null;

  Future<void> confirmOutgoing(PeerVerificationProposal proposal) async {
    final messaging = _messaging;
    if (messaging == null) throw StateError('Gost är inte ansluten.');
    final remote = ProtocolAddress(name: proposal.peerId, deviceId: 1);
    final identity = PublicKey.deserialize(bytes: proposal.bundle.identityKey());
    await stores.saveIdentity(remote, identity);
    identity.dispose();
    await messaging.establishSession(remote, proposal.bundle);
    _proposals.remove(proposal.peerId);
    proposal.dispose();
  }

  Future<void> approveIncoming(PeerVerificationProposal proposal) async {
    final remote = ProtocolAddress(name: proposal.peerId, deviceId: 1);
    final identity = PublicKey.deserialize(bytes: proposal.bundle.identityKey());
    await stores.saveIdentity(remote, identity);
    identity.dispose();
    _proposals.remove(proposal.peerId);
    proposal.dispose();
  }

  void discardProposal(PeerVerificationProposal proposal) {
    _proposals.remove(proposal.peerId);
    proposal.dispose();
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
      final identity = await stores.getIdentity(remote);
      if (identity == null) {
        final proposal = await preparePeer(recipientUserId);
        throw PeerVerificationRequired(proposal);
      }
      final directory = _directory(session.accessToken);
      PreKeyBundle? bundle;
      try {
        bundle = await directory.fetchBundle(recipientUserId);
        final current = PublicKey.deserialize(bytes: bundle.identityKey());
        late final bool matches;
        try {
          matches = base64Encode(identity.serialize()) == base64Encode(current.serialize());
        } finally {
          current.dispose();
        }
        if (!matches) {
          throw StateError('Kontaktens Signal-identitet har ändrats. Ny verifiering krävs.');
        }
        await messaging.establishSession(remote, bundle);
      } finally {
        bundle?.dispose();
        identity.dispose();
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
      apiKey: GostAppConfig.supabasePublishableKey,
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
      'verified': true,
    });
  }

  Future<List<PeerVerificationProposal>> receive() async {
    final userId = _userId;
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || messaging == null || session == null) return const [];
    final relay = CiphertextRelay(baseUri: Uri.parse(relayUrl), accessToken: session.accessToken, apiKey: GostAppConfig.supabasePublishableKey);
    final pending = <PeerVerificationProposal>[];
    try {
      final envelopes = await relay.fetchInbox(userId);
      final pendingIds = <String>{};
      for (final envelope in envelopes) {
        if (await conversations.containsMessage(envelope.senderId, envelope.id)) {
          // A previous attempt may have persisted the plaintext but failed
          // before acknowledging the relay. Retry the acknowledgement.
          await relay.acknowledge(envelope.id);
          continue;
        }
        final remote = ProtocolAddress(name: envelope.senderId, deviceId: 1);
        final hasSession = await stores.containsSession(remote);
        var hasIdentity = false;
        if (!hasSession) {
          final knownIdentity = await stores.getIdentity(remote);
          hasIdentity = knownIdentity != null;
          knownIdentity?.dispose();
        }
        if (!hasSession && !hasIdentity) {
          final existingProposal = _proposals[envelope.senderId];
          if (existingProposal != null) {
            if (pendingIds.add(envelope.senderId)) pending.add(existingProposal);
          } else {
            try {
              final proposal = await preparePeer(envelope.senderId, claimPreKey: false);
              if (pendingIds.add(envelope.senderId)) pending.add(proposal);
            } catch (_) {
              // No identity is trusted or plaintext shown if lookup fails.
            }
          }
          continue;
        }
        try {
          final encoded = utf8.decode(envelope.ciphertext, allowMalformed: false);
          final plaintext = await messaging.decrypt(remote, encoded);
          await conversations.append(envelope.senderId, {
            'id': envelope.id,
            'text': plaintext,
            'createdAt': envelope.createdAt.millisecondsSinceEpoch,
            'isMine': false,
            'verified': true,
          });
          await relay.acknowledge(envelope.id);
        } catch (_) {
          // Un-decryptable data is never displayed as plaintext.
          continue;
        }
      }
      return pending;
    } finally {
      relay.close();
    }
  }

  Future<List<Map<String, dynamic>>> messages(String contactId) =>
      conversations.messages(contactId);
}

class PeerVerificationProposal {
  PeerVerificationProposal({
    required this.peerId,
    required this.bundle,
    required this.safetyNumber,
  });
  final String peerId;
  final PreKeyBundle bundle;
  final String safetyNumber;
  void dispose() => bundle.dispose();
}

class PeerVerificationRequired implements Exception {
  const PeerVerificationRequired(this.proposal);
  final PeerVerificationProposal proposal;
  @override
  String toString() => 'Kontaktens säkerhetsnummer måste verifieras först.';
}

class SecureConversationStore {
  SecureConversationStore({
    FlutterSecureStorage? storage,
    GostKeyValueStore? keyValueStore,
  }) : _storage = keyValueStore ?? FlutterGostKeyValueStore(storage: storage);
  final GostKeyValueStore _storage;
  final Map<String, Future<void>> _appendTails = {};

  String _key(String contactId) => 'gost.conversation.secure.v1.${base64Url.encode(utf8.encode(contactId))}';

  Future<T> _serializedAppend<T>(
    String contactId,
    Future<T> Function() action,
  ) async {
    final previous = _appendTails[contactId] ?? Future<void>.value();
    final done = Completer<void>();
    _appendTails[contactId] = done.future;
    await previous;
    try {
      return await action();
    } finally {
      done.complete();
      if (identical(_appendTails[contactId], done.future)) {
        _appendTails.remove(contactId);
      }
    }
  }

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

  Future<void> append(String contactId, Map<String, dynamic> message) =>
      _serializedAppend(contactId, () async {
        final items = await messages(contactId);
        if (items.any((item) => item['id'] == message['id'])) return;
        items.add(Map<String, dynamic>.from(message));
        await _storage.write(key: _key(contactId), value: jsonEncode(items));
      });
}
