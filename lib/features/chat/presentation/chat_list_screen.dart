import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../theme/gost_theme.dart';
import 'conversation_screen.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final _searchController = TextEditingController();
  String _filter = 'Alla';
  int _tab = 0;

  final _chats = const [
    _ChatData('Alex', 'Vi hörs senare!', '12:42', 'A', 2, true, true),
    _ChatData('Familjegruppen', 'Sam: Tack för idag ❤️', 'Igår', 'F', 0, false, false),
    _ChatData('Robin', 'Bilden är jättefin', 'Mån', 'R', 0, true, false),
    _ChatData('Mira', 'Skickade en bild', 'Sön', 'M', 0, false, false),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchController.text.toLowerCase();
    final visible = _chats.where((chat) {
      final matchesQuery = chat.name.toLowerCase().contains(query) ||
          chat.preview.toLowerCase().contains(query);
      final matchesFilter = _filter == 'Alla' ||
          (_filter == 'Olästa' && chat.unread > 0) ||
          (_filter == 'Grupper' && !chat.isDirect);
      return matchesQuery && matchesFilter;
    }).toList();

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: GostTheme.accent.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: GostTheme.accent.withValues(alpha: .18)),
                    ),
                    child: const Icon(Icons.blur_on_rounded, color: GostTheme.accent, size: 25),
                  ),
                  const SizedBox(width: 12),
                  const Text('gost', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -1.2)),
                  const Spacer(),
                  _HeaderButton(icon: Icons.qr_code_2_rounded, onTap: () => _notice('QR-funktionen kommer i nästa steg.')),
                  const SizedBox(width: 9),
                  _HeaderButton(icon: Icons.logout_rounded, onTap: () async { await Supabase.instance.client.auth.signOut(); }),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 3, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Dina samtal', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w700, letterSpacing: -.8)),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: GostTheme.accent.withValues(alpha: .09), borderRadius: BorderRadius.circular(30)),
                    child: const Row(children: [
                      Icon(Icons.circle, size: 7, color: GostTheme.accent),
                      SizedBox(width: 6),
                      Text('PRIVATA SAMTAL', style: TextStyle(fontSize: 9, color: GostTheme.accent, fontWeight: FontWeight.w800, letterSpacing: 1)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 7),
                const Text('En lugnare plats för dina meddelanden.', style: TextStyle(color: GostTheme.muted, fontSize: 13)),
                const SizedBox(height: 20),
                TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'Sök personer och meddelanden',
                    prefixIcon: Icon(Icons.search_rounded, color: GostTheme.muted),
                    contentPadding: EdgeInsets.symmetric(vertical: 15),
                  ),
                ),
                const SizedBox(height: 15),
                Row(children: [
                  _FilterChip(label: 'Alla', selected: _filter == 'Alla', onTap: () => setState(() => _filter = 'Alla')),
                  const SizedBox(width: 8),
                  _FilterChip(label: 'Olästa', selected: _filter == 'Olästa', onTap: () => setState(() => _filter = 'Olästa')),
                  const SizedBox(width: 8),
                  _FilterChip(label: 'Grupper', selected: _filter == 'Grupper', onTap: () => setState(() => _filter = 'Grupper')),
                ]),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(23, 0, 23, 10),
              child: Row(children: [
                const Text('SENASTE', style: TextStyle(color: GostTheme.muted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.8)),
                const Spacer(),
                Text('${visible.length} samtal', style: const TextStyle(color: GostTheme.muted, fontSize: 11)),
              ]),
            ),
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('Inga samtal hittades', style: TextStyle(color: GostTheme.muted)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                      itemCount: visible.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 5),
                      itemBuilder: (context, index) {
                        final chat = visible[index];
                        return _ChatTile(chat: chat, onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => ConversationScreen(contactName: chat.name)),
                        ));
                      },
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _notice('Skapa ny chatt kommer i nästa utvecklingssteg.'),
        backgroundColor: GostTheme.accent,
        foregroundColor: GostTheme.background,
        icon: const Icon(Icons.add_comment_rounded),
        label: const Text('Ny chatt', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        backgroundColor: GostTheme.surface,
        indicatorColor: GostTheme.accent.withValues(alpha: .13),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Chattar'),
          NavigationDestination(icon: Icon(Icons.people_outline_rounded), selectedIcon: Icon(Icons.people_rounded), label: 'Kontakter'),
          NavigationDestination(icon: Icon(Icons.shield_outlined), selectedIcon: Icon(Icons.shield_rounded), label: 'Säkerhet'),
        ],
      ),
    );
  }

  void _notice(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class _ChatData {
  const _ChatData(this.name, this.preview, this.time, this.initial, this.unread, this.online, this.isDirect);
  final String name, preview, time, initial;
  final int unread;
  final bool online, isDirect;
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: GostTheme.surface,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(width: 42, height: 42, child: Icon(icon, size: 19, color: GostTheme.muted)),
    ),
  );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(30),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 9),
      decoration: BoxDecoration(
        color: selected ? GostTheme.accent : GostTheme.surface,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(label, style: TextStyle(color: selected ? GostTheme.background : GostTheme.muted, fontSize: 12, fontWeight: FontWeight.w700)),
    ),
  );
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat, required this.onTap});
  final _ChatData chat;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: chat.unread > 0 ? GostTheme.surfaceRaised : GostTheme.surface.withValues(alpha: .62),
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
        child: Row(children: [
          Stack(children: [
            CircleAvatar(
              radius: 25,
              backgroundColor: GostTheme.accent.withValues(alpha: .12),
              child: Text(chat.initial, style: const TextStyle(color: GostTheme.accent, fontWeight: FontWeight.w800, fontSize: 17)),
            ),
            if (chat.online)
              Positioned(right: 0, bottom: 0, child: Container(
                width: 12, height: 12,
                decoration: BoxDecoration(color: GostTheme.accent, shape: BoxShape.circle, border: Border.all(color: GostTheme.surface, width: 2)),
              )),
          ]),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(chat.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 5),
            Text(chat.preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GostTheme.muted, fontSize: 12)),
          ])),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(chat.time, style: TextStyle(color: chat.unread > 0 ? GostTheme.accent : GostTheme.muted, fontSize: 10, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            if (chat.unread > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: GostTheme.accent, borderRadius: BorderRadius.circular(20)),
                child: Text('${chat.unread}', style: const TextStyle(color: GostTheme.background, fontSize: 10, fontWeight: FontWeight.w900)),
              )
            else
              const Icon(Icons.done_all_rounded, size: 15, color: GostTheme.muted),
          ]),
        ]),
      ),
    ),
  );
}
