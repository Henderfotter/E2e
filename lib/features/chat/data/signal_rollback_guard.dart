import 'dart:convert';
import 'dart:math';

import 'package:gost_device_marker/gost_device_marker.dart';

abstract interface class SignalRollbackMarkerStore {
  Future<String?> read();
  Future<void> write(String value);
}

final class PlatformSignalRollbackMarkerStore
    implements SignalRollbackMarkerStore {
  PlatformSignalRollbackMarkerStore([GostDeviceMarker? marker])
      : _marker = marker ?? GostDeviceMarker();

  final GostDeviceMarker _marker;

  @override
  Future<String?> read() => _marker.read();

  @override
  Future<void> write(String value) => _marker.write(value);
}

/// Device-local install marker used to fail closed after a backup restore.
///
/// Android stores it in Context.noBackupFilesDir. iOS stores it in the
/// non-synchronizable Keychain with ThisDeviceOnly accessibility.
final class SignalRollbackGuard {
  SignalRollbackGuard(
    this._store, {
    Random? random,
  }) : _random = random ?? Random.secure();

  final SignalRollbackMarkerStore _store;
  final Random _random;

  /// Creates a marker only when no database exists.
  ///
  /// If the database was restored but the platform-excluded marker was not,
  /// startup is refused instead of resuming the old ratchet state.
  Future<void> verifyOrCreate({required bool databaseExists}) async {
    final existing = await _store.read();
    if (existing == null) {
      if (databaseExists) {
        throw const SignalRollbackException(
          'Signal database exists but its device-local rollback marker is '
          'missing. Refusing to resume restored ratchet state.',
        );
      }

      final marker = base64UrlEncode(
        List<int>.generate(32, (_) => _random.nextInt(256)),
      ).replaceAll('=', '');
      await _store.write(marker);
      if (await _store.read() != marker) {
        throw const SignalRollbackException(
          'Device-local rollback marker could not be verified after writing.',
        );
      }
      return;
    }

    if (!databaseExists) {
      throw const SignalRollbackException(
        'Device-local rollback marker exists but the Signal database is '
        'missing. Refusing to silently initialize a fresh ratchet state.',
      );
    }

    try {
      final decoded = base64Url.decode(base64Url.normalize(existing));
      if (decoded.length != 32) throw const FormatException();
    } on FormatException {
      throw const SignalRollbackException(
        'Device-local rollback marker is malformed.',
      );
    }
  }
}

final class SignalRollbackException implements Exception {
  const SignalRollbackException(this.message);

  final String message;

  @override
  String toString() => 'SignalRollbackException: $message';
}
