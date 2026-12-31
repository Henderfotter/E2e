import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../theme/gost_theme.dart';
import '../../chat/data/local_chat_store.dart';
import '../../../security/duress/safety_recovery_screen.dart';
import '../../../security/duress/local_data_reset_dialog.dart';
import '../../../security/duress/panic_mode_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.onLocalLock,
    this.onEraseLocalData,
  });
  final VoidCallback? onLocalLock;
  final Future<void> Function(String pin)? onEraseLocalData;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _notifications = true;
  bool _loaded = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final data = await LocalChatStore.instance.settings();
    if (!mounted) return;
    setState(() {
      _notifications = data['notifications'] as bool? ?? true;
      _loaded = true;
    });
  }

  Future<void> _save() => LocalChatStore.instance.saveSettings({
    'notifications': _notifications,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Inställningar')),
    body: !_loaded ? const Center(child: CircularProgressIndicator()) : ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('ALLMÄNT'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Aviseringar'),
          subtitle: const Text('Sparar ditt val lokalt. Systemaviseringar kopplas in separat.'),
          value: _notifications,
          onChanged: (value) { setState(() => _notifications = value); _save(); },
        ),
        const Divider(height: 24),
        const _SectionTitle('SÄKERHET'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.key_outlined, color: GostTheme.accent),
          title: const Text('Safety Recovery Key'),
          subtitle: const Text('Skapa en separat krypterad återställningsbackup. Nyckeln sparas inte av Gost.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const SafetyRecoveryScreen()),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_sweep_outlined, color: GostTheme.muted),
          title: const Text('Rensa lokal data'),
          subtitle: const Text('Rensar lokal information på den här telefonen.'),
          onTap: widget.onEraseLocalData == null
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (_) => LocalDataResetDialog(
                      onConfirm: widget.onEraseLocalData!,
                    ),
                  ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.warning_amber_outlined, color: GostTheme.muted),
          title: const Text('Panic Mode'),
          subtitle: const Text('Avstängt tills Safety Recovery har verifierats på en annan fysisk enhet.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const PanicModeScreen()),
          ),
        ),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.lock_outline, color: GostTheme.accent),
          title: Text('Signal Protocol'),
          subtitle: Text('PQXDH och Double Ratchet används för en-till-en-meddelanden. Säkerhetsnummer måste jämföras manuellt.'),
        ),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.key_outlined, color: GostTheme.accent),
          title: Text('Nyckellagring'),
          subtitle: Text('Signal-nycklar, sessioner och chattdata är krypterade separat per lokal vault-profil. Android Keystore skyddar profilnyckeln.'),
        ),
        const SizedBox(height: 24),
        const _SectionTitle('OM GOST'),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.info_outline, color: GostTheme.accent),
          title: Text('Gost'),
          subtitle: Text('Signal-reläintegrering · utvecklingsversion'),
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: () async {
            final lock = widget.onLocalLock;
            if (lock != null) {
              lock();
            } else {
              await Supabase.instance.client.auth.signOut();
              if (context.mounted) Navigator.of(context).popUntil((route) => route.isFirst);
            }
          },
          icon: const Icon(Icons.logout),
          label: const Text('Logga ut'),
        ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: GostTheme.accent, letterSpacing: 1.5, fontWeight: FontWeight.bold)),
  );
}
