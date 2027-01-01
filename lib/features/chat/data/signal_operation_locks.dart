import 'dart:async';

/// Serializes complete Signal protocol operations for one SQLCipher connection.
///
/// The six stores share one SQLite connection and the transaction context is
/// connection-scoped because Rust FFI callbacks do not preserve Dart Zones.
/// Consequently even operations for different remote devices must not overlap
/// while the transaction is active. The lock must be shared by every
/// SessionBuilder and SessionCipher using this store set.
class SignalOperationLocks {
  Future<void> _tail = Future<void>.value();

  /// Runs one complete establish/encrypt/decrypt operation exclusively.
  ///
  /// The address is accepted to keep call sites explicit and to make it
  /// impossible to mistake a per-store lock for the required operation lock.
  /// The shared connection requires global rather than per-address ordering.
  Future<T> synchronized<T>({
    required String remoteName,
    required int deviceId,
    required Future<T> Function() operation,
  }) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    try {
      return await operation();
    } finally {
      release.complete();
    }
  }
}
