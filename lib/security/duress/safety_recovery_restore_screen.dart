import 'package:material_ui/material_ui.dart';

import '../../theme/gost_theme.dart';

class SafetyRecoveryRestoreScreen extends StatefulWidget {
  const SafetyRecoveryRestoreScreen({
    super.key,
    required this.onRestore,
    required this.onStartFresh,
  });

  final Future<void> Function(String recoveryKey) onRestore;
  final Future<void> Function() onStartFresh;

  @override
  State<SafetyRecoveryRestoreScreen> createState() =>
      _SafetyRecoveryRestoreScreenState();
}

class _SafetyRecoveryRestoreScreenState extends State<SafetyRecoveryRestoreScreen> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onRestore(_key.text);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Återställningen misslyckades. Kontrollera Safety Recovery Key och försök igen. Ingen befintlig backup har skrivits över.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startFresh() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Starta med en ny Signal-identitet?'),
        content: const Text(
          'Detta återställer inte gamla krypterade konversationer. Om du har en Safety Recovery Backup bör du återställa den först.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Avbryt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Starta nytt'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onStartFresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'Gost kunde inte starta en ny profil.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Återställ Signal-profil')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.restore, size: 52, color: GostTheme.accent),
          const SizedBox(height: 16),
          const Text(
            'Har du en Safety Recovery Backup?',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          const Text(
            'Återställningen dekrypteras på den här enheten. Servern får aldrig din Safety Recovery Key. '
            'Efter återställning skapar Gost nya signerade och engångsnycklar med högre ID:n innan reläet aktiveras.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          const Text(
            'Utvecklingsstatus: recovery-backendens SQL-migration och Edge Function är ännu inte driftsatta i Supabase. Återställning kan inte slutföras förrän backend är aktiverad.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.orangeAccent),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: const InputDecoration(labelText: 'Safety Recovery Key (64 hextecken)'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _restore,
            child: Text(_busy ? 'Återställer…' : 'Återställ krypterad backup'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : _startFresh,
            child: const Text('Jag har ingen backup – starta nytt'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
    ),
  );
}
