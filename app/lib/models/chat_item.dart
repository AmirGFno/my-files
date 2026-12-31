import '../i18n/strings.dart';

/// Decryption state of one message in the chat.
enum ItemState { pending, ready, failed }

/// Delivery state of a message this device sent.
enum SendStatus { sending, sent, failed }

/// A short quote of the message being replied to. Lives inside the encrypted
/// envelope, so the server never sees it.
class ReplyRef {
  const ReplyRef({required this.id, required this.senderName, required this.snippet});

  factory ReplyRef.fromJson(Map<String, dynamic> json) {
    return ReplyRef(
      id: json['id']?.toString() ?? '',
      senderName: json['senderName']?.toString() ?? '',
      snippet: json['snippet']?.toString() ?? '',
    );
  }

  final String id;
  final String senderName;
  final String snippet;

  Map<String, dynamic> toJson() => {'id': id, 'senderName': senderName, 'snippet': snippet};
}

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
  ReplyRef? replyTo;

  /// Only set on messages this device sent.
  SendStatus? sendStatus;

  DateTime get localTime => DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();

  /// `HH:MM`, with Persian digits when the app language is Persian.
  String get timeLabel {
    final t = localTime;
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return localDigits('$h:$m');
  }
}

/// Converts ASCII digits to Persian digits when the app runs in Persian.
String localDigits(String value) {
  if (S.language != 'fa') return value;
  const latin = '0123456789';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  var out = value;
  for (var i = 0; i < 10; i++) {
    out = out.replaceAll(latin[i], persian[i]);
  }
  return out;
}
