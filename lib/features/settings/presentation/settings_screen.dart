import 'package:flutter/material.dart';
import '../../../theme/gost_theme.dart';
import '../../chat/data/local_chat_store.dart';
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}
class _SettingsScreenState extends State<SettingsScreen> {
  bool _notifications = true;
  bool _biometricLock = false;
  bool _loaded = false;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final data = await LocalChatStore.instance.settings();
    if (!mounted) return;
    setState(() {
      _notifications = data['notifications'] as bool? ?? true;
      _biometricLock = data['biometricLock'] as bool? ?? false;
      _loaded = true;
    });
  }
  Future<void> _save() => LocalChatStore.instance.saveSettings({
    'notifications': _notifications, 'biometricLock': _biometricLock,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Inställningar')),
    body: !_loaded ? const Center(child: CircularProgressIndicator()) : ListView(
      padding: const EdgeInsets.all(16), children: [
        const _SectionTitle('ALLMÄNT'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Aviseringar'),
          subtitle: const Text('Spara ditt val på den här enheten'), value: _notifications,
          onChanged: (value) { setState(() => _notifications = value); _save(); }),
        const Divider(height: 24),
        const _SectionTitle('INTEGRITET'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Biometriskt applås'),
          subtitle: const Text('Endast inställningsval – låsfunktionen aktiveras senare'), value: _biometricLock,
          onChanged: (value) { setState(() => _biometricLock = value); _save(); }),
        const SizedBox(height: 24),
        const _SectionTitle('OM GOST'),
        const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.info_outline, color: GostTheme.accent),
          title: Text('Gost'), subtitle: Text('Version 0.2.0 · Del 2')),
        const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.lock_outline, color: GostTheme.accent),
          title: Text('Krypteringsstatus'), subtitle: Text('Signal Protocol är inte aktiverat ännu. Det planeras i del 3.')),
      ]),
  );
}
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: GostTheme.accent, letterSpacing: 1.5, fontWeight: FontWeight.bold)));
}
