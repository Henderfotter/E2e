import 'package:flutter/material.dart';
import 'features/auth/auth_gate.dart';
import 'theme/gost_theme.dart';

class GostApp extends StatelessWidget {
  const GostApp({super.key, required this.isConfigured});
  final bool isConfigured;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Gost',
    debugShowCheckedModeBanner: false,
    theme: GostTheme.dark,
    home: isConfigured ? const AuthGate() : const SetupRequiredScreen(),
  );
}

class SetupRequiredScreen extends StatelessWidget {
  const SetupRequiredScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.shield_moon_outlined, size: 56, color: GostTheme.accent),
              const SizedBox(height: 18),
              const Text('Gost', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Text('Appen behöver anslutas till ett Supabase-projekt och en Gost-reläserver innan konton och meddelanden kan användas.',
                textAlign: TextAlign.center),
              const SizedBox(height: 20),
              const Text('Bygg med dessa tre värden:', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              const SelectableText('SUPABASE_URL\nSUPABASE_PUBLISHABLE_KEY\nGOST_RELAY_URL',
                style: TextStyle(fontFamily: 'monospace', color: GostTheme.accent)),
              const SizedBox(height: 12),
              const Text('De ska anges som --dart-define vid APK-bygget. Lägg aldrig in en service_role-nyckel i appen.',
                style: TextStyle(color: GostTheme.muted)),
            ]),
          ),
        ),
      ),
    ),
  );
}
