import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gost/security/signal_identity_transparency.dart';

Future<String> _hash(
  String userId,
  int sequence,
  String identityKey,
  String previousHash,
) async {
  final canonical = 'gost-signal-identity-v1\\n$userId\\n$sequence\\n'
      '$identityKey\\n$previousHash';
  final digest = await Sha256().hash(utf8.encode(canonical));
  return digest.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

Future<List<SignalIdentityHistoryEntry>> _history() async {
  const userId = 'alice-user-id';
  const firstKey = 'Zmlyc3QtaWRlbnRpdHkta2V5';
  const secondKey = 'c2Vjb25kLWlkZW50aXR5LWtleQ==';
  final firstHash = await _hash(userId, 1, firstKey, '');
  final secondHash = await _hash(userId, 2, secondKey, firstHash);
  return [
    SignalIdentityHistoryEntry(
      sequence: 1,
      identityKey: firstKey,
      previousHash: '',
      entryHash: firstHash,
    ),
    SignalIdentityHistoryEntry(
      sequence: 2,
      identityKey: secondKey,
      previousHash: firstHash,
      entryHash: secondHash,
    ),
  ];
}

void main() {
  test('verifies a complete hash chain and advances the local checkpoint',
      () async {
    final entries = await _history();
    final checkpoint = SignalIdentityCheckpoint(
      sequence: 1,
      entryHash: entries.first.entryHash,
    );

    final verified = await SignalIdentityTransparency.verify(
      userId: 'alice-user-id',
      entries: entries,
      checkpoint: checkpoint,
    );

    expect(verified.sequence, 2);
    expect(verified.entryHash, entries.last.entryHash);
  });

  test('rejects a modified identity key even when the sequence is intact',
      () async {
    final entries = await _history();
    final tampered = [
      entries.first,
      SignalIdentityHistoryEntry(
        sequence: 2,
        identityKey: 'attacker-key',
        previousHash: entries.first.entryHash,
        entryHash: entries.last.entryHash,
      ),
    ];

    await expectLater(
      SignalIdentityTransparency.verify(
        userId: 'alice-user-id',
        entries: tampered,
      ),
      throwsStateError,
    );
  });

  test('rejects history that has been truncated behind a pinned checkpoint',
      () async {
    final entries = await _history();
    final checkpoint = SignalIdentityCheckpoint(
      sequence: 2,
      entryHash: entries.last.entryHash,
    );

    await expectLater(
      SignalIdentityTransparency.verify(
        userId: 'alice-user-id',
        entries: [entries.first],
        checkpoint: checkpoint,
      ),
      throwsStateError,
    );
  });

  test('rejects a broken previous-hash link', () async {
    final entries = await _history();
    final forked = [
      entries.first,
      SignalIdentityHistoryEntry(
        sequence: 2,
        identityKey: entries.last.identityKey,
        previousHash: List<String>.filled(64, '0').join(),
        entryHash: entries.last.entryHash,
      ),
    ];

    await expectLater(
      SignalIdentityTransparency.verify(
        userId: 'alice-user-id',
        entries: forked,
      ),
      throwsStateError,
    );
  });
}
