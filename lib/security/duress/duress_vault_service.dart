import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:duress/duress.dart';

import 'duress_device_secret.dart';

enum DuressVaultState { empty, interrupted, ready }

enum DuressUnlockStatus { opened, wrongPin, unreadable, unsupportedVersion }

class DuressUnlockResult {
  const DuressUnlockResult(this.status, {this.settings});

  final DuressUnlockStatus status;
  final Map<String, dynamic>? settings;
}

/// Owns the native duress-vault handles. They are created, used and disposed
/// inside a worker isolate; no Vault, Session or Admin crosses an isolate.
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

  /// Create the real and decoy profiles as one staged file. The primary PIN
  /// profile stores only the Gost public ID; the decoy profile has no account
  /// identifier and is intentionally local-only.
  Future<void> discardInterruptedSetup() async {
    final path = await _path;
    if (File(path).existsSync()) {
      throw StateError('A completed vault must never be discarded as an interrupted setup.');
    }
    _SetupFiles(path).discardDraft();
  }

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
          // Create the stable lock file at the final path before publishing the
          // staged vault. The lock file itself must never be removed.
          final published = Vault.withFile(path: path, config: VaultConfig());
          try {
            published.isInitialized();
          } finally {
            published.dispose();
          }

          final draft = _SetupFiles(path);
          draft.create((draftPath) {
            final vault = Vault.withFile(
              path: draftPath,
              config: VaultConfig(deviceSecret: secret),
            );
            try {
              final realProfile = Profile(
                secret: Uint8List(0),
                settings: Uint8List.fromList(
                  utf8.encode(jsonEncode(<String, Object>{
                    'public_id': publicId,
                    'workspace': 'account',
                  })),
                ),
              );
              final decoyProfile = Profile(
                secret: Uint8List(0),
                settings: Uint8List.fromList(
                  utf8.encode(jsonEncode(<String, Object>{
                    'workspace': 'local',
                    'display_name': 'Gost',
                    'conversations': <Object>[],
                  })),
                ),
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
                realProfile.secret.fillRange(0, realProfile.secret.length, 0);
                realProfile.settings.fillRange(0, realProfile.settings.length, 0);
                decoyProfile.secret.fillRange(0, decoyProfile.secret.length, 0);
                decoyProfile.settings.fillRange(0, decoyProfile.settings.length, 0);
              }
            } finally {
              vault.dispose();
            }
          });
        } finally {
          secret.fillRange(0, secret.length, 0);
          primaryBytes.fillRange(0, primaryBytes.length, 0);
          decoyBytes.fillRange(0, decoyBytes.length, 0);
        }
      });
    } finally {
      deviceSecret.fillRange(0, deviceSecret.length, 0);
    }
  }

  Future<DuressUnlockResult> unlock(String pin) async {
    if (pin.isEmpty) return const DuressUnlockResult(DuressUnlockStatus.wrongPin);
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
            try {
              final settings = jsonDecode(utf8.decode(profile.settings));
              if (settings is! Map<String, dynamic>) {
                return const DuressUnlockResult(DuressUnlockStatus.unreadable);
              }
              return DuressUnlockResult(
                DuressUnlockStatus.opened,
                settings: Map<String, dynamic>.from(settings),
              );
            } finally {
              profile.secret.fillRange(0, profile.secret.length, 0);
              profile.settings.fillRange(0, profile.settings.length, 0);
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
          secret.fillRange(0, secret.length, 0);
          pinBytes.fillRange(0, pinBytes.length, 0);
        }
      });
    } finally {
      deviceSecret.fillRange(0, deviceSecret.length, 0);
    }
  }

  void _validatePin(String pin) {
    if (!RegExp(r'^\\d{6,10}
      throw ArgumentError('PIN must contain at least six digits.');
    }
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
    build(_draft);
    if (File(path).existsSync()) {
      throw StateError('A vault already exists.');
    }
    // The Rust handles hold no file lock between calls. Remove only the
    // draft's empty lock file; keep the final lock file permanently.
    final draftLock = File('$_draft.lock');
    if (draftLock.existsSync()) draftLock.deleteSync();
    File(_draft).renameSync(path);
  }

  void discardDraft() {
    for (final suffix in ['', '.tmp', '.lock']) {
      final file = File('$_draft$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}
).hasMatch(pin)) {
      throw ArgumentError('PIN must contain at least six digits.');
    }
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
    build(_draft);
    if (File(path).existsSync()) {
      throw StateError('A vault already exists.');
    }
    // The Rust handles hold no file lock between calls. Remove only the
    // draft's empty lock file; keep the final lock file permanently.
    final draftLock = File('$_draft.lock');
    if (draftLock.existsSync()) draftLock.deleteSync();
    File(_draft).renameSync(path);
  }
}
