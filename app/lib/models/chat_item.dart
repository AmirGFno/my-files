/// Decryption state of one message in the chat.
enum ItemState { pending, ready, failed }

/// One encrypted message as received from the host, plus its decrypted text.
class ChatItem {
  ChatItem({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.timestamp,
    required this.iv,
    required this.ciphertext,
    required this.mac,
  });

  factory ChatItem.fromJson(Map<String, dynamic> json) {
    return ChatItem(
      id: json['id'] as String,
      senderId: json['senderId'] as String,
      senderName: json['senderName'] as String,
      timestamp: json['timestamp'] as int,
      iv: json['iv'] as String,
      ciphertext: json['ciphertext'] as String,
      mac: json['mac'] as String,
    );
  }

  final String id;
  final String senderId;
  final String senderName;
  final int timestamp;
  final String iv;
  final String ciphertext;
  final String mac;

  ItemState state = ItemState.pending;
  String? text;

  String get timeLabel {
    final time = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
