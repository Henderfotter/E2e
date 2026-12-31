import 'package:flutter/material.dart';
import '../../../theme/gost_theme.dart';
import '../data/local_chat_store.dart';
class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key, required this.contactId, required this.contactName});
  final String contactId;
  final String contactName;
  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}
class _ConversationScreenState extends State<ConversationScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _controller.dispose(); _scroll.dispose(); super.dispose(); }
  Future<void> _load() async {
    final saved = await LocalChatStore.instance.messages(widget.contactId);
    if (!mounted) return;
    setState(() { _messages = saved; _loading = false; });
  }
  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final message = {'id': DateTime.now().microsecondsSinceEpoch.toString(), 'text': text,
      'createdAt': DateTime.now().millisecondsSinceEpoch, 'isMine': true};
    final updated = [..._messages, message];
    setState(() { _messages = updated; _controller.clear(); });
    await LocalChatStore.instance.saveMessages(widget.contactId, updated);
    if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent + 100,
      duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }
  String _time(dynamic value) {
    final date = DateTime.fromMillisecondsSinceEpoch(value as int);
    return date.hour.toString().padLeft(2, '0') + ':' + date.minute.toString().padLeft(2, '0');
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: const BackButton(), titleSpacing: 0,
      title: Row(children: [
        CircleAvatar(radius: 18, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
          child: Text(widget.contactName.substring(0, 1).toUpperCase(), style: const TextStyle(color: GostTheme.accent, fontSize: 14))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.contactName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const Text('Sparas på enheten', style: TextStyle(fontSize: 11, color: GostTheme.muted)),
        ])),
      ])),
    body: Column(children: [
      Container(margin: const EdgeInsets.fromLTRB(16, 8, 16, 4), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: GostTheme.accent.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
        child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.info_outline, color: GostTheme.accent, size: 15), SizedBox(width: 7),
          Flexible(child: Text('Lokala testmeddelanden – inte skickade eller krypterade',
            style: TextStyle(color: GostTheme.accent, fontSize: 11))),
        ])),
      Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) :
        _messages.isEmpty ? const Center(child: Text('Inga meddelanden ännu. Skriv ett nedan.')) :
        ListView.builder(controller: _scroll, padding: const EdgeInsets.all(16), itemCount: _messages.length,
          itemBuilder: (context, index) {
            final message = _messages[index];
            final mine = message['isMine'] as bool? ?? true;
            return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: mine ? const Color(0xFF245C4B) : GostTheme.surface,
                  borderRadius: BorderRadius.only(topLeft: const Radius.circular(17), topRight: const Radius.circular(17),
                    bottomLeft: Radius.circular(mine ? 17 : 4), bottomRight: Radius.circular(mine ? 4 : 17))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(message['text'] as String), const SizedBox(height: 4),
                  Text(_time(message['createdAt']), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                ])));
          })),
      SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          Expanded(child: TextField(controller: _controller, textCapitalization: TextCapitalization.sentences,
            minLines: 1, maxLines: 5, onSubmitted: (_) => _send(),
            decoration: const InputDecoration(hintText: 'Skriv ett meddelande…',
              contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 12)))),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _loading ? null : _send,
            style: IconButton.styleFrom(backgroundColor: GostTheme.accent, foregroundColor: GostTheme.background),
            icon: const Icon(Icons.arrow_upward_rounded)),
        ]))),
    ]),
  );
}
