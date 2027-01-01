import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'features/account/presentation/account_screen.dart';
import 'features/chat/data/signal_storage_runtime.dart';
import 'features/chat/presentation/chat_list_screen.dart';
import 'theme/gost_theme.dart';

class GostApp extends StatelessWidget {
  const GostApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Gost',
        debugShowCheckedModeBanner: false,
        theme: GostTheme.dark,
        home: const _AuthGate(),
      );
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  late final StreamSubscription<AuthState> _subscription;
  bool _signedIn = Supabase.instance.client.auth.currentSession != null;
  Future<SignalStorageRuntime>? _storageFuture;

  @override
  void initState() {
    super.initState();
    if (_signedIn) _storageFuture = SignalStorageRuntime.open();
    _subscription =
        Supabase.instance.client.auth.onAuthStateChange.listen(_onAuthChange);
  }

  void _onAuthChange(AuthState state) {
    final signedIn = state.session != null;
    if (signedIn == _signedIn) return;

    setState(() {
      _signedIn = signedIn;
      // Keep the one database connection alive across sign-out/sign-in
      // transitions so two runtimes cannot race on the same SQLCipher file.
      if (signedIn) _storageFuture ??= SignalStorageRuntime.open();
    });
  }

  void _closeStorage(Future<SignalStorageRuntime>? future) {
    if (future == null) return;
    unawaited(() async {
      try {
        await (await future).close();
      } catch (_) {
        // A failed initialization has no open database to close.
      }
    }());
  }

  @override
  void dispose() {
    _subscription.cancel();
    _closeStorage(_storageFuture);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_signedIn) return const AccountScreen();

    final storageFuture = _storageFuture;
    if (storageFuture == null) return const _StorageLoading();

    return FutureBuilder<SignalStorageRuntime>(
      future: storageFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _StorageLoading();
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return _StorageUnavailable(
            onSignOut: () => Supabase.instance.client.auth.signOut(),
          );
        }
        // Opening and validating SQLCipher plus platform key/rollback state is
        // a prerequisite for showing any chat surface.
        return const ChatListScreen();
      },
    );
  }
}

class _StorageLoading extends StatelessWidget {
  const _StorageLoading();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Öppnar säker lagring…'),
            ],
          ),
        ),
      );
}

class _StorageUnavailable extends StatelessWidget {
  const _StorageUnavailable({required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 42),
                  const SizedBox(height: 18),
                  const Text(
                    'Säker lagring kan inte öppnas',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Chattar är blockerade för att skydda dina Signal-nycklar '
                    'och meddelanden. Logga ut och försök igen senare. '
                    'Om problemet kvarstår ska appdata inte återställas eller '
                    'raderas utan en säker återställningsprocess.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 22),
                  FilledButton(
                    onPressed: onSignOut,
                    child: const Text('Logga ut'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
