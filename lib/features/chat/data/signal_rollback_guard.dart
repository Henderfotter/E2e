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

  /// Begins or validates install-marker provisioning before opening SQLCipher.
  ///
  /// A P (provisioning) marker is safe to resume only because the runtime is
  /// not returned to callers until [markActive] succeeds. An A (active) marker
  /// with a missing database is treated as data loss and fails closed.
  Future<void> verifyOrCreate({required bool databaseExists}) async {
    final existing = await _store.read();
    if (existing == null) {
      if (databaseExists) {
        throw const SignalRollbackException(
          'Signal database exists but its device-local rollback marker is '
          'missing. Refusing to resume restored ratchet state.',
        );
      }
      final marker = 'P:${_newToken()}';
      await _store.write(marker);
      if (await _store.read() != marker) {
        throw const SignalRollbackException(
          'Device-local rollback marker could not be verified after writing.',
        );
      }
      return;
    }

    final parsed = _parse(existing);
    if (parsed == null) {
      throw const SignalRollbackException(
        'Device-local rollback marker is malformed.',
      );
    }
    if (parsed.$1 == 'A' && !databaseExists) {
      throw const SignalRollbackException(
        'Active rollback marker exists but the Signal database is missing. '
        'Refusing to silently initialize a fresh ratchet state.',
      );
    }
  }

  /// Marks the database active only after SQLCipher has opened and verified it.
  ///
  /// This makes a crash during first-install provisioning recoverable: a P
  /// marker with no database can resume initialization, while an A marker with
  /// no database is a fail-closed data-loss condition.
  Future<void> markActive({required bool databaseExists}) async {
    if (!databaseExists) {
      throw const SignalRollbackException(
        'Cannot activate rollback marker before the Signal database exists.',
      );
    }
    final existing = await _store.read();
    if (existing == null) {
      throw const SignalRollbackException(
        'Device-local rollback marker disappeared during initialization.',
      );
    }
    final parsed = _parse(existing);
    if (parsed == null) {
      throw const SignalRollbackException(
        'Device-local rollback marker is malformed.',
      );
    }
    if (parsed.$1 == 'A') return;

    final active = 'A:${parsed.$2}';
    await _store.write(active);
    if (await _store.read() != active) {
      throw const SignalRollbackException(
        'Active rollback marker could not be verified after writing.',
      );
    }
  }

  String _newToken() => base64UrlEncode(
        List<int>.generate(32, (_) => _random.nextInt(256)),
      ).replaceAll('=', '');

  (String, String)? _parse(String value) {
    final match = RegExp(r'^([PA]):([A-Za-z0-9_-]{43})$').firstMatch(value);
    if (match == null) return null;
    try {
      final decoded = base64Url.decode(base64Url.normalize(match.group(2)!));
      if (decoded.length != 32) return null;
    } on FormatException {
      return null;
    }
    return (match.group(1)!, match.group(2)!);
  }
}

final class SignalRollbackException implements Exception {
  const SignalRollbackException(this.message);

  final String message;

  @override
  String toString() => 'SignalRollbackException: $message';
}
