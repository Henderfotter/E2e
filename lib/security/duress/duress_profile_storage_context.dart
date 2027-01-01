import 'dart:typed_data';

import '../gost_key_value_store.dart';
import '../sqlcipher_profile_storage.dart';

/// Holds only the currently unlocked profile's storage key. The key is copied
/// into a profile-scoped encrypted store and zeroed when the app locks.
class DuressProfileStorageContext {
  DuressProfileStorageContext._();

  static final DuressProfileStorageContext instance =
      DuressProfileStorageContext._();

  ProfileScopedSecureStorage? _storage;

  bool get isActive => _storage != null;

  String get storageBlobName =>
      _storage?.blobName ?? (throw StateError('No local profile is unlocked.'));

  GostKeyValueStore get storage {
    final current = _storage;
    if (current == null) {
      throw StateError('No local profile is unlocked.');
    }
    return current;
  }

  void activate({
    required Uint8List blobKey,
    required String storageBlobName,
  }) {
    clear();
    try {
      _storage = SqlCipherProfileStorage(
        blobKey: blobKey,
        blobName: storageBlobName,
      );
    } finally {
      blobKey.fillRange(0, blobKey.length, 0);
    }
  }

  void clear() {
    _storage?.dispose();
    _storage = null;
  }

  Future<void> clearAndWait() async {
    final current = _storage;
    _storage = null;
    await current?.close();
  }
}
