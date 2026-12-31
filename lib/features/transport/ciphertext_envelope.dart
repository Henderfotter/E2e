import 'dart:convert';
import 'dart:typed_data';

class CiphertextEnvelope {
  const CiphertextEnvelope({required this.id, required this.senderId, required this.recipientId, required this.ciphertext, required this.createdAt});
  final String id;
  final String senderId;
  final String recipientId;
  final Uint8List ciphertext;
  final DateTime createdAt;

  Map<String, Object> toJson() => {
    'id': id, 'sender_id': senderId, 'recipient_id': recipientId,
    'ciphertext': base64Encode(ciphertext),
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory CiphertextEnvelope.fromJson(Map<String, dynamic> json) {
    final id = json['id'], sender = json['sender_id'], recipient = json['recipient_id'];
    final encoded = json['ciphertext'], created = json['created_at'];
    if (id is! String || sender is! String || recipient is! String || encoded is! String || created is! String) {
      throw const FormatException('Invalid ciphertext envelope.');
    }
    return CiphertextEnvelope(id: id, senderId: sender, recipientId: recipient,
      ciphertext: Uint8List.fromList(base64Decode(encoded)), createdAt: DateTime.parse(created).toUtc());
  }
}
