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
import 'signal_identity_transparency.dart';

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

  Future<void> _verifyPeerIdentityHistory(
    SignalDirectoryClient directory,
    String peerId,
    List<int> currentIdentityKey,
  ) async {
    final storage = _storage;
    if (storage == null) throw StateError('Profile storage is not initialized.');
    final entries = await directory.fetchIdentityHistory(peerId);
    final checkpointKey =
        'gost.signal.identity-checkpoint.v1.${Uri.encodeComponent(peerId)}';
    final rawCheckpoint = await storage.read(key: checkpointKey);
    SignalIdentityCheckpoint? checkpoint;
    if (rawCheckpoint != null) {
      final decoded = jsonDecode(rawCheckpoint);
      if (decoded is! Map) {
        throw StateError('Den lokala nyckelkontrollpunkten är ogiltig.');
      }
      checkpoint = SignalIdentityCheckpoint.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    }
    final verified = await SignalIdentityTransparency.verify(
      userId: peerId,
      entries: entries,
      checkpoint: checkpoint,
    );
    if (entries.last.identityKey != base64Encode(currentIdentityKey)) {
      throw StateError(
        'Kontaktens publicerade identitet stämmer inte med dess verifierade nyckelhistorik.',
      );
    }
    await storage.write(
      key: checkpointKey,
      value: jsonEncode(verified.toJson()),
    );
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

  Future<PeerVerificationProposal> preparePeer(String peerId) async {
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
      bundle = await directory.fetchBundle(peerId, claimPreKey: false);
      await _verifyPeerIdentityHistory(directory, peerId, bundle.identityKey());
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

  Future<bool> isPeerVerified(String peerId) async {
    final identity = await stores.getIdentity(
      ProtocolAddress(name: peerId, deviceId: 1),
    );
    if (identity == null) return false;
    identity.dispose();
    return true;
  }

  Future<void> confirmOutgoing(PeerVerificationProposal proposal) async {
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (messaging == null || session == null) {
      throw StateError('Gost är inte ansluten.');
    }
    final remote = ProtocolAddress(name: proposal.peerId, deviceId: 1);

    // Re-fetch and compare before persisting the identity or consuming a
    // one-time pre-key. If the bundle changed while the dialog was open, do
    // not pin the stale identity that the user did not actually approve.
    final directory = _directory(session.accessToken);
    PreKeyBundle? preview;
    PreKeyBundle? bundle;
    PublicKey? identity;
    try {
      // First inspect the current identity without consuming a one-time key.
      preview = await directory.fetchBundle(proposal.peerId, claimPreKey: false);
      await _verifyPeerIdentityHistory(directory, proposal.peerId, preview.identityKey());
      if (base64Encode(preview.identityKey()) !=
          base64Encode(proposal.bundle.identityKey())) {
        throw StateError('Kontaktens Signal-identitet ändrades under verifieringen. Börja om med ett nytt säkerhetsnummer.');
      }

      // Only claim a one-time key after the current identity still matches the
      // fingerprint the user approved. Re-check the claimed bundle as well.
      bundle = await directory.fetchBundle(proposal.peerId, claimPreKey: true);
      await _verifyPeerIdentityHistory(directory, proposal.peerId, bundle.identityKey());
      if (base64Encode(bundle.identityKey()) !=
          base64Encode(proposal.bundle.identityKey())) {
        throw StateError('Kontaktens Signal-identitet ändrades under verifieringen. Börja om med ett nytt säkerhetsnummer.');
      }
      identity = PublicKey.deserialize(bytes: bundle.identityKey());
      await messaging.establishSession(
        remote,
        bundle,
        approvedIdentity: identity,
      );
    } finally {
      identity?.dispose();
      preview?.dispose();
      bundle?.dispose();
      directory.close();
      _proposals.remove(proposal.peerId);
      proposal.dispose();
    }
  }

  Future<void> approveIncoming(PeerVerificationProposal proposal) async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) throw StateError('Du är inte inloggad.');
    final remote = ProtocolAddress(name: proposal.peerId, deviceId: 1);
    final directory = _directory(session.accessToken);
    PreKeyBundle? currentBundle;
    PublicKey? identity;
    try {
      // The peer may have rotated keys while the approval dialog was open.
      // Re-check the identity without claiming a one-time pre-key.
      currentBundle = await directory.fetchBundle(
        proposal.peerId,
        claimPreKey: false,
      );
      await _verifyPeerIdentityHistory(directory, proposal.peerId, currentBundle.identityKey());
      if (base64Encode(currentBundle.identityKey()) !=
          base64Encode(proposal.bundle.identityKey())) {
        throw StateError('Kontaktens Signal-identitet ändrades under verifieringen. Börja om med ett nytt säkerhetsnummer.');
      }
      identity = PublicKey.deserialize(bytes: currentBundle.identityKey());
      await runGostTransaction(stores.storage, () async {
        await stores.saveIdentity(remote, identity!);
      });
    } finally {
      identity?.dispose();
      currentBundle?.dispose();
      directory.close();
      _proposals.remove(proposal.peerId);
      proposal.dispose();
    }
  }

  void discardProposal(PeerVerificationProposal proposal) {
    _proposals.remove(proposal.peerId);
    proposal.dispose();
  }

  /// Returns true when delivered to the relay, false when safely queued locally.
  Future<bool> send(String recipientUserId, String plaintext) async {
    final userId = _userId;
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || messaging == null || session == null) {
      throw StateError('Gost är inte ansluten. Logga in igen.');
    }
    if (recipientUserId == userId) throw ArgumentError('Du kan inte skicka till dig själv.');
    // Append first, then flush the ordered outbox. If the relay is offline,
    // a failed attempt to send an older item must not block queuing this one.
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
        // Verify history and the current identity before consuming a
        // one-time pre-key. Claim only after the pinned identity still matches.
        bundle = await directory.fetchBundle(recipientUserId, claimPreKey: false);
        await _verifyPeerIdentityHistory(directory, recipientUserId, bundle.identityKey());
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
        bundle.dispose();
        bundle = await directory.fetchBundle(recipientUserId, claimPreKey: true);
        await _verifyPeerIdentityHistory(directory, recipientUserId, bundle.identityKey());
        final claimedIdentity = PublicKey.deserialize(bytes: bundle.identityKey());
        try {
          if (base64Encode(identity.serialize()) !=
              base64Encode(claimedIdentity.serialize())) {
            throw StateError('Kontaktens Signal-identitet ändrades när engångsnyckeln hämtades.');
          }
        } finally {
          claimedIdentity.dispose();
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
    await conversations.queueOutgoing(
      recipientUserId,
      envelope: envelope.toJson(),
      message: {
        'id': envelope.id,
        'text': plaintext,
        'createdAt': envelope.createdAt.millisecondsSinceEpoch,
        'isMine': true,
        'verified': true,
      },
    );
    try {
      await _flushPendingOutgoing(recipientUserId, session.accessToken);
      return true;
    } catch (_) {
      // The encrypted envelope and local message are already durable. The
      // next inbox refresh retries delivery without re-encrypting plaintext.
      return false;
    }
  }

  Future<void> _flushPendingOutgoing(
    String contactId,
    String accessToken,
  ) async {
    final pending = await conversations.pendingOutgoing(contactId);
    if (pending.isEmpty) return;
    final senderId = _userId;
    if (senderId == null) throw StateError('Gost är inte ansluten.');
    final relay = CiphertextRelay(
      baseUri: Uri.parse(relayUrl),
      accessToken: accessToken,
      apiKey: GostAppConfig.supabasePublishableKey,
    );
    try {
      for (final item in pending) {
        final rawEnvelope = item['envelope'];
        if (rawEnvelope is! Map) {
          throw const FormatException('Ogiltigt väntande meddelande.');
        }
        final envelope = CiphertextEnvelope.fromJson(
          Map<String, dynamic>.from(rawEnvelope),
        );
        if (envelope.senderId != senderId ||
            envelope.recipientId != contactId) {
          throw StateError('Väntande meddelande tillhör en annan profil eller kontakt.');
        }
        await relay.enqueue(envelope);
        await conversations.markOutgoingSent(contactId, envelope.id);
      }
    } finally {
      relay.close();
    }
  }

  Future<List<PeerVerificationProposal>> receive() async {
    final userId = _userId;
    final messaging = _messaging;
    final session = Supabase.instance.client.auth.currentSession;
    if (userId == null || messaging == null || session == null) return const [];
    // Retry previously encrypted outbox entries on every inbox refresh. A
    // transient network failure must not discard an already-ratcheted message.
    try {
      for (final contactId in await conversations.pendingContacts()) {
        try {
          await _flushPendingOutgoing(contactId, session.accessToken);
        } catch (_) {
          // Keep the durable outbox and continue trying to receive messages.
        }
      }
    } catch (_) {
      // A damaged outbox must not prevent inbox access.
    }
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
              final proposal = await preparePeer(envelope.senderId);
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
  static final Map<String, Future<void>> _appendTails = {};

  String _key(String contactId) => 'gost.conversation.secure.v1.${base64Url.encode(utf8.encode(contactId))}';
  String _outboxKey(String contactId) => 'gost.conversation.outbox.v1.${base64Url.encode(utf8.encode(contactId))}';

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

  Future<List<Map<String, dynamic>>> pendingOutgoing(String contactId) async {
    final raw = await _storage.read(key: _outboxKey(contactId));
    if (raw == null) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) throw const FormatException('Ogiltig lokal meddelandekö.');
    return decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<List<String>> pendingContacts() async {
    final all = await _storage.readAll();
    const prefix = 'gost.conversation.outbox.v1.';
    final contacts = <String>[];
    for (final key in all.keys.where((key) => key.startsWith(prefix))) {
      try {
        final encoded = key.substring(prefix.length);
        final contact = utf8.decode(base64Url.decode(encoded));
        if (contact.isNotEmpty) contacts.add(contact);
      } catch (_) {
        // Ignore unrelated or malformed profile keys.
      }
    }
    return contacts;
  }

  Future<void> queueOutgoing(
    String contactId, {
    required Map<String, Object> envelope,
    required Map<String, dynamic> message,
  }) => _serializedAppend(contactId, () async {
        final pending = await pendingOutgoing(contactId);
        final messageId = envelope['id'];
        if (pending.any((item) =>
            (item['envelope'] as Map?)?['id'] == messageId)) {
          return;
        }
        pending.add({
          'envelope': envelope,
          'message': message,
        });
        // Persist ciphertext first. If the app stops between writes, the
        // next retry can still deliver it and recreate the local history item.
        await _storage.write(
          key: _outboxKey(contactId),
          value: jsonEncode(pending),
        );
        final items = await messages(contactId);
        if (!items.any((item) => item['id'] == messageId)) {
          items.add({...message, 'deliveryState': 'pending'});
          await _storage.write(key: _key(contactId), value: jsonEncode(items));
        }
      });

  Future<void> markOutgoingSent(String contactId, String messageId) =>
      _serializedAppend(contactId, () async {
        final pending = await pendingOutgoing(contactId);
        final index = pending.indexWhere((item) =>
            (item['envelope'] as Map?)?['id'] == messageId);
        if (index < 0) return;
        final queuedMessage = pending[index]['message'];
        if (queuedMessage is! Map) {
          throw const FormatException('Ogiltig lokal meddelandekö.');
        }
        final items = await messages(contactId);
        final messageIndex = items.indexWhere((item) => item['id'] == messageId);
        if (messageIndex < 0) {
          items.add({
            ...Map<String, dynamic>.from(queuedMessage),
            'deliveryState': 'sent',
          });
        } else {
          items[messageIndex] = {
            ...items[messageIndex],
            'deliveryState': 'sent',
          };
        }
        // Mark local history before deleting the outbox entry. If a crash
        // occurs here, retrying the same envelope is safe and idempotent.
        await _storage.write(key: _key(contactId), value: jsonEncode(items));
        pending.removeAt(index);
        if (pending.isEmpty) {
          await _storage.delete(key: _outboxKey(contactId));
        } else {
          await _storage.write(
            key: _outboxKey(contactId),
            value: jsonEncode(pending),
          );
        }
      });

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
