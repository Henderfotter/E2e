/// Application boundary for a duress-capable local vault.
///
/// The concrete implementation must be backed by the reviewed native vault.
/// Deliberately, this API does not expose whether the unlocked profile is the
/// primary or decoy profile.
abstract interface class DuressVault {
  Future<DuressSession> unlock(String pin);
}

/// An opaque, short-lived profile session.
///
/// Implementations must invalidate native secret buffers on [close]. Callers
/// must not persist profile secrets or storage keys outside the vault.
abstract interface class DuressSession {
  Future<List<int>> readProfile();
  Future<List<int>> readStorageKey();
  Future<void> close();
}

/// Opens a profile as a local-only workspace. Implementations must not start
/// Supabase Auth, Signal identity activation, relay polling, push registration,
/// analytics, or other network activity.
abstract interface class LocalDuressWorkspace {
  Future<void> open({
    required List<int> profile,
    required List<int> storageKey,
  });
}

/// Owns the lifetime of an unlocked session and guarantees disposal after the
/// workspace has consumed it, including when opening throws.
class DuressSessionCoordinator {
  DuressSessionCoordinator({
    required DuressVault vault,
    required LocalDuressWorkspace workspace,
  }) : _vault = vault,
       _workspace = workspace;

  final DuressVault _vault;
  final LocalDuressWorkspace _workspace;

  Future<void> unlockLocalWorkspace(String pin) async {
    final session = await _vault.unlock(pin);
    List<int>? profile;
    List<int>? storageKey;
    try {
      profile = await session.readProfile();
      storageKey = await session.readStorageKey();
      await _workspace.open(profile: profile, storageKey: storageKey);
    } finally {
      // The Dart bindings return ordinary copies. Clear those copies as soon as
      // the local workspace has consumed them; native close clears native state.
      profile?.fillRange(0, profile.length, 0);
      storageKey?.fillRange(0, storageKey.length, 0);
      await session.close();
    }
  }
}
