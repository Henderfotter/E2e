import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'features/account/presentation/account_screen.dart';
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

  @override
  void initState() {
    super.initState();
    _subscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      if (mounted) setState(() => _signedIn = state.session != null);
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _signedIn ? const ChatListScreen() : const AccountScreen();
}
