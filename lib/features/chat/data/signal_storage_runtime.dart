import 'dart:io';

import 'package:libsignal/libsignal.dart';

import 'package:path_provider/path_provider.dart';

import 'signal_encrypted_database.dart';
import 'signal_storage_keys.dart';
import 'signal_rollback_guard.dart';
import 'signal_protocol_service.dart';
import 'signal_operation_locks.dart';
import 'sqlcipher_signal_stores.dart';

/// Open native, encrypted Signal storage in the app's private support folder.
///
/// Call only after [LibSignal.init] has completed. The returned runtime owns
/// the database connection and must be closed when the app storage lifecycle
/// ends. Web and desktop are intentionally unsupported by this first version.
final class SignalStorageRuntime {
  SignalStorageRuntime._(this.database, this.stores, this._operationLocks);

  final SignalOperationLocks _operationLocks;

  final SignalEncryptedDatabase database;
  final SqlCipherSignalStores stores;

  SignalProtocolService protocol(ProtocolAddress localAddress) =>
      SignalProtocolService(
        localAddress: localAddress,
        stores: stores,
        operationLocks: _operationLocks,
      );

  static Future<SignalStorageRuntime> open({
    SignalKeyVault? keyVault,
  }) async {
    final directory = await getApplicationSupportDirectory();
    final databasePath = '${directory.path}/gost_signal.db';
    final databaseExists = await File(databasePath).exists() ||
        await File('$databasePath-wal').exists() ||
        await File('$databasePath-shm').exists();
    final markerStore = PlatformSignalRollbackMarkerStore();
    final keyProvider = SignalStorageKeyProvider(
      keyVault ?? PlatformSignalKeyVault(),
    );
    final markerValue = await markerStore.read();
    final hasKeyMaterial = await keyProvider.hasAnyKeyMaterial();

    if (!databaseExists && markerValue == null && hasKeyMaterial) {
      throw const SignalRollbackException(
        'Signal database and device-local marker are missing while platform '
        'keys remain. Refusing to initialize a replacement ratchet.',
      );
    }

    await SignalRollbackGuard(markerStore)
        .verifyOrCreate(databaseExists: databaseExists);
    final keys = await keyProvider.loadOrCreate(
      databaseExists: databaseExists,
    );
    final database = SignalEncryptedDatabase.open(
      path: databasePath,
      keys: keys,
    );
    try {
      await SignalRollbackGuard(markerStore).markActive(databaseExists: true);
    } catch (_) {
      await database.close();
      rethrow;
    }
    return SignalStorageRuntime._(
      database,
      SqlCipherSignalStores(database),
      SignalOperationLocks(),
    );
  }

  Future<void> close() => database.close();
}
