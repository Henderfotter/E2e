import 'dart:async';

import 'package:libsignal/libsignal.dart';

/// Serializes complete Signal protocol operations for each remote device.
///
/// This lock must be shared by session establishment, encryption, and
/// decryption for the lifetime of the Signal store set. A lock scoped to a
/// short-lived SessionCipher or to an individual store callback is not enough:
/// the critical section spans libsignal's complete load → ratchet → store
/// operation.
class SignalOperationLocks {
  final Map<String, Future<void>> _tails = {};

  /// Runs [operation] exclusively for [remoteAddress].
  ///
  /// Operations for different addresses may proceed concurrently. The key is
  /// length-prefixed so names containing separators cannot collide.
  Future<T> synchronized<T>(
    ProtocolAddress remoteAddress,
    Future<T> Function() operation,
  ) async {
    final name = remoteAddress.name();
    final key = '${name.length}:$name:${remoteAddress.deviceId()}';
    final previous = _tails[key] ?? Future<void>.value();
    final release = Completer<void>();
    final tail = release.future;
    _tails[key] = tail;

    await previous;
    try {
      return await operation();
    } finally {
      release.complete();
      if (identical(_tails[key], tail)) {
        _tails.remove(key);
      }
    }
  }
}
