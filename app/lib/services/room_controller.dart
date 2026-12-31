import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../i18n/strings.dart';
import '../models/chat_item.dart';
import 'crypto_service.dart';
import 'ws_service.dart';

/// Whether this device has the room key yet.
enum KeyState { exchanging, ready, failed }

/// Whether this device has been accepted into the room by the host.
enum JoinState { joining, joined, failed }

/// Seconds to wait for the host to answer join_room.
const Duration kJoinTimeout = Duration(seconds: 8);

/// Seconds to wait for a wrapped key before the UI offers a retry.
const Duration kKeyTimeout = Duration(seconds: 15);

/// Seconds to wait for the host to echo our own message back.
const Duration kSendTimeout = Duration(seconds: 10);

/// Same cap as the host keeps.
const int kMaxMessages = 100;

/// Largest file that can be sent (before encryption).
const int kMaxFileBytes = 10 * 1024 * 1024;

class RoomMember {
  const RoomMember({
    required this.clientId,
    required this.name,
    required this.publicKey,
    this.isOwner = false,
  });

  factory RoomMember.fromJson(Map<String, dynamic> json) {
    return RoomMember(
      clientId: json['clientId'] as String,
      name: json['name']?.toString() ?? '',
      publicKey: json['publicKey'] as String,
      isOwner: json['isOwner'] == true,
    );
  }

  final String clientId;
  final String name;
  final String publicKey;
  final bool isOwner;
}

/// A one-off notice for the chat screen (snackbar), optionally closing the room.
class RoomEvent {
  const RoomEvent(this.message, {this.roomClosed = false});

  final String message;
  final bool roomClosed;
}

/// Chat state and end-to-end encryption logic for one open room.
///
/// Flow: join_room -> room_joined. If nobody else holds the key (keyHolderId
/// is null) this device creates it at once. Otherwise it waits for a
/// wrapped_key from the holder, and can ask again with key_request.
///
/// The room key exists only in this object's memory. It is dropped when the
/// user leaves or the room is deleted.
class RoomController extends ChangeNotifier {
  RoomController({required this.ws, required this.crypto, required this.roomId}) {
    _sub = ws.messages.listen(_onMessage);
    _sendJoin();
  }

  final WsService ws;
  final CryptoService crypto;
  final String roomId;

  final Map<String, RoomMember> members = {};
  final List<ChatItem> messages = [];
  /// Current room name (the host can rename the room). Empty until joined.
  String name = '';
  /// True when this room's owner connection is the one talking to the host.
  bool isOwner = false;
  JoinState joinState = JoinState.joining;
  KeyState keyState = KeyState.exchanging;
  String? joinError;
  bool closed = false;

  final StreamController<RoomEvent> _events = StreamController<RoomEvent>.broadcast();
  final Random _random = Random.secure();
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _joinTimer;
  Timer? _keyTimeout;
  final Map<String, Timer> _sendTimers = {};
  SecretKey? _roomKey;
  bool _disposed = false;

  Stream<RoomEvent> get events => _events.stream;

  String? get selfId => ws.clientId;

  bool get joined => joinState == JoinState.joined;

  bool get canSend => joined && !closed && keyState == KeyState.ready && _roomKey != null;

  /// Member count including this device; never below one once joined.
  int get memberCount => members.isEmpty ? (joined ? 1 : 0) : members.length;

  // ---------------------------------------------------------------- join

  void _sendJoin() {
    joinState = JoinState.joining;
    joinError = null;
    _joinTimer?.cancel();
    _joinTimer = Timer(kJoinTimeout, () {
      if (joinState == JoinState.joining) _failJoin(S.t('joinTimeout'));
    });
    final token = ws.ownerTokens[roomId];
    final sent = ws.send({
      'type': 'join_room',
      'roomId': roomId,
      'publicKey': crypto.publicKeyB64,
      if (token != null) 'ownerToken': token,
    });
    if (!sent) _failJoin(S.t('notConnected'));
    _changed();
  }

  /// Sends join_room again after a failed or timed-out join.
  void retryJoin() {
    if (closed) return;
    _sendJoin();
  }

  void _failJoin(String reason) {
    _joinTimer?.cancel();
    joinState = JoinState.failed;
    joinError = reason;
    _changed();
  }

  // ------------------------------------------------------------ messages

