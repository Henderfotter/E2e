import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_config.dart';
import '../gost_runtime.dart';
import '../../theme/gost_theme.dart';
import '../../features/auth/auth_gate.dart';
import 'duress_vault_service.dart';
import 'duress_profile_storage_context.dart';
import 'local_data_reset_dialog.dart';

bool _supabaseReady = false;

Future<void> ensureGostSupabase() async {
  if (_supabaseReady) return;
  await Supabase.initialize(
    url: GostAppConfig.supabaseUrl,
    publishableKey: GostAppConfig.supabasePublishableKey,
  );
  _supabaseReady = true;
}

class DuressBootstrapGate extends StatefulWidget {
  const DuressBootstrapGate({super.key});

  @override
  State<DuressBootstrapGate> createState() => _DuressBootstrapGateState();
}

class _DuressBootstrapGateState extends State<DuressBootstrapGate> {
  late final AppLifecycleListener _lifecycle;
  DuressVaultState? _vaultState;
  bool _onlineAuth = false;
  bool _decoyOpen = false;
  bool _busy = false;
  Timer? _idleTimer;
  String? _error;
  int _generation = 0;
  final _pin = TextEditingController();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _onHide);
    _load();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _lifecycle.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final state = await DuressVaultService.instance.inspect();
      if (mounted) setState(() => _vaultState = state);
    } catch (_) {
      if (mounted) setState(() => _error = 'Det lokala skyddet kunde inte läsas. Inga filer har ändrats.');
    }
  }

  void _onHide() {
    _lockToLocalGate();
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    if (!_onlineAuth && !_decoyOpen) return;
    _idleTimer = Timer(const Duration(minutes: 5), _lockToLocalGate);
  }

  void _lockToLocalGate() {
    if (!mounted) return;
    _idleTimer?.cancel();
    _idleTimer = null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _generation++;
    _pin.clear();
    final wasOnline = _onlineAuth;
    setState(() {
      _decoyOpen = false;
      _onlineAuth = false;
      _busy = false;
    });
    DuressProfileStorageContext.instance.clear();
    if (wasOnline) {
      GostRuntime.instance.deactivate();
      if (_supabaseReady) unawaited(_signOutAndReloadVault());
    }
  }

  Future<void> _signOutAndReloadVault() async {
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {
      // The local PIN gate remains in front even if remote sign-out fails.
    }
    await _load();
  }

  Future<void> _confirmLocalReset(String pin) async {
    if (_busy) throw StateError('A local operation is already in progress.');
    final activeBlobName = DuressProfileStorageContext.instance.storageBlobName;
    final result = await DuressVaultService.instance.unlock(pin);
    if (!mounted) {
      result.dispose();
      return;
    }
    if (result.status == DuressUnlockStatus.wrongPin) {
      result.dispose();
      throw LocalResetWrongPinException();
    }

    final sameProfile = result.status == DuressUnlockStatus.opened &&
        result.storageBlobName != null &&
        result.storageBlobName == activeBlobName;
    result.dispose();

    // A different slot can mean the decoy was opened or a panic PIN fired.
    // Never explain that distinction; clear all active material and return to
    // the same local gate for every profile.
    if (!sameProfile) {
      _lockToLocalGate();
      return;
    }

    _idleTimer?.cancel();
    _idleTimer = null;
    final generation = ++_generation;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _pin.clear();
    setState(() {
      _busy = true;
      _vaultState = null;
      _onlineAuth = false;
      _decoyOpen = false;
      _error = null;
    });
    GostRuntime.instance.deactivate(disposeStorage: false);
    await DuressProfileStorageContext.instance.clearAndWait();
    if (_supabaseReady) {
      try {
        await Supabase.instance.client.auth.signOut();
      } catch (_) {
        // Local reset remains local; remote account deletion is never implied.
      }
    }

    try {
      await DuressVaultService.instance.deleteVaultAndLocalData();
      if (!mounted || generation != _generation) return;
      setState(() {
        _vaultState = DuressVaultState.empty;
        _busy = false;
      });
    } catch (_) {
      await _load();
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _error = 'Viss lokal data kunde inte rensas. Försök igen innan du fortsätter.';
        });
      }
      throw StateError('Local profile reset did not complete.');
    }
  }

  Future<void> _startOnlineAuth() async {
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ensureGostSupabase();
      if (!mounted || generation != _generation) return;
      setState(() => _onlineAuth = true);
      _resetIdleTimer();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Kontotjänsten kunde inte startas.');
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _unlock() async {
    if (_busy || _pin.text.isEmpty) return;
    final pin = _pin.text;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    _pin.clear();
    try {
      final result = await DuressVaultService.instance.unlock(pin);
      if (!mounted || generation != _generation) {
        result.dispose();
        return;
      }
      switch (result.status) {
        case DuressUnlockStatus.wrongPin:
          setState(() => _error = 'Fel PIN.');
          break;
        case DuressUnlockStatus.unreadable:
          setState(() => _error = 'Det lokala skyddet kan inte öppnas på den här enheten. Inget har raderats.');
          break;
        case DuressUnlockStatus.unsupportedVersion:
          setState(() => _error = 'Uppdatera Gost innan du öppnar det lokala skyddet.');
          break;
        case DuressUnlockStatus.opened:
          final settings = result.settings ?? const <String, dynamic>{};
          final blobKey = result.blobKey;
          final storageBlobName = result.storageBlobName;
          if (blobKey == null || storageBlobName == null) {
            result.dispose();
            throw StateError('The profile storage key is unavailable.');
          }
          DuressProfileStorageContext.instance.activate(
            blobKey: blobKey,
            storageBlobName: storageBlobName,
          );
          result.dispose();
          if (settings['restore_pending'] == true) {
            final decided = await DuressProfileStorageContext.instance.storage
                .read(key: 'gost.recovery.restore_decided');
            if (decided != 'true') {
              await DuressProfileStorageContext.instance.storage.write(
                key: 'gost.recovery.restore_pending',
                value: 'true',
              );
            }
          }
          if (!mounted || generation != _generation) return;
          if (settings['workspace'] == 'local') {
            setState(() => _decoyOpen = true);
            _resetIdleTimer();
            break;
          }
          final publicId = settings['public_id'];
          if (publicId is! String || publicId.isEmpty) {
            setState(() => _error = 'Kontoprofilen saknar ett Gost-ID. Kontakta support innan du fortsätter.');
            break;
          }
          await ensureGostSupabase();
          if (!mounted || generation != _generation) return;
          final response = await Supabase.instance.client.functions.invoke(
            'gost-accounts',
            body: <String, Object>{
              'action': 'login',
              'public_id': publicId,
              'pin': pin,
            },
          );
          if (!mounted || generation != _generation) return;
          if (response.status < 200 || response.status >= 300) {
            throw StateError('Inloggningen kunde inte verifieras.');
          }
          final data = Map<String, dynamic>.from(response.data as Map);
          final tokenHash = data['token_hash'];
          if (tokenHash is! String || tokenHash.isEmpty) {
            throw StateError('Inloggningen kunde inte slutföras.');
          }
          await Supabase.instance.client.auth.verifyOTP(
            tokenHash: tokenHash,
            type: OtpType.magiclink,
          );
          if (!mounted || generation != _generation) return;
          setState(() => _onlineAuth = true);
          _resetIdleTimer();
      }
    } on PlatformException catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.code == 'device_secret_missing'
            ? 'Enhetens skyddsnyckel saknas. Starta om telefonen och försök igen. Återställ inte eller radera valvet.'
            : 'Enhetens säkra lagring är tillfälligt otillgänglig. Försök igen senare.');
      }
    } catch (_) {
      DuressProfileStorageContext.instance.clear();
      if (mounted && generation == _generation) {
        setState(() => _error = 'Det gick inte att låsa upp profilen. Försök igen.');
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_onlineAuth) {
      return Listener(
        onPointerDown: (_) => _resetIdleTimer(),
        child: AuthGate(
          requireLocalUnlock: _vaultState == DuressVaultState.ready,
          onLocalLock: _lockToLocalGate,
          onLocalVaultCreated: () {
            if (mounted) setState(() => _vaultState = DuressVaultState.ready);
          },
          onEraseLocalData: _confirmLocalReset,
        ),
      );
    }
    if (_decoyOpen) {
      return Listener(
        onPointerDown: (_) => _resetIdleTimer(),
        child: _DecoyWorkspace(
          onLock: _lockToLocalGate,
          onEraseLocalData: _confirmLocalReset,
        ),
      );
    }
    if (_vaultState == null && _error == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_error != null && _vaultState == null) {
      return _MessageScreen(message: _error!, onAction: _load, actionLabel: 'Försök igen');
    }
    switch (_vaultState!) {
      case DuressVaultState.empty:
        return _MessageScreen(
          message: 'Välkommen till Gost. Logga in eller skapa ett konto för att konfigurera den lokala PIN-upplåsningen.',
          onAction: _startOnlineAuth,
          actionLabel: _busy ? 'Startar…' : 'Fortsätt',
          error: _error,
          busy: _busy,
        );
      case DuressVaultState.interrupted:
        return _MessageScreen(
          message: 'En tidigare lokal konfiguration avbröts. Du kan ta bort endast den ofärdiga konfigurationen och börja om. Ett färdigt valv rörs inte.',
          onAction: () async {
            setState(() => _busy = true);
            try {
              await DuressVaultService.instance.discardInterruptedSetup();
              await _load();
            } catch (_) {
              if (mounted) setState(() => _error = 'Den ofärdiga konfigurationen kunde inte tas bort.');
            } finally {
              if (mounted) setState(() => _busy = false);
            }
          },
          actionLabel: 'Ta bort ofärdig konfiguration',
          error: _error,
          busy: _busy,
        );
      case DuressVaultState.ready:
        return _LocalPinScreen(
          controller: _pin,
          busy: _busy,
          error: _error,
          onUnlock: _unlock,
        );
    }
  }
}

