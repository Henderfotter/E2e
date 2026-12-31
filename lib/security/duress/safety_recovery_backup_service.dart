import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:libsignal/libsignal.dart';

import 'duress_profile_storage_context.dart';
import 'safety_recovery_backup.dart';

class SafetyRecoverySnapshot {
  const SafetyRecoverySnapshot({
    required this.generation,
    required this.records,
    required this.updatedAt,
  });

  final int generation;
  final Map<String, String> records;
  final String updatedAt;
}

/// Client-side backup coordinator. Supabase receives the authenticated,
/// account-bound AEAD envelope only; the Safety Recovery Key never leaves the
/// device and is never persisted by this class.
class SafetyRecoveryBackupService {
  SafetyRecoveryBackupService._();

  static final SafetyRecoveryBackupService instance =
      SafetyRecoveryBackupService._();

  SupabaseClient get _client => Supabase.instance.client;

  String get _accountId {
    final id = _client.auth.currentUser?.id;
    if (id == null || id.isEmpty) throw StateError('A signed-in account is required.');
    return id;
  }

  Future<int> uploadCurrentProfile({
    required Uint8List recoveryKey,
  }) async {
    final accountId = _accountId;
    final records = await DuressProfileStorageContext.instance.storage.readAll();
    await _validateSignalSnapshot(records);

    var generation = 1;
    final existing = await _client.functions.invoke(
      'gost-recovery',
      body: const <String, String>{'action': 'fetch'},
    );
    if (existing.status < 200 || existing.status >= 300) {
      throw StateError('Could not read the current recovery generation.');
    }
    final existingData = Map<String, dynamic>.from(existing.data as Map);
    if (existingData['exists'] == true) {
      final current = existingData['generation'];
      if (current is! num || !current.isFinite || current < 1) {
        throw StateError('The server recovery generation is invalid.');
      }
      generation = current.toInt() + 1;
    }

    final envelope = await SafetyRecoveryBackup.encrypt(
      recoveryKey: recoveryKey,
      accountId: accountId,
      generation: generation,
      profileRecords: records,
    );
    final response = await _client.functions.invoke(
      'gost-recovery',
      body: <String, Object>{
        'action': 'upload',
        'generation': generation,
        'envelope': envelope,
      },
    );
    if (response.status == 409) {
      throw StateError('A newer backup exists. Fetch the latest generation and retry.');
    }
    if (response.status < 200 || response.status >= 300) {
      throw StateError('The encrypted recovery backup could not be uploaded.');
    }
    return generation;
  }

  Future<SafetyRecoverySnapshot> downloadAndDecrypt({
    required Uint8List recoveryKey,
  }) async {
    final accountId = _accountId;
    final response = await _client.functions.invoke(
      'gost-recovery',
      body: const <String, String>{'action': 'fetch'},
    );
    if (response.status != 200) {
      throw StateError('No valid recovery backup is available for this account.');
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    if (data['exists'] != true) {
      throw StateError('No recovery backup is available for this account.');
    }
    final generationValue = data['generation'];
    final envelopeValue = data['envelope'];
    if (generationValue is! num || envelopeValue is! Map) {
      throw StateError('The recovery backup response is invalid.');
    }
    final generation = generationValue.toInt();
    final envelope = Map<String, dynamic>.from(envelopeValue);
    final records = await SafetyRecoveryBackup.decrypt(
      recoveryKey: recoveryKey,
      expectedAccountId: accountId,
      envelope: envelope,
    );
    if (envelope['generation'] != generation) {
      throw StateError('The recovery backup generation does not match.');
    }
    _validateSignalSnapshot(records);
    return SafetyRecoverySnapshot(
      generation: generation,
      records: records,
      updatedAt: data['updated_at'] is String ? data['updated_at'] as String : '',
    );
  }

  /// Replace the currently unlocked, newly-created profile snapshot in one
  /// encrypted write. Callers must validate the Signal stores before enabling
  /// any destructive local operation.
  Future<int> restoreToActiveProfile({
    required Uint8List recoveryKey,
  }) async {
    final snapshot = await downloadAndDecrypt(recoveryKey: recoveryKey);
    await DuressProfileStorageContext.instance.storage.replaceAll(snapshot.records);
    return snapshot.generation;
  }

  Future<void> _validateSignalSnapshot(Map<String, String> records) async {
    const required = <String>[
      'gost.signal.identity.v1',
      'gost.signal.registration.v1',
      'gost.signal.prekeys.public.v1',
      'gost.signal.signed-prekey.v1',
      'gost.signal.kyber-prekey.v1',
    ];
    if (required.any((key) => !records.containsKey(key) || records[key]!.isEmpty)) {
      throw StateError('The recovery snapshot is missing required Signal key material.');
    }

    final registration = int.tryParse(records['gost.signal.registration.v1']!);
    if (registration == null || registration < 1 || registration > 16384) {
      throw StateError('The recovery snapshot contains an invalid registration ID.');
    }
    final identityBytes = base64Decode(records['gost.signal.identity.v1']!);
    if (identityBytes.isEmpty) throw StateError('The Signal identity snapshot is empty.');

    await LibSignal.init();
    final identity = IdentityKeyPair.deserialize(bytes: identityBytes);
    final manifest = jsonDecode(records['gost.signal.prekeys.public.v1']!);
    if (manifest is! Map ||
        manifest['version'] != 1 ||
        manifest['registrationId'] != registration ||
        manifest['identityKey'] is! String ||
        manifest['oneTimePreKeys'] is! List ||
        (manifest['oneTimePreKeys'] as List).length != 100 ||
        manifest['signedPreKey'] is! Map ||
        manifest['kyberPreKey'] is! Map) {
      identity.dispose();
      throw StateError('The Signal pre-key manifest is invalid.');
    }
    try {
      if (manifest['identityKey'] != base64Encode(identity.publicKey)) {
        throw StateError('The Signal identity does not match the pre-key manifest.');
      }
      final signedBytes = base64Decode(records['gost.signal.signed-prekey.v1']!);
      final kyberBytes = base64Decode(records['gost.signal.kyber-prekey.v1']!);
      if (signedBytes.isEmpty || kyberBytes.isEmpty) {
        throw StateError('The signed or post-quantum pre-key record is empty.');
      }
    } finally {
      identity.dispose();
    }
  }
}
