import 'package:material_ui/material_ui.dart';

import '../../theme/gost_theme.dart';

class DuressVaultSetupScreen extends StatefulWidget {
  const DuressVaultSetupScreen({
    super.key,
    required this.publicId,
    required this.onCreate,
  });

  final String publicId;
  final Future<void> Function(String primaryPin, String decoyPin) onCreate;

  @override
  State<DuressVaultSetupScreen> createState() => _DuressVaultSetupScreenState();
}

class _DuressVaultSetupScreenState extends State<DuressVaultSetupScreen> {
  final _primary = TextEditingController();
  final _primaryRepeat = TextEditingController();
  final _decoy = TextEditingController();
  final _decoyRepeat = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _primary.dispose();
    _primaryRepeat.dispose();
    _decoy.dispose();
    _decoyRepeat.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final primary = _primary.text;
    final decoy = _decoy.text;
    if (!RegExp(r'^\d{6,10}$').hasMatch(primary) ||
        !RegExp(r'^\d{6,10}$').hasMatch(decoy)) {
      setState(() => _error = 'Båda PIN-koderna måste vara 6–10 siffror.');
      return;
    }
    if (primary != _primaryRepeat.text || decoy != _decoyRepeat.text) {
      setState(() => _error = 'PIN-koderna stämmer inte överens.');
      return;
    }
    if (primary == decoy) {
      setState(() => _error = 'PIN-koderna måste vara olika.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onCreate(primary, decoy);
    } catch (_) {
      if (mounted) setState(() => _error = 'Det gick inte att skapa det lokala skyddet. Försök igen.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _pinField(TextEditingController controller, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      obscureText: true,
      keyboardType: const TextInputType.numberWithOptions(password: true),
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Skydda Gost lokalt')),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.shield_moon_outlined, size: 52, color: GostTheme.accent),
                const SizedBox(height: 16),
                const Text('Skapa lokal upplåsning',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                Text('Gost-ID: ${widget.publicId}', textAlign: TextAlign.center),
                const SizedBox(height: 20),
                const Text('Primär PIN', style: TextStyle(fontWeight: FontWeight.bold)),
                _pinField(_primary, 'Samma PIN som ditt Gost-konto'),
                _pinField(_primaryRepeat, 'Upprepa primär PIN'),
                const SizedBox(height: 8),
                const Text('Decoy-PIN', style: TextStyle(fontWeight: FontWeight.bold)),
                _pinField(_decoy, 'Separat PIN för den lokala profilen'),
                _pinField(_decoyRepeat, 'Upprepa decoy-PIN'),
                const SizedBox(height: 8),
                const Text(
                  'Decoy-profilen lagras lokalt och startar inte Supabase, Signal eller reläanslutningen. '
                  'Den innehåller ännu bara en separat lokal arbetsyta. Panikradering är inte aktiverad.',
                  style: TextStyle(color: GostTheme.muted),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'Skapar…' : 'Skapa lokalt skydd'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