class _LocalPinScreen extends StatelessWidget {
  const _LocalPinScreen({
    required this.controller,
    required this.busy,
    required this.error,
    required this.onUnlock,
  });

  final TextEditingController controller;
  final bool busy;
  final String? error;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.shield_moon_outlined, size: 58, color: GostTheme.accent),
                const SizedBox(height: 18),
                const Text('Gost', textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
                const SizedBox(height: 24),
                TextField(
                  controller: controller,
                  obscureText: true,
                  keyboardType: const TextInputType.numberWithOptions(password: true),
                  enableSuggestions: false,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  autofillHints: null,
                  onSubmitted: (_) => onUnlock(),
                  decoration: const InputDecoration(labelText: 'PIN'),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : onUnlock,
                  child: Text(busy ? 'Kontrollerar…' : 'Lås upp'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _MessageScreen extends StatelessWidget {
  const _MessageScreen({
    required this.message,
    required this.onAction,
    required this.actionLabel,
    this.error,
    this.busy = false,
  });

  final String message;
  final Future<void> Function() onAction;
  final String actionLabel;
  final String? error;
  final bool busy;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.shield_moon_outlined, size: 56, color: GostTheme.accent),
                const SizedBox(height: 20),
                const Text('Gost', textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                const SizedBox(height: 16),
                Text(message, textAlign: TextAlign.center),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : () => onAction(),
                  child: Text(busy ? 'Arbetar…' : actionLabel),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A deliberately separate, local-only workspace. It has no Supabase, Signal,
/// relay, notification or analytics dependencies.
class _DecoyWorkspace extends StatelessWidget {
  const _DecoyWorkspace({
    required this.onLock,
    required this.onEraseLocalData,
  });
  final VoidCallback onLock;
  final Future<void> Function(String pin) onEraseLocalData;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Gost'),
      actions: [IconButton(onPressed: onLock, icon: const Icon(Icons.lock_outline))],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const ListTile(
          leading: CircleAvatar(child: Icon(Icons.person_outline)),
          title: Text('Välkommen'),
          subtitle: Text('Din lokala profil är redo.'),
        ),
        const Divider(),
        const Text('Det här är en separat lokal arbetsyta. Inga konton eller meddelanden synkroniseras här.'),
        const SizedBox(height: 24),
        ListTile(
          leading: const Icon(Icons.delete_sweep_outlined),
          title: const Text('Radera lokala Gost-profiler'),
          subtitle: const Text('Samma lokala återställningsåtgärd finns i alla profiler.'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => LocalDataResetDialog(
              onConfirm: onEraseLocalData,
            ),
          ),
        ),
      ],
    ),
  );
}
