import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../theme/gost_theme.dart';
import '../../security/gost_runtime.dart';
import '../chat/presentation/chat_list_screen.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final client = Supabase.instance.client;
    return StreamBuilder<AuthState>(
      stream: client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ?? client.auth.currentSession;
        if (session == null) return const AuthScreen();
        return _SignedInBootstrap(userId: session.user.id);
      },
    );
  }
}

class _SignedInBootstrap extends StatefulWidget {
  const _SignedInBootstrap({required this.userId});
  final String userId;
  @override
  State<_SignedInBootstrap> createState() => _SignedInBootstrapState();
}

class _SignedInBootstrapState extends State<_SignedInBootstrap> {
  late Future<void> _activation;
  @override
  void initState() {
    super.initState();
    _activation = GostRuntime.instance.activate(widget.userId);
  }
  @override
  void didUpdateWidget(covariant _SignedInBootstrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _activation = GostRuntime.instance.activate(widget.userId);
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _activation,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.hasError) {
        return Scaffold(
          appBar: AppBar(title: const Text('Gost kunde inte starta')),
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.cloud_off_outlined, size: 42, color: GostTheme.accent),
              const SizedBox(height: 16),
              Text('${snapshot.error}', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => setState(() => _activation = GostRuntime.instance.activate(widget.userId)),
                child: const Text('Försök igen'),
              ),
              TextButton(
                onPressed: () => Supabase.instance.client.auth.signOut(),
                child: const Text('Logga ut'),
              ),
            ]),
          ),
        );
      }
      return ChatListScreen(userId: widget.userId);
    },
  );
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _createAccount = false;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (_createAccount) {
        final result = await auth.signUp(email: _email.text.trim(), password: _password.text);
        if (result.session == null && mounted) {
          setState(() => _notice = 'Kontot är skapat. Bekräfta e-postadressen och logga sedan in.');
        }
      } else {
        await auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.shield_moon_outlined, color: GostTheme.accent, size: 56),
              const SizedBox(height: 18),
              const Text('Gost', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(_createAccount ? 'Skapa ett konto' : 'Logga in säkert',
                textAlign: TextAlign.center, style: const TextStyle(color: GostTheme.muted)),
              const SizedBox(height: 28),
              TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                autocorrect: false, decoration: const InputDecoration(labelText: 'E-post')),
              const SizedBox(height: 12),
              TextField(controller: _password, obscureText: true,
                decoration: const InputDecoration(labelText: 'Lösenord')),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ],
              if (_notice != null) ...[
                const SizedBox(height: 12),
                Text(_notice!, style: const TextStyle(color: GostTheme.accent)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Vänta…' : _createAccount ? 'Skapa konto' : 'Logga in'),
              ),
              TextButton(
                onPressed: _busy ? null : () => setState(() { _createAccount = !_createAccount; _error = null; _notice = null; }),
                child: Text(_createAccount ? 'Jag har redan ett konto' : 'Skapa nytt konto'),
              ),
            ]),
          ),
        ),
      ),
    ),
  );
}
