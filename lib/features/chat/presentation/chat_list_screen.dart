import 'package:flutter/material.dart';
import '../../../theme/gost_theme.dart';
import 'conversation_screen.dart';

class ChatListScreen extends StatelessWidget {
  const ChatListScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Gost', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 28)),
      actions: [
        IconButton(tooltip: 'Sök', onPressed: () {}, icon: const Icon(Icons.search_rounded)),
        IconButton(tooltip: 'Inställningar', onPressed: () {}, icon: const Icon(Icons.settings_outlined)),
        const SizedBox(width: 8),
      ],
    ),
    body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: Row(children: [
          const Icon(Icons.shield_moon_outlined, color: GostTheme.accent, size: 18),
          const SizedBox(width: 8),
          Text('PRIVATA SAMTAL', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: GostTheme.accent, letterSpacing: 1.6, fontWeight: FontWeight.bold)),
          const Spacer(),
          const Icon(Icons.circle, color: GostTheme.accent, size: 7),
          const SizedBox(width: 6),
          const Text('Redo', style: TextStyle(color: GostTheme.muted, fontSize: 12)),
        ]),
      ),
      Expanded(child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
        _ChatTile(name: 'Alex', preview: 'Vi hörs senare!', time: '12:42', unread: 2, initials: 'A', onTap: () => _open(context, 'Alex')),
        _ChatTile(name: 'Familjegruppen', preview: 'Sam: Tack för idag ❤️', time: 'Igår', initials: 'F', onTap: () => _open(context, 'Familjegruppen')),
        _ChatTile(name: 'Robin', preview: 'Bilden är jättefin', time: 'Mån', initials: 'R', onTap: () => _open(context, 'Robin')),
      ])),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
        child: Text('Del 1 · Appgrund och gränssnitt', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: GostTheme.muted)),
      ),
    ]),
    floatingActionButton: FloatingActionButton(
      onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ny chatt läggs till i nästa utvecklingssteg.'))),
      child: const Icon(Icons.edit_rounded),
    ),
  );
  static void _open(BuildContext context, String name) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ConversationScreen(contactName: name)));
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.name, required this.preview, required this.time, required this.initials, required this.onTap, this.unread = 0});
  final String name, preview, time, initials;
  final int unread;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    leading: CircleAvatar(radius: 27, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
      child: Text(initials, style: const TextStyle(color: GostTheme.accent, fontWeight: FontWeight.bold))),
    title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Padding(padding: const EdgeInsets.only(top: 5), child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GostTheme.muted))),
    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
      Text(time, style: const TextStyle(color: GostTheme.muted, fontSize: 11)),
      if (unread > 0) ...[
        const SizedBox(height: 7),
        CircleAvatar(radius: 9, backgroundColor: GostTheme.accent, child: Text('$unread', style: const TextStyle(color: GostTheme.background, fontSize: 10, fontWeight: FontWeight.bold))),
      ],
    ]),
  );
}
