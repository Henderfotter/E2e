import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../../theme/gost_theme.dart';
import '../../../security/gost_runtime.dart';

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
  bool _refreshing = false;
  bool _refreshQueued = false;
  bool _sending = false;
  bool _verifying = false;
  bool _verified = false;
  String? _error;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _formatSafetyNumber(String value) {
    final chunks = <String>[];
    for (var i = 0; i < value.length; i += 5) {
      chunks.add(value.substring(i, i + 5 > value.length ? value.length : i + 5));
    }
    return chunks.join(' ');
  }

  Future<bool> _confirmPeer(PeerVerificationProposal proposal, {required bool outgoing}) async {
    if (_verifying) return false;
    _verifying = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Verifiera säkerhetsnummer'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Jämför numret med ${widget.contactName} via ett separat, betrott sätt – till exempel personligen eller via ett annat säkert samtal.'),
              const SizedBox(height: 16),
              SelectableText(_formatSafetyNumber(proposal.safetyNumber),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
              const SizedBox(height: 12),
              const Text('Godkänn bara om båda enheterna visar exakt samma nummer.',
                style: TextStyle(color: GostTheme.muted, fontSize: 12)),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Inte verifierat')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Numret stämmer')),
          ],
        ),
      );
      if (accepted == true) {
        if (outgoing) {
          await GostRuntime.instance.confirmOutgoing(proposal);
        } else {
          await GostRuntime.instance.approveIncoming(proposal);
        }
        return true;
      }
      GostRuntime.instance.discardProposal(proposal);
      return false;
    } finally {
      _verifying = false;
    }
  }

  Future<void> _refresh() async {
    // The timer, manual refresh and post-send refresh can overlap. Serialize
    // inbox processing so one ciphertext/pre-key is never handled twice.
    if (_verifying) return;
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    try {
      final proposals = await GostRuntime.instance.receive();
      for (final proposal in proposals) {
        if (!mounted) return;
        final approved = await _confirmPeer(proposal, outgoing: false);
        if (!approved) continue;
        // The original ciphertext remains in the relay until its retention
        // period expires; fetch again now that the identity is trusted.
        await GostRuntime.instance.receive();
      }
      final saved = await GostRuntime.instance.messages(widget.contactId);
      final verified = await GostRuntime.instance.isPeerVerified(widget.contactId);
      if (!mounted) return;
      setState(() {
        _messages = saved;
        _loading = false;
        _error = null;
        _verified = verified;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() { _loading = false; _error = error.toString(); });
    } finally {
      _refreshing = false;
      if (_refreshQueued && mounted) {
        _refreshQueued = false;
        unawaited(_refresh());
      }
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() { _sending = true; _error = null; });
    try {
      late final bool delivered;
      try {
        delivered = await GostRuntime.instance.send(widget.contactId, text);
      } on PeerVerificationRequired catch (verification) {
        final accepted = await _confirmPeer(verification.proposal, outgoing: true);
        if (!accepted) {
          throw StateError('Säkerhetsnumret verifierades inte. Inget meddelande skickades.');
        }
        delivered = await GostRuntime.instance.send(widget.contactId, text);
      }
      _controller.clear();
      final saved = await GostRuntime.instance.messages(widget.contactId);
      if (mounted) setState(() => _messages = saved);
      if (!delivered && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Meddelandet är krypterat och sparat på enheten. Det skickas automatiskt när reläanslutningen återkommer.'),
          ),
        );
      }
      await _refresh();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Meddelandet skickades inte: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _time(dynamic value) {
    final date = DateTime.fromMillisecondsSinceEpoch(value as int).toLocal();
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: const BackButton(),
      titleSpacing: 0,
      title: Row(children: [
        CircleAvatar(radius: 18, backgroundColor: GostTheme.accent.withValues(alpha: 0.15),
          child: Text(widget.contactName.substring(0, 1).toUpperCase(),
            style: const TextStyle(color: GostTheme.accent, fontSize: 14))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.contactName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Text(_verified ? 'Signal · verifierad identitet' : 'Signal · identitet ej verifierad',
            style: const TextStyle(fontSize: 11, color: GostTheme.muted)),
        ])),
      ]),
      actions: [IconButton(tooltip: 'Uppdatera', onPressed: _refresh, icon: const Icon(Icons.refresh))],
    ),
    body: Column(children: [
      Container(margin: const EdgeInsets.fromLTRB(16, 8, 16, 4), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: GostTheme.accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.lock_outline, color: GostTheme.accent, size: 15),
          const SizedBox(width: 7),
          Flexible(child: Text(_verified
            ? 'Signal-kryptering aktiv · säkerhetsnummer verifierat'
            : 'Verifiera säkerhetsnumret innan du skickar känsliga uppgifter.',
            style: const TextStyle(color: GostTheme.accent, fontSize: 11))),
        ])),
      if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 11))),
      Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) :
        _messages.isEmpty ? const Center(child: Text('Inga meddelanden ännu. Skriv ett nedan.')) :
        ListView.builder(controller: _scroll, padding: const EdgeInsets.all(16),
          itemCount: _messages.length, itemBuilder: (context, index) {
            final message = _messages[index];
            final mine = message['isMine'] as bool? ?? false;
            return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: mine ? const Color(0xFF245C4B) : GostTheme.surface,
                  borderRadius: BorderRadius.only(topLeft: const Radius.circular(17),
                    topRight: const Radius.circular(17),
                    bottomLeft: Radius.circular(mine ? 17 : 4),
                    bottomRight: Radius.circular(mine ? 4 : 17))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(message['text'] as String),
                  const SizedBox(height: 4),
                  Text(_time(message['createdAt']), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                  if (message['deliveryState'] == 'pending') ...[
                    const SizedBox(height: 2),
                    const Text('Väntar på reläanslutning',
                      style: TextStyle(color: Colors.white60, fontSize: 9)),
                  ],
                ]),
              ),
            );
          })),
      SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          Expanded(child: TextField(controller: _controller, textCapitalization: TextCapitalization.sentences,
            minLines: 1, maxLines: 5, onSubmitted: (_) => _send(),
            decoration: const InputDecoration(hintText: 'Skriv ett krypterat meddelande…',
              contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 12)))),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _loading || _sending ? null : _send,
            style: IconButton.styleFrom(backgroundColor: GostTheme.accent, foregroundColor: GostTheme.background),
            icon: _sending ? const SizedBox(width: 18, height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_upward_rounded)),
        ]))),
    ]),
  );
}
