import 'dart:convert';

import 'package:cryptography/cryptography.dart';

class SignalIdentityHistoryEntry {
  const SignalIdentityHistoryEntry({
    required this.sequence,
    required this.identityKey,
    required this.previousHash,
    required this.entryHash,
    this.createdAt,
  });

  final int sequence;
  final String identityKey;
  final String previousHash;
  final String entryHash;
  final String? createdAt;

  factory SignalIdentityHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawSequence = json['sequence'];
    final sequence = rawSequence is int
        ? rawSequence
        : int.tryParse(rawSequence?.toString() ?? '');
    final identityKey = json['identityKey'];
    final previousHash = json['previousHash'];
    final entryHash = json['entryHash'];
    final createdAt = json['createdAt'];
    if (sequence == null ||
        sequence < 1 ||
        identityKey is! String ||
        identityKey.isEmpty ||
        previousHash is! String ||
        entryHash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(entryHash) ||
        (previousHash.isNotEmpty &&
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(previousHash)) ||
        (createdAt != null && createdAt is! String)) {
      throw const FormatException('Invalid Signal identity history entry.');
    }
    return SignalIdentityHistoryEntry(
      sequence: sequence,
      identityKey: identityKey,
      previousHash: previousHash,
      entryHash: entryHash,
      createdAt: createdAt as String?,
    );
  }
}

class SignalIdentityCheckpoint {
  const SignalIdentityCheckpoint({
    required this.sequence,
    required this.entryHash,
  });

  final int sequence;
  final String entryHash;

  Map<String, Object> toJson() => {
        'sequence': sequence,
        'entryHash': entryHash,
      };

  factory SignalIdentityCheckpoint.fromJson(Map<String, dynamic> json) {
    final sequence = json['sequence'];
    final entryHash = json['entryHash'];
    if (sequence is! int ||
        sequence < 1 ||
        entryHash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(entryHash)) {
      throw const FormatException('Invalid Signal identity checkpoint.');
    }
    return SignalIdentityCheckpoint(sequence: sequence, entryHash: entryHash);
  }
}

/// Verifies the server's append-only hash chain and checks continuity against
/// a checkpoint stored inside the encrypted local profile database.
///
/// This detects truncation or rewriting after a checkpoint has been pinned.
/// A first-time device cannot prove that the server did not present a
/// consistently rewritten history before that first checkpoint.
class SignalIdentityTransparency {
  static const _domain = 'gost-signal-identity-v1';
  static final _sha256 = Sha256();

  static Future<SignalIdentityCheckpoint> verify({
    required String userId,
    required List<SignalIdentityHistoryEntry> entries,
    SignalIdentityCheckpoint? checkpoint,
  }) async {
    if (userId.isEmpty || entries.isEmpty) {
      throw StateError('Signal identity history is unavailable.');
    }

    var previousHash = '';
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final expectedSequence = index + 1;
      if (entry.sequence != expectedSequence ||
          entry.previousHash != previousHash) {
        throw StateError('Signal identity history is incomplete or forked.');
      }
      final canonical = '$_domain\n$userId\n${entry.sequence}\n'
          '${entry.identityKey}\n$previousHash';
      final digest = await _sha256.hash(utf8.encode(canonical));
      final expectedHash = digest.bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      if (expectedHash != entry.entryHash) {
        throw StateError('Signal identity history integrity check failed.');
      }
      previousHash = entry.entryHash;
    }

    if (checkpoint != null) {
      if (checkpoint.sequence > entries.length) {
        throw StateError('Signal identity history was rolled back.');
      }
      final pinned = entries[checkpoint.sequence - 1];
      if (pinned.entryHash != checkpoint.entryHash) {
        throw StateError('Signal identity history conflicts with this device checkpoint.');
      }
    }

    final latest = entries.last;
    return SignalIdentityCheckpoint(
      sequence: latest.sequence,
      entryHash: latest.entryHash,
    );
  }
}
