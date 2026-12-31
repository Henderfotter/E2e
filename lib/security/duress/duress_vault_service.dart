import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:duress/duress.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../gost_key_value_store.dart';
import 'duress_device_secret.dart';

enum DuressVaultState { empty, interrupted, ready }

enum DuressUnlockStatus { opened, wrongPin, unreadable, unsupportedVersion }

class DuressUnlockResult {
  const DuressUnlockResult(
    this.status, {
    this.settings,
    this.blobKey,
    this.storageBlobName,
  });

  final DuressUnlockStatus status;
  final Map<String, dynamic>? settings;
  final Uint8List? blobKey;
  final String? storageBlobName;

  void dispose() {
    final key = blobKey;
    if (key != null) key.fillRange(0, key.length, 0);
  }
}

/// Owns native vault handles. Vault, Session and Admin objects are created,
/// used and disposed inside a worker isolate; none crosses an isolate.
class DuressVaultService {
  DuressVaultService._();

  static final DuressVaultService instance = DuressVaultService._();

  Future<String> get _path => DuressDeviceSecret.vaultPath();

  Future<DuressVaultState> inspect() async {
    final path = await _path;
    if (File(path).existsSync()) return DuressVaultState.ready;
    if (File('$path.new').existsSync() || File('$path.new.tmp').existsSync()) {
      return DuressVaultState.interrupted;
    }
    return DuressVaultState.empty;
  }