  void _onMessage(Map<String, dynamic> msg) {
    if (_disposed) return;
    final type = msg['type'];
    if (type == 'error') {
      final text = msg['message']?.toString() ?? S.t('connectFailed');
      if (joinState == JoinState.joining) {
        _failJoin(text);
      } else {
        _emit(RoomEvent(text));
      }
      return;
    }
    if (msg['roomId'] != roomId) return;

    switch (type) {
      case 'room_joined':
        _onJoined(msg);
      case 'member_joined':
        _onMemberJoined(msg);
      case 'member_left':
        _onMemberLeft(msg);
      case 'wrapped_key':
        _onWrappedKey(msg);
      case 'key_request':
        _onKeyRequest(msg);
      case 'message':
        _onIncoming(msg);
      case 'room_deleted':
        _close();
      case 'room_renamed':
        name = msg['name']?.toString() ?? name;
        _changed();
      case 'member_kicked':
        _onKicked(msg);
    }
  }

  Future<void> _onJoined(Map<String, dynamic> msg) async {
    try {
      _joinTimer?.cancel();
      members.clear();
      final rawMembers = msg['members'];
      if (rawMembers is List) {
        for (final raw in rawMembers) {
          if (raw is Map) {
            final member = RoomMember.fromJson(raw.cast<String, dynamic>());
            members[member.clientId] = member;
          }
        }
      }
      // The host always lists us. Still, never show a room with no members.
      final me = selfId;
      if (me != null && !members.containsKey(me)) {
        members[me] = RoomMember(clientId: me, name: '', publicKey: crypto.publicKeyB64);
      }

      final rawHistory = msg['history'];
      final history = rawHistory is List
          ? rawHistory.whereType<Map>().map((m) => ChatItem.fromJson(m.cast<String, dynamic>())).toList()
          : <ChatItem>[];
      messages
        ..clear()
        ..addAll(history);

      final roomName = msg['name'];
      if (roomName is String && roomName.isNotEmpty) name = roomName;
      isOwner = msg['isOwner'] == true;

      joinState = JoinState.joined;
      joinError = null;

      final keyHolderId = msg['keyHolderId'] as String?;
      if (keyHolderId == null) {
        // Nobody else holds the key: this device creates it right away.
        await _createKey();
      } else if (_roomKey == null) {
        _awaitKey();
      }
      await _decryptPending();
    } catch (_) {
      _failJoin(S.t('joinFailed'));
      return;
    }
    _changed();
  }

  void _onMemberJoined(Map<String, dynamic> msg) {
    final raw = msg['member'];
    if (raw is! Map) return;
    final member = RoomMember.fromJson(raw.cast<String, dynamic>());
    members[member.clientId] = member;
    _changed();
    // The designated holder (the oldest member) shares the room key with the newcomer.
    if (msg['keyHolderId'] == selfId && _roomKey != null) {
      _wrapFor(member);
    }
  }

  void _onKicked(Map<String, dynamic> msg) {
    if (msg['clientId'] == selfId) {
      _kicked();
      return;
    }
    members.remove(msg['clientId']);
    _changed();
  }

  void _onMemberLeft(Map<String, dynamic> msg) {
    members.remove(msg['clientId']);
    if (keyState == KeyState.exchanging) {
      // The holder may have left before sending the key: ask again, or take over alone.
      retryKeyExchange();
    }
    _changed();
  }

  // ------------------------------------------------------------ key flow

  Future<void> _createKey() async {
    _roomKey ??= await crypto.newRoomKey();
    _keyTimeout?.cancel();
    keyState = KeyState.ready;
  }

  /// Waits for a wrapped key, with a timeout so the UI never spins forever.
  void _awaitKey() {
    keyState = KeyState.exchanging;
    _keyTimeout?.cancel();
    _keyTimeout = Timer(kKeyTimeout, () {
      if (keyState == KeyState.exchanging) {
        keyState = KeyState.failed;
        _changed();
      }
    });
  }

  /// Asks the other members to send the room key again (retry button).
  /// When this device is alone, it creates the key itself.
  void retryKeyExchange() {
    if (closed || !joined || _roomKey != null) return;
    if (members.length <= 1) {
      _createKey().then((_) => _changed());
      return;
    }
    _awaitKey();
    ws.send({'type': 'key_request', 'roomId': roomId});
    _changed();
  }

  /// Another member asked for the key: wrap it for them if we hold it.
  void _onKeyRequest(Map<String, dynamic> msg) {
    final requester = msg['fromId'] as String?;
    if (requester == null || requester == selfId || _roomKey == null) return;
    final known = members[requester];
    final publicKey = known?.publicKey ?? msg['publicKey'] as String?;
    if (publicKey == null) return;
    _wrapFor(known ?? RoomMember(clientId: requester, name: '', publicKey: publicKey));
  }

