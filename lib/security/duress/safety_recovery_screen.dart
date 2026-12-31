import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/gost_theme.dart';
import 'safety_recovery_backup.dart';
import 'safety_recovery_backup_service.dart';

class SafetyRecoveryScreen extends StatefulWidget {
  const SafetyRecoveryScreen({super.key});

  @override
  State<SafetyRecoveryScreen> createState() => _SafetyRecoveryScreenState();
}

class _SafetyRecoveryScreenState extends State<SafetyRecoveryScreen> {
  final _existingKey = TextEditingController();
  final _confirmation = TextEditingController();
  String? _generatedKey;
  String? _message;
  int? _generation;
  bool _busy = false;

  @override
  void dispose() {
    _existingKey.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _generate() {
    final bytes = SafetyRecoveryKey.generateBytes();
    final value = SafetyRecoveryKey.encode(bytes);
    bytes.fillRange(0, bytes.length, 0);
    setState(() {
      _generatedKey = value;
      _confirmation.clear();
      _message = null;
    });
  }

  Future<void> _upload(String rawKey) async {
    if (_busy) return;
    Uint8List? key;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      key = SafetyRecoveryKey.decode(rawKey);
      final service = SafetyRecoveryBackupService.instance;
      final generation = await service.uploadCurrentProfile(recoveryKey: key);
      final verified = await service.downloadAndDecrypt(recoveryKey: key);
      if (verified.generation != generation) {
        verified.records.clear();
        throw StateError('The uploaded backup could not be verified.');
      }
      verified.records.clear();
      if (!mounted) return;
      setState(() {
        _generation = generation;
        _message = 'Krypterad återställningsbackup sparad (version $generation).';
        _generatedKey = null;
        _confirmation.clear();
        _existingKey.clear();
      });
    } catch (_) {
      if (mounted) {
        setState(() => _message =
            'Backupen kunde inte sparas. Kontrollera nyckeln och anslutningen och försök igen.');
      }
    } finally {
      if (key != null) key.fillRange(0, key.length, 0);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmGenerated() async {
    final generated = _generatedKey;
    if (generated == null) return;
    if (_confirmation.text.trim().toLowerCase() != generated) {
      setState(() => _message = 'Bekräftelsen stämmer inte med den genererade nyckeln.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ersätt tidigare backupnyckel?'),
        content: const Text(
          'En ny nyckel ersätter den tidigare krypterade backupen. Den gamla Safety Recovery Key kan då inte längre öppna den senaste backupen. Kontrollera att du har sparat den nya nyckeln utanför telefonen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Avbryt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Jag har sparat nyckeln'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _upload(generated);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Safety Recovery Key')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.key_outlined, size: 48, color: GostTheme.accent),
          const SizedBox(height: 16),
          const Text(
            'Separat återställningsnyckel',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          const Text(
            'Den här 256-bitarsnyckeln är separat från din vanliga kontoåterställningsnyckel. '
            'Den krypterar en kopia av Signal-identiteten och profilens lokala data innan backupen skickas. '
            'Supabase får bara krypterad data. Gost sparar inte Safety Recovery Key åt dig.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          const Text(
            'Spara nyckeln utanför telefonen. Om du tappar den går backupen inte att dekryptera. '
            'Panikradering är fortfarande avstängd tills återställning på en annan enhet är verifierad.',
            style: TextStyle(color: GostTheme.muted),
          ),
          const SizedBox(height: 16),
          const Text(
            'Utvecklingsstatus: backupens SQL-migration och serverfunktion finns ännu bara i GitHub-grenen och är inte driftsatta i Supabase. Den här skärmen kan därför inte spara en live-backup förrän backend är aktiverad.',
            style: TextStyle(color: Colors.orangeAccent),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (_generatedKey != null) ...[
            const Text('Din nya Safety Recovery Key', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SelectableText(
              _generatedKey!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 16, letterSpacing: 1.1),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _generatedKey!));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Nyckeln kopierades.')),
                  );
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Kopiera nyckel'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _confirmation,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(labelText: 'Skriv in nyckeln igen för att bekräfta'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _confirmGenerated,
              child: Text(_busy ? 'Krypterar backup…' : 'Bekräfta och skapa backup'),
            ),
          ] else ...[
            TextField(
              controller: _existingKey,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(
                labelText: 'Använd befintlig Safety Recovery Key',
                hintText: '64 hextecken',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : () => _upload(_existingKey.text),
              child: Text(_busy ? 'Krypterar backup…' : 'Skapa ny krypterad backup'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _generate,
              icon: const Icon(Icons.vpn_key_outlined),
              label: const Text('Generera en ny Safety Recovery Key'),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 16),
            Text(_message!, textAlign: TextAlign.center,
                style: TextStyle(color: _generation != null ? GostTheme.accent : Colors.redAccent)),
          ],
        ],
      ),
    ),
  );
}
