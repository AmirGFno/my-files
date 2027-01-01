import 'dart:typed_data';

import '../i18n/strings.dart';

/// Decryption state of one message in the chat.
/// `deleted`: removed for everyone or for this device (placeholder or hidden).
/// `unavailable`: a file that is not kept on this device.
enum ItemState { pending, ready, failed, deleted, unavailable }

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

/// A file sent inside a message. Bytes live only in memory.
class FileRef {
  const FileRef({required this.name, required this.mime, required this.size, required this.bytes});

  final String name;
  final String mime;
  final int size;
  final Uint8List bytes;

  String get extension {
    final dot = name.lastIndexOf('.');
    return dot < 0 || dot == name.length - 1 ? '' : name.substring(dot + 1).toLowerCase();
  }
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
    this.senderCode,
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
      senderCode: json['senderCode'] as String?,
    )..transferId = json['transferId'] as String?;
  }

  /// The encrypted record as saved on this device (no plain text).
  Map<String, dynamic> toJson() => {
        'id': id,
        'senderId': senderId,
        'senderName': senderName,
        'timestamp': timestamp,
        'iv': iv,
        'ciphertext': ciphertext,
        'mac': mac,
        if (senderCode != null) 'senderCode': senderCode,
        if (transferId != null) 'transferId': transferId,
      };

  final String id;
  final String senderId;
  /// The sender's permanent user code (null for messages from older apps).
  final String? senderCode;
  final String senderName;
  final int timestamp;
  final String iv;
  final String ciphertext;
  final String mac;

  ItemState state = ItemState.pending;
  String? text;
  FileRef? file;
  ReplyRef? replyTo;

  /// Hidden only on this device (not sent anywhere).
  bool hiddenHere = false;

  /// Only set on messages this device sent.
  SendStatus? sendStatus;

  /// Chunked files: the transfer the bytes arrive under.
  String? transferId;

  /// Chunked files: name, type and size, from the encrypted envelope.
  String? fileName;
  String? fileMime;
  int fileSize = 0;

  /// Optional text sent with a file or image. Kept inside the encrypted envelope.
  String? caption;

  /// Progress of a chunked transfer still in progress (0..1). Null when none.
  double? transferProgress;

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

/// Best-effort MIME type from a file name (used only for display and preview).
String mimeForName(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'bmp' => 'image/bmp',
    'pdf' => 'application/pdf',
    'txt' || 'log' || 'csv' => 'text/plain',
    'md' => 'text/markdown',
    'json' => 'application/json',
    'zip' => 'application/zip',
    'mp3' => 'audio/mpeg',
    'wav' => 'audio/wav',
    'ogg' => 'audio/ogg',
    'mp4' => 'video/mp4',
    'mkv' => 'video/x-matroska',
    _ => 'application/octet-stream',
  };
}

/// Extensions shown as text in the preview dialog.
const Set<String> kTextExtensions = {
  'txt', 'md', 'log', 'csv', 'json', 'xml', 'yaml', 'yml', 'ini', 'cfg', 'html', 'css', 'js', 'ts', 'py', 'dart', 'sh', 'bat',
};

/// Extensions shown as an image in the bubble and lightbox.
const Set<String> kImageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

/// Human-readable size: `512 B`, `12.5 KB`, `1.00 MB` (Persian digits in fa).
String formatFileSize(int bytes) {
  if (bytes < 1024) return localDigits('$bytes B');
  if (bytes < 1024 * 1024) return localDigits('${(bytes / 1024).toStringAsFixed(1)} KB');
  return localDigits('${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB');
}
