import 'dart:async';

/// Serializes complete Signal protocol operations for each remote device.
///
/// This lock must be shared by session establishment, encryption, and
/// decryption for the lifetime of the Signal store set. A lock scoped to a
/// short-lived SessionCipher or to an individual store callback is not enough:
/// the critical section spans libsignal's complete load → ratchet → store
/// operation.
class SignalOperationLocks {
  final Map<String, Future<void>> _tails = {};

  /// Runs [operation] exclusively for the remote account/device pair.
  ///
  /// Pass [remoteName] and [deviceId] from the same ProtocolAddress used by
  /// libsignal. Keeping the key inputs as plain Dart values also lets this
  /// utility be tested without initializing libsignal's native Rust bridge.
  /// Operations for different addresses may proceed concurrently. The key is
  /// length-prefixed so names containing separators cannot collide.
  Future<T> synchronized<T>({
    required String remoteName,
    required int deviceId,
    required Future<T> Function() operation,
  }) async {
    final key = '${remoteName.length}:$remoteName:$deviceId';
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
