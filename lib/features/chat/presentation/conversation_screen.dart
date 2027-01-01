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
  final _scrollController = ScrollController();
  final _messages = <ChatMessage>[
    ChatMessage(id: '1', text: 'Hej! Hur är läget?', createdAt: DateTime.now().subtract(const Duration(minutes: 8)), isMine: false),
    ChatMessage(id: '2', text: 'Bara bra, tack! 😊', createdAt: DateTime.now().subtract(const Duration(minutes: 6)), isMine: true),
    ChatMessage(id: '3', text: 'Vi hörs senare!', createdAt: DateTime.now().subtract(const Duration(minutes: 4)), isMine: false),
  ];

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) {\n      return;\n    }
    setState(() => _messages.add(ChatMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: text,
      createdAt: DateTime.now(),
      isMine: true,
      status: MessageStatus.sending,
    )));
    _controller.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: const BackButton(),
      titleSpacing: 0,
      title: Row(children: [
        CircleAvatar(
          radius: 19,
          backgroundColor: GostTheme.accent.withValues(alpha: .13),
          child: Text(widget.contactName.substring(0, 1).toUpperCase(),
              style: const TextStyle(color: GostTheme.accent, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 11),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.contactName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          const Row(children: [
            Icon(Icons.circle, color: GostTheme.accent, size: 6),
            SizedBox(width: 5),
            Text('Tillgänglig', style: TextStyle(fontSize: 10, color: GostTheme.muted)),
          ]),
        ])),
      ]),
      actions: [
        IconButton(onPressed: () {}, icon: const Icon(Icons.call_outlined, size: 20)),
        IconButton(onPressed: () {}, icon: const Icon(Icons.more_horiz_rounded)),
        const SizedBox(width: 5),
      ],
    ),
    body: Column(children: [
      Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: BoxDecoration(
          color: GostTheme.accent.withValues(alpha: .07),
          border: Border.all(color: GostTheme.accent.withValues(alpha: .12)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(children: [
          Icon(Icons.lock_outline_rounded, color: GostTheme.accent, size: 16),
          SizedBox(width: 9),
          Expanded(child: Text('Privat konversation · Kryptering är ännu inte aktiverad',
              style: TextStyle(color: GostTheme.accent, fontSize: 10, fontWeight: FontWeight.w600))),
        ]),
      ),
      Expanded(child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        itemCount: _messages.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) return const Padding(
            padding: EdgeInsets.only(bottom: 22),
            child: Center(child: Text('IDAG', style: TextStyle(color: GostTheme.muted, fontSize: 9, letterSpacing: 2, fontWeight: FontWeight.w800))),
          );
          final message = _messages[index - 1];
          final time = '${message.createdAt.hour.toString().padLeft(2, '0')}:${message.createdAt.minute.toString().padLeft(2, '0')}';
          return Align(
            alignment: message.isMine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(15, 11, 13, 8),
              decoration: BoxDecoration(
                color: message.isMine ? GostTheme.accentDeep : GostTheme.surface,
                border: Border.all(color: message.isMine ? GostTheme.accentDeep : GostTheme.line.withValues(alpha: .7)),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18), topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(message.isMine ? 18 : 5),
                  bottomRight: Radius.circular(message.isMine ? 5 : 18),
                ),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(message.text, style: const TextStyle(fontSize: 14, height: 1.35)),
                const SizedBox(height: 5),
                Text(time, style: const TextStyle(color: Colors.white60, fontSize: 9)),
              ]),
            ),
          );
        },
      )),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _ComposerButton(icon: Icons.add_rounded, onTap: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Bilagor kommer i ett senare steg.')))),
            const SizedBox(width: 8),
            Expanded(child: TextField(
              controller: _controller,
              textCapitalization: TextCapitalization.sentences,
              minLines: 1,
              maxLines: 5,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Skriv ett meddelande…',
                contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
                filled: true,
                fillColor: GostTheme.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
              ),
            )),
            const SizedBox(width: 8),
            SizedBox(
              height: 48, width: 48,
              child: IconButton.filled(
                onPressed: _send,
                style: IconButton.styleFrom(backgroundColor: GostTheme.accent, foregroundColor: GostTheme.background),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
            ),
          ]),
        ),
      ),
    ]),
  );
}

class _ComposerButton extends StatelessWidget {
  const _ComposerButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: GostTheme.surface,
    borderRadius: BorderRadius.circular(17),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(17),
      child: SizedBox(width: 48, height: 48, child: Icon(icon, color: GostTheme.muted)),
    ),
  );
}