  Future<void> _wrapFor(RoomMember member) async {
    final key = _roomKey;
    final me = selfId;
    if (key == null || me == null) return;
    try {
      final wrapped = await crypto.wrapRoomKey(
        roomKey: key,
        roomId: roomId,
        fromId: me,
        toId: member.clientId,
        toPublicKey: member.publicKey,
      );
      ws.send({
        'type': 'wrapped_key',
        'roomId': roomId,
        'toId': member.clientId,
        'iv': wrapped.iv,
        'ciphertext': wrapped.ciphertext,
        'mac': wrapped.mac,
      });
    } catch (_) {
      _emit(RoomEvent(S.t('keyShareFailed')));
    }
  }

  Future<void> _onWrappedKey(Map<String, dynamic> msg) async {
    final fromId = msg['fromId'] as String?;
    if (_roomKey != null || msg['toId'] != selfId || fromId == null) return;
    final sender = members[fromId];
    final me = selfId;
    if (sender == null || me == null) return;
    try {
      _roomKey = await crypto.unwrapRoomKey(
        roomId: roomId,
        fromId: fromId,
        toId: me,
        fromPublicKey: sender.publicKey,
        iv: msg['iv'] as String,
        ciphertext: msg['ciphertext'] as String,
        mac: msg['mac'] as String,
      );
      _keyTimeout?.cancel();
      keyState = KeyState.ready;
      await _decryptPending();
    } catch (_) {
      // Wrong or forged key: keep waiting, another member may send a valid one.
      _emit(RoomEvent(S.t('keyReceiveFailed')));
    }
    _changed();
  }

  // ------------------------------------------------------------ chat items

  void _onIncoming(Map<String, dynamic> msg) {
    final item = ChatItem.fromJson(msg);
    // Our own message comes back as an echo: mark it delivered instead of adding it twice.
    final index = messages.indexWhere((m) => m.id == item.id);
    if (index >= 0) {
      messages[index].sendStatus = SendStatus.sent;
      _sendTimers.remove(item.id)?.cancel();
      _changed();
      return;
    }
    messages.add(item);
    if (messages.length > kMaxMessages) {
      messages.removeRange(0, messages.length - kMaxMessages);
    }
    if (_roomKey != null) {
      _decrypt(item).then((_) => _changed());
    } else {
      _changed();
    }
  }

  Future<void> _decrypt(ChatItem item) async {
    final key = _roomKey;
    if (key == null) return;
    try {
      final plain = await crypto.decryptMessage(
        roomKey: key,
        roomId: roomId,
        senderId: item.senderId,
        timestamp: item.timestamp,
        iv: item.iv,
        ciphertext: item.ciphertext,
        mac: item.mac,
      );
      _applyPlain(item, plain);
      item.state = ItemState.ready;
    } catch (_) {
      item.state = ItemState.failed;
    }
  }

  /// Plaintext envelope: `{"v":1,"text":...,"replyTo":{...}}`. Older plain
  /// text (no envelope) is shown as it is.
  void _applyPlain(ChatItem item, String plain) {
    try {
      final obj = jsonDecode(plain);
      if (obj is Map && obj['v'] == 1) {
        final reply = obj['replyTo'];
        if (reply is Map) item.replyTo = ReplyRef.fromJson(reply.cast<String, dynamic>());
        if (obj['text'] is String) {
          item.text = obj['text'] as String;
          return;
        }
        final file = obj['file'];
        if (file is Map) {
          item.file = FileRef(
            name: file['name']?.toString() ?? 'file',
            mime: file['mime']?.toString() ?? 'application/octet-stream',
            size: (file['size'] as num?)?.toInt() ?? 0,
            bytes: base64Decode(file['data'] as String),
          );
          return;
        }
      }
    } catch (_) {
      // Not a valid envelope: fall through to legacy plain text.
    }
    item.text = plain;
  }

  Future<void> _decryptPending() async {
    for (final item in List<ChatItem>.of(messages)) {
      if (item.state == ItemState.pending) {
        await _decrypt(item);
      }
    }
  }

  /// Encrypts and sends [text], optionally as a reply. The item appears
  /// immediately as "sending" and becomes "sent" when the host echoes it back.
  Future<void> send(String text, {ReplyRef? replyTo}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await _sendEnvelope({'v': 1, 'text': trimmed}, replyTo: replyTo, text: trimmed);
  }

