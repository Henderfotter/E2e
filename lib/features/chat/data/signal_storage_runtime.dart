import 'package:libsignal/libsignal.dart';

import 'package:path_provider/path_provider.dart';

import 'signal_encrypted_database.dart';
import 'signal_storage_keys.dart';
import 'sqlcipher_signal_stores.dart';

/// Open native, encrypted Signal storage in the app's private support folder.
///
/// Call only after [LibSignal.init] has completed. The returned runtime owns
/// the database connection and must be closed when the app storage lifecycle
/// ends. Web and desktop are intentionally unsupported by this first version.
final class SignalStorageRuntime {
  SignalStorageRuntime._(this.database, this.stores);

  final SignalEncryptedDatabase database;
  final SqlCipherSignalStores stores;

  static Future<SignalStorageRuntime> open({
    SignalKeyVault? keyVault,
  }) async {
    final directory = await getApplicationSupportDirectory();
    final keys = await SignalStorageKeyProvider(
      keyVault ?? PlatformSignalKeyVault(),
    ).loadOrCreate();
    final database = SignalEncryptedDatabase.open(
      path: '${directory.path}/gost_signal.db',
      keys: keys,
    );
    return SignalStorageRuntime._(
      database,
      SqlCipherSignalStores(database),
    );
  }

  Future<void> close() => database.close();
}