  /// Universal, user-confirmed local reset. Deletes the vault first (which
  /// keeps its lock file), then removes encrypted profile blobs and legacy
  /// local preferences. The Android Keystore device key is intentionally kept.
  Future<void> deleteVaultAndLocalData() async {
    final path = await DuressDeviceSecret.vaultPath();
    if (File(path).existsSync()) {
      final deviceSecret = await DuressDeviceSecret.read(path);
      try {
        await Isolate.run(() async {
          final secret = Uint8List.fromList(deviceSecret);
          Vault? vault;
          try {
            vault = await Vault.withFile(
              path: path,
              config: VaultConfig(deviceSecret: secret),
            );
            vault.delete();
          } finally {
            vault?.dispose();
            _wipe(secret);
          }
        });
      } finally {
        _wipe(deviceSecret);
      }
      if (File(path).existsSync()) {
        throw StateError('The local vault could not be deleted.');
      }
    }
    _SetupFiles(path).discardDraft();

    const secure = FlutterSecureStorage();
    final secureValues = await secure.readAll();
    for (final key in secureValues.keys.where((key) =>
        key == ProfileScopedSecureStorage.storageContainerKey ||
        key.startsWith('gost.signal.') ||
        (key == 'gost.conversation.secure.v1' || key.startsWith('gost.conversation.secure.v1.')))) {
      await secure.delete(key: key);
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.clear();
  }

  Future<void> discardInterruptedSetup() async {
    final path = await _path;
    if (File(path).existsSync()) {
      throw StateError('A completed vault cannot be discarded as an interrupted setup.');
    }
    _SetupFiles(path).discardDraft();
  }

  /// Create the real and decoy profiles as one staged file. Only the public
  /// Gost ID is stored in the real profile; the decoy has no account identity.
  Future<void> create({
    required String primaryPin,
    required String decoyPin,
    required String publicId,
  }) async {
    _validatePin(primaryPin);
    _validatePin(decoyPin);
    if (primaryPin == decoyPin) {
      throw ArgumentError('The two PINs must differ.');
    }

    final path = await _path;
    final deviceSecret = await DuressDeviceSecret.read(path);
    try {
      await Isolate.run(() {
        final secret = Uint8List.fromList(deviceSecret);
        final primaryBytes = Uint8List.fromList(utf8.encode(primaryPin));
        final decoyBytes = Uint8List.fromList(utf8.encode(decoyPin));
        try {
          // Establish the permanent lock file at the final path. Never remove
          // this lock file, including during setup recovery.
          final published = Vault.withFile(path: path, config: VaultConfig());
          try {
            published.isInitialized();
          } finally {
            published.dispose();
          }

          _SetupFiles(path).create((draftPath) {
            final vault = Vault.withFile(
              path: draftPath,
              config: VaultConfig(deviceSecret: secret),
            );
            try {
              final random = Random.secure();
              final realProfile = Profile(
                secret: Uint8List.fromList(
                  List<int>.generate(32, (_) => random.nextInt(256)),
                ),
                settings: Uint8List.fromList(utf8.encode(jsonEncode({
                  'public_id': publicId,
                  'workspace': 'account',
                  'restore_pending': true,
                }))),
              );
              final decoyProfile = Profile(
                secret: Uint8List.fromList(
                  List<int>.generate(32, (_) => random.nextInt(256)),
                ),
                settings: Uint8List.fromList(utf8.encode(jsonEncode({
                  'workspace': 'local',
                  'display_name': 'Gost',
                  'conversations': <Object>[],
                }))),
              );
              final admin = vault.create(
                config: CreateConfig(kdf: KdfConfig()),
                primaryPin: primaryBytes,
                profile: realProfile,
              );
              try {
                admin.addDecoy(pin: decoyBytes, profile: decoyProfile);
              } finally {
                admin.wipe();
                admin.dispose();
                _wipeProfile(realProfile);
                _wipeProfile(decoyProfile);
              }
            } finally {
              vault.dispose();
            }
          });
        } finally {
          _wipe(secret);
          _wipe(primaryBytes);
          _wipe(decoyBytes);
        }
      });
    } finally {
      _wipe(deviceSecret);
    }
  }

  Future<DuressUnlockResult> unlock(String pin) async {
    if (pin.isEmpty) {
      return const DuressUnlockResult(DuressUnlockStatus.wrongPin);
    }
    final path = await _path;
    final deviceSecret = await DuressDeviceSecret.read(path);
    try {
      return await Isolate.run(() {
        final secret = Uint8List.fromList(deviceSecret);
        final pinBytes = Uint8List.fromList(utf8.encode(pin));
        Vault? vault;
        try {
          vault = Vault.withFile(
            path: path,
            config: VaultConfig(deviceSecret: secret),
          );
          final session = vault.unlock(pin: pinBytes);
          try {
            final profile = session.profile();
            final blobKey = session.blobKey();
            final storageBlobName = session.blobName(logical: 'gost.profile.data.v1');
            try {
              final decoded = jsonDecode(utf8.decode(profile.settings));
              if (decoded is! Map) {
                return const DuressUnlockResult(DuressUnlockStatus.unreadable);
              }
              return DuressUnlockResult(
                DuressUnlockStatus.opened,
                settings: Map<String, dynamic>.from(decoded),
                blobKey: Uint8List.fromList(blobKey),
                storageBlobName: storageBlobName,
              );
            } finally {
              _wipeProfile(profile);
              _wipe(blobKey);
            }
          } finally {
            session.wipe();
            session.dispose();
          }
        } on InvalidPinDuressException {
          return const DuressUnlockResult(DuressUnlockStatus.wrongPin);
        } on CorruptDuressException {
          return const DuressUnlockResult(DuressUnlockStatus.unreadable);
        } on UnsupportedVersionDuressException {
          return const DuressUnlockResult(DuressUnlockStatus.unsupportedVersion);
        } finally {
          vault?.dispose();
          _wipe(secret);
          _wipe(pinBytes);
        }
      });
    } finally {
      _wipe(deviceSecret);
    }
  }

  static void _validatePin(String pin) {
    if (!RegExp(r'^[0-9]{6,10}$').hasMatch(pin)) {
      throw ArgumentError('PIN must contain 6–10 digits.');
    }
  }

  static void _wipe(List<int> bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static void _wipeProfile(Profile profile) {
    _wipe(profile.secret);
    _wipe(profile.settings);
  }
}

class _SetupFiles {
  const _SetupFiles(this.path);

  final String path;

  String get _draft => '$path.new';

  void create(void Function(String draftPath) build) {
    if (File(path).existsSync() ||
        File(_draft).existsSync() ||
        File('$_draft.tmp').existsSync()) {
      throw StateError('A vault or unfinished setup already exists.');
    }
    try {
      build(_draft);
      if (File(path).existsSync()) {
        throw StateError('A vault already exists.');
      }
      // Remove only the draft's empty lock file. The final lock is permanent.
      final draftLock = File('$_draft.lock');
      if (draftLock.existsSync()) draftLock.deleteSync();
      File(_draft).renameSync(path);
    } catch (_) {
      // Only the unpublished draft is removed. Never touch the final vault or
      // its permanent lock file on a failed setup.
      discardDraft();
      rethrow;
    }
  }

  void discardDraft() {
    for (final suffix in ['', '.tmp', '.lock']) {
      final file = File('$_draft$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}
).hasMatch(pin)) {
      throw ArgumentError('PIN must contain 6–10 digits.');
    }
  }

  static void _wipe(List<int> bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static void _wipeProfile(Profile profile) {
    _wipe(profile.secret);
    _wipe(profile.settings);
  }
}

class _SetupFiles {
  const _SetupFiles(this.path);

  final String path;

  String get _draft => '$path.new';

  void create(void Function(String draftPath) build) {
    if (File(path).existsSync() ||
        File(_draft).existsSync() ||
        File('$_draft.tmp').existsSync()) {
      throw StateError('A vault or unfinished setup already exists.');
    }
    try {
      build(_draft);
      if (File(path).existsSync()) {
        throw StateError('A vault already exists.');
      }
      // Remove only the draft's empty lock file. The final lock is permanent.
      final draftLock = File('$_draft.lock');
      if (draftLock.existsSync()) draftLock.deleteSync();
      File(_draft).renameSync(path);
    } catch (_) {
      // Only the unpublished draft is removed. Never touch the final vault or
      // its permanent lock file on a failed setup.
      discardDraft();
      rethrow;
    }
  }

  void discardDraft() {
    for (final suffix in ['', '.tmp', '.lock']) {
      final file = File('$_draft$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}
).hasMatch(pin)) {
      throw ArgumentError('PIN must contain 6–10 digits.');
    }
  }

  static void _wipe(List<int> bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static void _wipeProfile(Profile profile) {
    _wipe(profile.secret);
    _wipe(profile.settings);
  }
}

class _SetupFiles {
  const _SetupFiles(this.path);

  final String path;

  String get _draft => '$path.new';

  void create(void Function(String draftPath) build) {
    if (File(path).existsSync() ||
        File(_draft).existsSync() ||
        File('$_draft.tmp').existsSync()) {
      throw StateError('A vault or unfinished setup already exists.');
    }
    try {
      build(_draft);
      if (File(path).existsSync()) {
        throw StateError('A vault already exists.');
      }
      // Remove only the draft's empty lock file. The final lock is permanent.
      final draftLock = File('$_draft.lock');
      if (draftLock.existsSync()) draftLock.deleteSync();
      File(_draft).renameSync(path);
    } catch (_) {
      // Only the unpublished draft is removed. Never touch the final vault or
      // its permanent lock file on a failed setup.
      discardDraft();
      rethrow;
    }
  }

  void discardDraft() {
    for (final suffix in ['', '.tmp', '.lock']) {
      final file = File('$_draft$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}
).hasMatch(pin)) {
      throw ArgumentError('PIN must contain 6–10 digits.');
    }
  }

  static void _wipe(List<int> bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static void _wipeProfile(Profile profile) {
    _wipe(profile.secret);
    _wipe(profile.settings);
  }
}

class _SetupFiles {
  const _SetupFiles(this.path);

  final String path;

  String get _draft => '$path.new';

  void create(void Function(String draftPath) build) {
    if (File(path).existsSync() ||
        File(_draft).existsSync() ||
        File('$_draft.tmp').existsSync()) {
      throw StateError('A vault or unfinished setup already exists.');
    }
    try {
      build(_draft);
      if (File(path).existsSync()) {
        throw StateError('A vault already exists.');
      }
      // Remove only the draft's empty lock file. The final lock is permanent.
      final draftLock = File('$_draft.lock');
      if (draftLock.existsSync()) draftLock.deleteSync();
      File(_draft).renameSync(path);
    } catch (_) {
      // Only the unpublished draft is removed. Never touch the final vault or
      // its permanent lock file on a failed setup.
      discardDraft();
      rethrow;
    }
  }

  void discardDraft() {
    for (final suffix in ['', '.tmp', '.lock']) {
      final file = File('$_draft$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}
