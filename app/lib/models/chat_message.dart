/// A single chat message as received from the host.
class ChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final DateTime time;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.time,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final ts = json['timestamp'];
    return ChatMessage(
      id: json['id'] as String,
      senderId: (json['senderId'] ?? '') as String,
      senderName: json['senderName'] as String,
      text: json['text'] as String,
      time: DateTime.fromMillisecondsSinceEpoch(
        ts is int ? ts : DateTime.now().millisecondsSinceEpoch,
      ).toLocal(),
    );
  }

  /// Local time formatted as HH:mm.
  String get timeLabel {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