  /// Sends a file of at most [kMaxFileBytes]. Returns an error message, or null when sent.
  Future<String?> sendFile(String name, Uint8List bytes, String mime, {ReplyRef? replyTo}) async {
    if (bytes.length > kMaxFileBytes) return S.t('fileTooLarge');
    if (bytes.isEmpty) return S.t('fileEmpty');
    if (!canSend) return S.t('notConnected');
    final file = FileRef(name: name, mime: mime, size: bytes.length, bytes: bytes);
    await _sendEnvelope(
      {
        'v': 1,
        'file': {'name': name, 'mime': mime, 'size': bytes.length, 'data': base64Encode(bytes)},
      },
      replyTo: replyTo,
      file: file,
    );
    return null;
  }

  Future<void> _sendEnvelope(
    Map<String, dynamic> body, {
    ReplyRef? replyTo,
    String? text,
    FileRef? file,
  }) async {
    final key = _roomKey;
    final me = selfId;
    if (!canSend || key == null || me == null) return;

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final id = _newId();
    final envelope = jsonEncode({
      ...body,
      if (replyTo != null) 'replyTo': replyTo.toJson(),
    });
    final blob = await crypto.encryptMessage(
      roomKey: key,
      roomId: roomId,
      senderId: me,
      timestamp: timestamp,
      plaintext: envelope,
    );

    final item = ChatItem(
      id: id,
      senderId: me,
      senderName: '',
      timestamp: timestamp,
      iv: blob.iv,
      ciphertext: blob.ciphertext,
      mac: blob.mac,
    )
      ..state = ItemState.ready
      ..text = text
      ..file = file
      ..replyTo = replyTo
      ..sendStatus = SendStatus.sending;
    messages.add(item);

    final sent = ws.send({
      'type': 'message',
      'roomId': roomId,
      'id': id,
      'iv': blob.iv,
      'ciphertext': blob.ciphertext,
      'mac': blob.mac,
      'timestamp': timestamp,
    });
    if (!sent) {
      item.sendStatus = SendStatus.failed;
    } else {
      _sendTimers[id] = Timer(kSendTimeout, () {
        if (item.sendStatus == SendStatus.sending) {
          item.sendStatus = SendStatus.failed;
          _changed();
        }
      });
    }
    _changed();
  }

  /// Tells the host we are leaving and drops the room key.
  void leave() {
    if (joined && !closed) {
      ws.send({'type': 'leave_room', 'roomId': roomId});
    }
    closed = true;
    _roomKey = null;
  }

  void _close() {
    closed = true;
    _roomKey = null;
    _keyTimeout?.cancel();
    _joinTimer?.cancel();
    _cancelSendTimers();
    members.clear();
    messages.clear();
    _emit(RoomEvent(S.t('roomClosed'), roomClosed: true));
    _changed();
  }

  /// This device was removed from the room by its owner.
  void _kicked() {
    closed = true;
    _roomKey = null;
    _keyTimeout?.cancel();
    _joinTimer?.cancel();
    _cancelSendTimers();
    members.clear();
    messages.clear();
    _emit(RoomEvent(S.t('youWereRemoved'), roomClosed: true));
    _changed();
  }

  // ------------------------------------------------------------ owner

  /// True when this device can manage the room: it is the owner connection
  /// and holds the owner token.
  bool get canManage => isOwner && joined && !closed && ws.ownerTokens.containsKey(roomId);

  /// Sends an owner-only command with the owner token. False when not allowed or offline.
  bool _ownerSend(Map<String, dynamic> payload) {
    final token = ws.ownerTokens[roomId];
    if (!canManage || token == null) return false;
    return ws.send({...payload, 'roomId': roomId, 'ownerToken': token});
  }

  bool renameRoom(String newName) => _ownerSend({'type': 'rename_room', 'newName': newName.trim()});

  bool kickMember(String clientId) => _ownerSend({'type': 'kick_member', 'targetClientId': clientId});

  /// Deletes the room for everyone. The room closes for this device too.
  bool deleteRoom() {
    final sent = _ownerSend({'type': 'delete_room'});
    if (sent) {
      // Nothing to tell the host on leave any more.
      closed = true;
      _roomKey = null;
      _changed();
    }
    return sent;
  }

  void _cancelSendTimers() {
    for (final timer in _sendTimers.values) {
      timer.cancel();
    }
    _sendTimers.clear();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _emit(RoomEvent event) {
    if (!_disposed && !_events.isClosed) _events.add(event);
  }

  String _newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  @override
  void dispose() {
    _disposed = true;
    _keyTimeout?.cancel();
    _joinTimer?.cancel();
    _cancelSendTimers();
    _sub?.cancel();
    _roomKey = null;
    _events.close();
    super.dispose();
  }
}
