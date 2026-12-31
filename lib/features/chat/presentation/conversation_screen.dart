import 'package:flutter/material.dart';
import '../../../theme/gost_theme.dart';
import '../domain/chat_message.dart';

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key, required this.contactName});
  final String contactName;
  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}
class _ConversationScreenState extends State<ConversationScreen> {
  final _controller = TextEditingController();
  final _messages = <ChatMessage>[
    ChatMessage(id: '1', text: 'Hej! Hur är läget?', createdAt: DateTime.now(), isMine: false),
    ChatMessage(id: '2', text: 'Bara bra, tack! 😊', createdAt: DateTime.now(), isMine: true),
    ChatMessage(id: '3', text: 'Vi hörs senare!', createdAt: DateTime.now(), isMine: false),
  ];
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() => _messages.add(ChatMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(), text: text,
      createdAt: DateTime.now(), isMine: true, status: MessageStatus.sending,
    )));
    _controller.clear();
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: const BackButton(), titleSpacing: 0,
      title: Row(children: [
        CircleAvatar(radius: 18, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
          child: Text(widget.contactName.substring(0, 1).toUpperCase(), style: const TextStyle(color: GostTheme.accent, fontSize: 14))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.contactName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const Text('Samtal', style: TextStyle(fontSize: 11, color: GostTheme.muted)),
        ])),
      ]),
      actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.call_outlined)), IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert))],
    ),
    body: Column(children: [
      Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: GostTheme.accent.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
        child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.lock_outline, color: GostTheme.accent, size: 15), SizedBox(width: 7),
          Flexible(child: Text('Kryptering implementeras i del 3', style: TextStyle(color: GostTheme.accent, fontSize: 11))),
        ]),
      ),
      Expanded(child: ListView.builder(
        padding: const EdgeInsets.all(16), itemCount: _messages.length,
        itemBuilder: (context, index) {
          final message = _messages[index];
          final time = message.createdAt.hour.toString().padLeft(2, '0') + ':' + message.createdAt.minute.toString().padLeft(2, '0');
          return Align(
            alignment: message.isMine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
              margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: message.isMine ? const Color(0xFF245C4B) : GostTheme.surface,
                borderRadius: BorderRadius.only(topLeft: const Radius.circular(17), topRight: const Radius.circular(17),
                  bottomLeft: Radius.circular(message.isMine ? 17 : 4), bottomRight: Radius.circular(message.isMine ? 4 : 17)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(message.text), const SizedBox(height: 4),
                Text(time, style: const TextStyle(color: Colors.white60, fontSize: 10)),
              ]),
            ),
          );
        },
      )),
      SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          IconButton(onPressed: () {}, icon: const Icon(Icons.add_circle_outline)),
          Expanded(child: TextField(
            controller: _controller, textCapitalization: TextCapitalization.sentences,
            minLines: 1, maxLines: 5, onSubmitted: (_) => _send(),
            decoration: const InputDecoration(hintText: 'Skriv ett meddelande…', contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
          )),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _send,
            style: IconButton.styleFrom(backgroundColor: GostTheme.accent, foregroundColor: GostTheme.background),
            icon: const Icon(Icons.arrow_upward_rounded)),
        ]),
      )),
    ]),
  );
}
