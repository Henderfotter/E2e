import 'package:flutter/material.dart';
import '../../../theme/gost_theme.dart';
import '../data/local_chat_store.dart';
import 'conversation_screen.dart';
import '../../settings/presentation/settings_screen.dart';
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});
  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}
class _ChatListScreenState extends State<ChatListScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _contacts = [];
  bool _loading = true;
  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  Future<void> _load() async {
    final contacts = await LocalChatStore.instance.contacts();
    if (!mounted) return;
    setState(() { _contacts = contacts; _loading = false; });
  }
  Future<void> _addContact() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Ny kontakt'),
      content: TextField(controller: controller, autofocus: true, maxLength: 40,
        decoration: const InputDecoration(hintText: 'Namn')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Avbryt')),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Lägg till')),
      ],
    ));
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final updated = [..._contacts, {'id': id, 'name': name, 'createdAt': DateTime.now().millisecondsSinceEpoch}];
    await LocalChatStore.instance.saveContacts(updated);
    if (mounted) setState(() => _contacts = updated);
  }
  Future<void> _deleteContact(Map<String, dynamic> contact) async {
    final updated = _contacts.where((c) => c['id'] != contact['id']).toList();
    await LocalChatStore.instance.saveContacts(updated);
    if (mounted) setState(() => _contacts = updated);
  }
  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final visible = _contacts.where((c) => (c['name'] as String).toLowerCase().contains(query)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Gost', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 28)),
        actions: [
          IconButton(tooltip: 'Inställningar', onPressed: () => Navigator.push(context,
            MaterialPageRoute<void>(builder: (_) => const SettingsScreen())), icon: const Icon(Icons.settings_outlined)),
          const SizedBox(width: 8),
        ]),
      body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 14), child: Row(children: [
          const Icon(Icons.shield_moon_outlined, color: GostTheme.accent, size: 18), const SizedBox(width: 8),
          Text('PRIVATA SAMTAL', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: GostTheme.accent,
            letterSpacing: 1.6, fontWeight: FontWeight.bold)),
          const Spacer(), const Icon(Icons.circle, color: GostTheme.accent, size: 7), const SizedBox(width: 6),
          const Text('Lokalt läge', style: TextStyle(color: GostTheme.muted, fontSize: 12)),
        ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: TextField(
          controller: _search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Sök kontakter'))),
        const SizedBox(height: 8),
        Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) :
          visible.isEmpty ? Center(child: Text(query.isEmpty ? 'Inga kontakter ännu. Lägg till din första kontakt.' :
            'Inga kontakter matchar sökningen.', textAlign: TextAlign.center)) :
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
                  content: Text('Vill du ta bort ' + name + ' från kontaktlistan?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Avbryt')),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ta bort')),
                  ],
                )) ?? false,
                onDismissed: (_) => _deleteContact(contact),
                child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  leading: CircleAvatar(radius: 26, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
                    child: Text(name.substring(0, 1).toUpperCase(), style: const TextStyle(color: GostTheme.accent, fontWeight: FontWeight.bold))),
                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Öppna konversation', style: TextStyle(color: GostTheme.muted)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) =>
                    ConversationScreen(contactId: contact['id'] as String, contactName: name))),
                ),
              );
            })),
        Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
          child: Text('Del 2 · Kontakter och lokal lagring',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: GostTheme.muted))),
      ]),
      floatingActionButton: FloatingActionButton(onPressed: _addContact, child: const Icon(Icons.person_add_alt_1)),
    );
  }
}
