import 'package:material_ui/material_ui.dart';

class LocalResetWrongPinException implements Exception {}

class LocalDataResetDialog extends StatefulWidget {
  const LocalDataResetDialog({
    super.key,
    required this.onConfirm,
  });

  final Future<void> Function(String pin) onConfirm;

  @override
  State<LocalDataResetDialog> createState() => _LocalDataResetDialogState();
}

class _LocalDataResetDialogState extends State<LocalDataResetDialog> {
  final _pin = TextEditingController();
  bool _backupConfirmed = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_backupConfirmed || _pin.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirm(_pin.text);
      _pin.clear();
      if (mounted) Navigator.of(context).pop();
    } on LocalResetWrongPinException {
      _pin.clear();
      if (mounted) setState(() => _error = 'Fel PIN för den öppna profilen.');
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Åtgärden kunde inte slutföras. Kontrollera appens status och försök igen.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rensa lokal Gost-data'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Detta raderar lokal Gost-data, nycklar, sessioner och chattdata på den här telefonen. '
            'Det raderar inte ditt Gost-konto eller kopior som redan finns på andra enheter eller hos mottagare.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Kontrollera att du har en fungerande backup, eller att du accepterar att lokal data går förlorad.',
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _backupConfirmed,
            onChanged: _busy
                ? null
                : (value) => setState(() => _backupConfirmed = value ?? false),
            title: const Text('Jag har verifierat backupen eller accepterar dataförlusten.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          TextField(
            controller: _pin,
            obscureText: true,
            keyboardType: TextInputType.number,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Bekräfta med PIN för öppen profil'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(
        onPressed: _busy || !_backupConfirmed || _pin.text.isEmpty ? null : _submit,
        child: Text(_busy ? 'Raderar…' : 'Radera lokala data'),
      ),
    ],
  );
}
