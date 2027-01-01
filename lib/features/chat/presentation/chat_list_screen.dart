import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../theme/gost_theme.dart';
import '../../../security/gost_runtime.dart';
import '../data/local_chat_store.dart';
import 'conversation_screen.dart';
import '../../settings/presentation/settings_screen.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({
    super.key,
    required this.userId,
    this.onLocalLock,
    this.onEraseLocalData,
  });
  final String userId;
  final VoidCallback? onLocalLock;
  final Future<void> Function(String pin)? onEraseLocalData;
  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _contacts = [];
  bool _loading = true;
  bool _directoryReady = false;
  bool _retryingDirectory = false;

  @override
  void initState() {
    super.initState();
    _directoryReady = GostRuntime.instance.isDirectoryReady;
    _load();
  }

  Future<void> _retryDirectory() async {
    if (_retryingDirectory) return;
    setState(() => _retryingDirectory = true);
    try {
      await GostRuntime.instance.ensureDirectoryReady();
      if (mounted) setState(() => _directoryReady = true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gost kunde inte ansluta till nyckelrelät: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _retryingDirectory = false);
    }
  }
  @override
  void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _load() async {
    final contacts = await LocalChatStore.instance.contacts();
    if (!mounted) { return; }
    setState(() { _contacts = contacts; _loading = false; });
  }

  Future<void> _addContact() async {
    final nameController = TextEditingController();
    final idController = TextEditingController();
    final value = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Lägg till Gost-kontakt'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nameController, autofocus: true, maxLength: 40,
            decoration: const InputDecoration(labelText: 'Namn')),
          const SizedBox(height: 8),
          TextField(controller: idController, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Kontaktens konto-ID')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Avbryt')),
          FilledButton(onPressed: () => Navigator.pop(context, {
            'name': nameController.text.trim(), 'id': idController.text.trim(),
          }), child: const Text('Lägg till')),
        ],
      ),
    );
    nameController.dispose();
    idController.dispose();
    if (value == null || value['name']!.isEmpty || value['id']!.isEmpty) return;
    final id = value['id']!;
    if (id.length < 8 || id.length > 128 || id == widget.userId) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ange ett giltigt konto-ID som tillhör en annan användare.')),
        );
      }
      return;
    }
    if (_contacts.any((contact) => contact['id'] == id)) return;
    final updated = [..._contacts, {
      'id': id, 'name': value['name']!, 'createdAt': DateTime.now().millisecondsSinceEpoch,
    }];
    await LocalChatStore.instance.saveContacts(updated);
    if (mounted) setState(() => _contacts = updated);
  }

  Future<void> _deleteContact(Map<String, dynamic> contact) async {
    final updated = _contacts.where((item) => item['id'] != contact['id']).toList();
    await LocalChatStore.instance.saveContacts(updated);
    if (mounted) setState(() => _contacts = updated);
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final visible = _contacts.where((contact) =>
      (contact['name'] as String).toLowerCase().contains(query) ||
      (contact['id'] as String).toLowerCase().contains(query)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gost', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 28)),
        actions: [
          IconButton(tooltip: 'Inställningar', onPressed: () => Navigator.push(context,
            MaterialPageRoute<void>(builder: (_) => SettingsScreen(
              onLocalLock: widget.onLocalLock,
              onEraseLocalData: widget.onEraseLocalData,
            ))), icon: const Icon(Icons.settings_outlined)),
          IconButton(
            tooltip: 'Lås Gost',
            onPressed: widget.onLocalLock ?? () => Supabase.instance.client.auth.signOut(),
            icon: const Icon(Icons.lock_outline),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 14), child: Row(children: [
          const Icon(Icons.shield_moon_outlined, color: GostTheme.accent, size: 18),
          const SizedBox(width: 8),
          Text('PRIVATA SAMTAL', style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: GostTheme.accent, letterSpacing: 1.6, fontWeight: FontWeight.bold)),
          const Spacer(),
          Icon(Icons.circle, color: _directoryReady ? GostTheme.accent : Colors.orangeAccent, size: 7),
          const SizedBox(width: 6),
          Flexible(child: Text(
            _directoryReady ? 'Ansluten' : 'Lokalt läge · relä ej anslutet',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: GostTheme.muted, fontSize: 12),
          )),
          if (!_directoryReady) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Försök ansluta till relät',
              visualDensity: VisualDensity.compact,
              onPressed: _retryingDirectory ? null : _retryDirectory,
              icon: _retryingDirectory
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, size: 17),
            ),
          ],
        ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: InkWell(
          onTap: () => Clipboard.setData(ClipboardData(text: widget.userId)),
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
            Expanded(child: Text('Ditt konto-ID: ${widget.userId}',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: GostTheme.muted, fontSize: 11))),
            const Icon(Icons.copy, size: 14, color: GostTheme.muted),
          ])),
        )),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: TextField(
          controller: _search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Sök kontakter'))),
        const SizedBox(height: 8),
        Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) :
          visible.isEmpty ? Center(child: Text(query.isEmpty
            ? 'Inga kontakter ännu. Lägg till någon med personens konto-ID.'
            : 'Inga kontakter matchar sökningen.', textAlign: TextAlign.center)) :
          ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: visible.length,
            itemBuilder: (context, index) {
              final contact = visible[index];
              final name = contact['name'] as String;
              return Dismissible(
                key: ValueKey(contact['id']), direction: DismissDirection.endToStart,
                background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 24),
                  decoration: BoxDecoration(color: Colors.red.shade900, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.delete_outline, color: Colors.white)),
                confirmDismiss: (_) async => await showDialog<bool>(context: context, builder: (context) => AlertDialog(
                  title: const Text('Ta bort kontakt?'),
                  content: Text('Vill du ta bort $name från kontaktlistan?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Avbryt')),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ta bort')),
                  ],
                )) ?? false,
                onDismissed: (_) => _deleteContact(contact),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  leading: CircleAvatar(radius: 26, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
                    child: Text(name.substring(0, 1).toUpperCase(),
                      style: const TextStyle(color: GostTheme.accent, fontWeight: FontWeight.bold))),
                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(contact['id'] as String, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: GostTheme.muted, fontSize: 11)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) =>
                    ConversationScreen(contactId: contact['id'] as String, contactName: name))),
                ),
              );
            })),
        Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
          child: Text('Signal · Krypterad meddelandetransport',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: GostTheme.muted))),
      ]),
      floatingActionButton: FloatingActionButton(onPressed: _addContact, child: const Icon(Icons.person_add_alt_1)),
    );
  }
}
