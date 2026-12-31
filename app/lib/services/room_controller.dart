import 'dart:async';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../i18n/strings.dart';
import '../models/chat_item.dart';
import 'crypto_service.dart';
import 'ws_service.dart';

/// Whether this device has the room key yet.
enum KeyState { exchanging, ready, failed }

class RoomMember {
  const RoomMember({required this.clientId, required this.name, required this.publicKey});

  factory RoomMember.fromJson(Map<String, dynamic> json) {
    return RoomMember(
      clientId: json['clientId'] as String,
      name: json['name'] as String,
      publicKey: json['publicKey'] as String,
    );
  }

  final String clientId;
  final String name;
  final String publicKey;
}

/// A one-off notice for the chat screen (snackbar), optionally closing the room.
class RoomEvent {
  const RoomEvent(this.message, {this.roomClosed = false});

  final String message;
  final bool roomClosed;
}

/// Chat state and end-to-end encryption logic for one open room.
///
/// The room key exists only in this object's memory. It is dropped when the
/// user leaves or the room is deleted.
class RoomController extends ChangeNotifier {
  RoomController({required this.ws, required this.crypto, required this.roomId}) {
    _sub = ws.messages.listen(_onMessage);
    ws.send({'type': 'join_room', 'roomId': roomId, 'publicKey': crypto.publicKeyB64});
  }

  final WsService ws;
  final CryptoService crypto;
  final String roomId;

  final Map<String, RoomMember> members = {};
  final List<ChatItem> messages = [];
  KeyState keyState = KeyState.exchanging;
  bool joined = false;
  bool closed = false;

  final StreamController<RoomEvent> _events = StreamController<RoomEvent>.broadcast();
  final Random _random = Random.secure();
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _keyTimeout;
  SecretKey? _roomKey;
  bool _disposed = false;

  Stream<RoomEvent> get events => _events.stream;

  String? get selfId => ws.clientId;

  bool get canSend => joined && !closed && keyState == KeyState.ready && _roomKey != null;

  void _onMessage(Map<String, dynamic> msg) {
    if (_disposed) return;
    final type = msg['type'];
    if (type == 'error') {
      _emit(RoomEvent(msg['message']?.toString() ?? S.t('connectFailed')));
      return;
    }
    if (msg['roomId'] != roomId) return;

    switch (type) {
      case 'room_joined':
        _onJoined(msg);
      case 'member_joined':
        _onMemberJoined(msg);
      case 'member_left':
        members.remove(msg['clientId']);
        _changed();
      case 'wrapped_key':
        _onWrappedKey(msg);
      case 'message':
        _onIncoming(msg);
      case 'room_deleted':
        _close();
    }
  }

  Future<void> _onJoined(Map<String, dynamic> msg) async {
    joined = true;
    members.clear();
    for (final raw in (msg['members'] as List).cast<Map<String, dynamic>>()) {
      final member = RoomMember.fromJson(raw);
      members[member.clientId] = member;
    }
    messages
      ..clear()
      ..addAll((msg['history'] as List).cast<Map<String, dynamic>>().map(ChatItem.fromJson));

    final keyHolderId = msg['keyHolderId'] as String?;
    if (keyHolderId == null) {
      // Nobody else is here, so this member creates the room key.
      _roomKey = await crypto.newRoomKey();
      keyState = KeyState.ready;
      _keyTimeout?.cancel();
    } else {
      // An existing member will send us the key (wrapped_key).
      keyState = KeyState.exchanging;
      _keyTimeout?.cancel();
      _keyTimeout = Timer(const Duration(seconds: 20), () {
        if (keyState == KeyState.exchanging) {
          keyState = KeyState.failed;
          _changed();
        }
      });
    }
    await _decryptPending();
    _changed();
  }

  void _onMemberJoined(Map<String, dynamic> msg) {
    final member = RoomMember.fromJson(msg['member'] as Map<String, dynamic>);
    members[member.clientId] = member;
    _changed();
    // The designated holder (the oldest member) shares the room key with the newcomer.
    if (msg['keyHolderId'] == selfId && _roomKey != null) {
      _wrapFor(member);
    }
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

  Future<void> _onIncoming(Map<String, dynamic> msg) async {
    final item = ChatItem.fromJson(msg);
    messages.add(item);
    _changed();
    if (_roomKey != null) {
      await _decrypt(item);
      _changed();
    }
  }

  Future<void> _decrypt(ChatItem item) async {
    final key = _roomKey;
    if (key == null) return;
    try {
      item.text = await crypto.decryptMessage(
        roomKey: key,
        roomId: roomId,
        senderId: item.senderId,
        timestamp: item.timestamp,
        iv: item.iv,
        ciphertext: item.ciphertext,
        mac: item.mac,
      );
      item.state = ItemState.ready;
    } catch (_) {
      item.state = ItemState.failed;
    }
  }

  Future<void> _decryptPending() async {
    for (final item in List<ChatItem>.of(messages)) {
      if (item.state == ItemState.pending) {
        await _decrypt(item);
      }
    }
  }

  /// Encrypts and sends [text]. The host echoes it back to everyone, including us.
  Future<void> send(String text) async {
    final key = _roomKey;
    final me = selfId;
    if (!canSend || key == null || me == null) return;
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final id = _newId();
    final blob = await crypto.encryptMessage(
      roomKey: key,
      roomId: roomId,
      senderId: me,
      timestamp: timestamp,
      plaintext: text,
    );
    ws.send({
      'type': 'message',
      'roomId': roomId,
      'id': id,
      'iv': blob.iv,
      'ciphertext': blob.ciphertext,
      'mac': blob.mac,
      'timestamp': timestamp,
    });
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
    members.clear();
    _emit(RoomEvent(S.t('roomClosed'), roomClosed: true));
    _changed();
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
    _sub?.cancel();
    _roomKey = null;
    _events.close();
    super.dispose();
  }
}
