import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../theme/gost_theme.dart';
import '../data/gost_account_service.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _publicIdController = TextEditingController();
  final _pinController = TextEditingController();
  late final GostAccountService _accounts;
  bool _isRegistering = false;
  bool _isBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _accounts = GostAccountService(Supabase.instance.client);
  }

  @override
  void dispose() {
    _publicIdController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinController.text.trim();
    if (!RegExp(r'^\d{6,10}$').hasMatch(pin)) {
      setState(() => _error = 'PIN-koden måste innehålla 6–10 siffror.');
      return;
    }
    if (!_isRegistering && _publicIdController.text.trim().isEmpty) {
      setState(() => _error = 'Ange ditt Gost-ID.');
      return;
    }

    setState(() {
      _isBusy = true;
      _error = null;
    });

    try {
      final result = _isRegistering
          ? await _accounts.register(pin)
          : await _accounts.login(
              publicId: _publicIdController.text,
              pin: pin,
            );
      if (!mounted) return;
      _pinController.clear();
      if (_isRegistering && result.recoveryKey != null) {
        await _showRecoveryKey(result.publicId, result.recoveryKey!);
        final tokenHash = result.tokenHash;
        if (tokenHash != null) await _accounts.establishSession(tokenHash);
      }
    } on GostAccountException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Ett oväntat fel uppstod. Försök igen.');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showRecoveryKey(String publicId, String recoveryKey) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: GostTheme.surface,
        title: const Text('Spara din återställningsnyckel'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Ditt Gost-ID: $publicId',
                style: const TextStyle(
                    color: GostTheme.accent, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            const Text(
              'Nyckeln visas bara nu. Spara den på en säker plats. '
              'Den behövs om du glömmer din PIN-kod.',
              style: TextStyle(color: GostTheme.muted, height: 1.4),
            ),
            const SizedBox(height: 14),
            SelectableText(
              recoveryKey,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                letterSpacing: .5,
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: recoveryKey));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Nyckeln kopierades.')),
                  );
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Kopiera nyckel'),
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Jag har sparat nyckeln'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(26, 34, 26, 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: GostTheme.accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: GostTheme.accent.withValues(alpha: .2),
                        ),
                      ),
                      child: const Icon(Icons.blur_on_rounded,
                          color: GostTheme.accent, size: 34),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'gost',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _isRegistering ? 'Skapa ditt privata konto' : 'Välkommen tillbaka',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: GostTheme.muted, fontSize: 14),
                  ),
                  const SizedBox(height: 34),
                  if (!_isRegistering) ...[
                    const _FieldLabel('GOST-ID'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _publicIdController,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        hintText: 'GOST-XXXXXXXXXX',
                        prefixIcon: Icon(Icons.alternate_email_rounded),
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                  const _FieldLabel('PIN-KOD'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _pinController,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 10,
                    decoration: InputDecoration(
                      hintText: _isRegistering ? '6–10 siffror' : 'Din PIN-kod',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      counterText: '',
                    ),
                    onSubmitted: (_) => _isBusy ? null : _submit(),
                  ),
                  if (_isRegistering) ...[
                    const SizedBox(height: 9),
                    const Text(
                      'Ditt Gost-ID och en återställningsnyckel skapas automatiskt.',
                      style: TextStyle(color: GostTheme.muted, fontSize: 11, height: 1.4),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!,
                        style: const TextStyle(color: Color(0xFFFF8B8B), fontSize: 12)),
                  ],
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _isBusy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: GostTheme.accent,
                        foregroundColor: GostTheme.background,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _isBusy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _isRegistering ? 'Skapa konto' : 'Logga in',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextButton(
                    onPressed: _isBusy
                        ? null
                        : () => setState(() {
                              _isRegistering = !_isRegistering;
                              _error = null;
                            }),
                    child: Text(
                      _isRegistering
                          ? 'Har du redan ett konto? Logga in'
                          : 'Nytt på Gost? Skapa konto',
                      style: const TextStyle(color: GostTheme.accent),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.shield_outlined,
                          color: GostTheme.muted, size: 14),
                      SizedBox(width: 7),
                      Text(
                        'Dina uppgifter skyddas av Gosts kontotjänst',
                        style: TextStyle(color: GostTheme.muted, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Text(
        label,
        style: const TextStyle(
          color: GostTheme.muted,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.5,
        ),
      );
}
