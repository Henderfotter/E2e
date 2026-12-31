enum MessageStatus { sending, sent, delivered, read }
class ChatMessage {
  const ChatMessage({required this.id, required this.text, required this.createdAt, required this.isMine, this.status = MessageStatus.sent});
  final String id;
  final String text;
  final DateTime createdAt;
  final bool isMine;
  final MessageStatus status;
}
