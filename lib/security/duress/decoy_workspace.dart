import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../features/chat/data/local_chat_store.dart';
import '../../theme/gost_theme.dart';
import 'local_data_reset_dialog.dart';

class DecoyWorkspace extends StatefulWidget {
  const DecoyWorkspace({
    super.key,
    required this.onLock,
    required this.onEraseLocalData,
  });

  final VoidCallback onLock;
  final Future<void> Function(String pin) onEraseLocalData;

  @override
  State<DecoyWorkspace> createState() => _DecoyWorkspaceState();
}

class _DecoyWorkspaceState extends State<DecoyWorkspace> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _contacts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final contacts = await LocalChatStore.instance.contacts();
      if (mounted) { setState(() {
        _contacts = contacts;
        _loading = false;
      }); }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addContact() async {
    final name = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ny kontakt'),
        content: TextField(
          controller: name,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'Namn'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Avbryt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name.text.trim()),
            child: const Text('Spara'),
          ),
        ],
      ),
    );
    name.dispose();
    if (value == null || value.isEmpty) return;
    final random = Random.secure();
    final id = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '${random.nextInt(1 << 32).toRadixString(16)}';
    final updated = [
      ..._contacts,
      <String, dynamic>{
        'id': id,
        'name': value,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      },
    ];
    await LocalChatStore.instance.saveContacts(updated);
    if (mounted) setState(() => _contacts = updated);
  }

  Future<void> _openContact(Map<String, dynamic> contact) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _DecoyConversationScreen(
          contactId: contact['id'] as String,
          contactName: contact['name'] as String,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final visible = _contacts.where((contact) =>
      (contact['name'] as String).toLowerCase().contains(query)).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Gost', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Inställningar',
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _DecoySettingsScreen(
                  onEraseLocalData: widget.onEraseLocalData,
                ),
              ),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            tooltip: 'Lås Gost',
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock_outline),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Sök kontakter',
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                    ? Center(
                        child: Text(
                          query.isEmpty ? 'Inga konversationer ännu.' : 'Inga träffar.',
                          style: const TextStyle(color: GostTheme.muted),
                        ),
                      )
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final contact = visible[index];
                          final name = contact['name'] as String;
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                            leading: CircleAvatar(
                              backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
                              child: Text(
                                name.substring(0, 1).toUpperCase(),
                                style: const TextStyle(color: GostTheme.accent),
                              ),
                            ),
                            title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: const Text('Tryck för att öppna konversationen'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openContact(contact),
                          );
                        },
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addContact,
        child: const Icon(Icons.person_add_alt_1),
      ),
    );
  }
}

class _DecoyConversationScreen extends StatefulWidget {
  const _DecoyConversationScreen({
    required this.contactId,
    required this.contactName,
  });

  final String contactId;
  final String contactName;

  @override
  State<_DecoyConversationScreen> createState() => _DecoyConversationScreenState();
}

class _DecoyConversationScreenState extends State<_DecoyConversationScreen> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _messages = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final messages = await LocalChatStore.instance.messages(widget.contactId);
      if (mounted) setState(() => _messages = messages);
    } catch (_) {}
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    if (text.isEmpty) return;
    _composer.clear();
    final updated = [
      ..._messages,
      <String, dynamic>{
        'id': DateTime.now().microsecondsSinceEpoch.toString(),
        'text': text,
        'isMe': true,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      },
    ];
    await LocalChatStore.instance.saveMessages(widget.contactId, updated);
    if (!mounted) return;
    setState(() => _messages = updated);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.contactName)),
    body: Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            itemCount: _messages.length,
            itemBuilder: (context, index) {
              final message = _messages[index];
              final isMe = message['isMe'] == true;
              return Align(
                alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 300),
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isMe ? GostTheme.accent.withValues(alpha: 0.2) : GostTheme.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(message['text'] as String? ?? ''),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _composer,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(hintText: 'Skriv ett meddelande'),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _send,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _DecoySettingsScreen extends StatelessWidget {
  const _DecoySettingsScreen({required this.onEraseLocalData});

  final Future<void> Function(String pin) onEraseLocalData;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Inställningar')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const ListTile(
          leading: Icon(Icons.notifications_outlined),
          title: Text('Aviseringar'),
          subtitle: Text('Hantera aviseringar'),
        ),
        const ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text('Sekretess'),
          subtitle: Text('Lås och integritet'),
        ),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: const Text('Rensa lokal data'),
          subtitle: const Text('Rensar lokal information på den här telefonen.'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => LocalDataResetDialog(
              onConfirm: onEraseLocalData,
            ),
          ),
        ),
      ],
    ),
  );
}
