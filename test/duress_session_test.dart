import 'package:flutter_test/flutter_test.dart';
import 'package:gost/security/duress/duress_session.dart';

void main() {
  group('DuressSessionCoordinator', () {
    test('closes the opaque session after successful local workspace open', () async {
      final session = _FakeSession();
      final workspace = _FakeWorkspace();
      final coordinator = DuressSessionCoordinator(
        vault: _FakeVault(session),
        workspace: workspace,
      );

      await coordinator.unlockLocalWorkspace('123456');

      expect(workspace.opened, isTrue);
      expect(workspace.profile, [1, 2, 3]);
      expect(workspace.storageKey, [4, 5, 6]);
      expect(workspace.profileInput, everyElement(0));
      expect(workspace.storageKeyInput, everyElement(0));
      expect(session.closed, isTrue);
    });

    test('clears copied secrets and closes session when workspace opening throws', () async {
      final session = _FakeSession();
      final workspace = _FakeWorkspace(failure: StateError('open failed'));
      final coordinator = DuressSessionCoordinator(
        vault: _FakeVault(session),
        workspace: workspace,
      );

      await expectLater(
        coordinator.unlockLocalWorkspace('123456'),
        throwsA(isA<StateError>()),
      );
      expect(workspace.profileInput, everyElement(0));
      expect(workspace.storageKeyInput, everyElement(0));
      expect(session.closed, isTrue);
    });

    test('does not open a workspace when vault rejects the PIN', () async {
      final workspace = _FakeWorkspace();
      final coordinator = DuressSessionCoordinator(
        vault: _RejectingVault(),
        workspace: workspace,
      );

      await expectLater(
        coordinator.unlockLocalWorkspace('000000'),
        throwsA(isA<FormatException>()),
      );
      expect(workspace.opened, isFalse);
    });

    test('closes session when reading profile data fails', () async {
      final session = _FakeSession(readFailure: StateError('corrupt profile'));
      final workspace = _FakeWorkspace();
      final coordinator = DuressSessionCoordinator(
        vault: _FakeVault(session),
        workspace: workspace,
      );

      await expectLater(
        coordinator.unlockLocalWorkspace('123456'),
        throwsA(isA<StateError>()),
      );
      expect(session.closed, isTrue);
      expect(workspace.opened, isFalse);
    });

    test('closes session when reading storage key fails', () async {
      final session = _FakeSession(storageKeyFailure: StateError('missing key'));
      final workspace = _FakeWorkspace();
      final coordinator = DuressSessionCoordinator(
        vault: _FakeVault(session),
        workspace: workspace,
      );

      await expectLater(
        coordinator.unlockLocalWorkspace('123456'),
        throwsA(isA<StateError>()),
      );
      expect(session.closed, isTrue);
      expect(workspace.opened, isFalse);
    });
  });
}

class _FakeVault implements DuressVault {
  _FakeVault(this.session);
  final DuressSession session;

  @override
  Future<DuressSession> unlock(String pin) async => session;
}

class _RejectingVault implements DuressVault {
  @override
  Future<DuressSession> unlock(String pin) async {
    throw const FormatException('invalid PIN');
  }
}

class _FakeSession implements DuressSession {
  _FakeSession({this.readFailure, this.storageKeyFailure});
  final Object? readFailure;
  final Object? storageKeyFailure;
  bool closed = false;

  @override
  Future<List<int>> readProfile() async {
    if (readFailure != null) throw readFailure!;
    return [1, 2, 3];
  }

  @override
  Future<List<int>> readStorageKey() async {
    if (storageKeyFailure != null) throw storageKeyFailure!;
    return [4, 5, 6];
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakeWorkspace implements LocalDuressWorkspace {
  _FakeWorkspace({this.failure});
  final Object? failure;
  bool opened = false;
  List<int>? profile;
  List<int>? storageKey;
  List<int>? profileInput;
  List<int>? storageKeyInput;

  @override
  Future<void> open({
    required List<int> profile,
    required List<int> storageKey,
  }) async {
    profileInput = profile;
    storageKeyInput = storageKey;
    if (failure != null) throw failure!;
    opened = true;
    // The workspace must copy what it needs into its own protected store.
    this.profile = List<int>.from(profile);
    this.storageKey = List<int>.from(storageKey);
  }
}
