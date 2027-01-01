// Local chat host written in Dart: the same WebSocket protocol as
// server/index.js (protocol version 3), so Android phones can host a room
// without Node.js. Pure Dart (dart:io only), so it can run in tests too.
//
// Rooms and messages live ONLY in memory. The only thing written to disk is
// the list of deleted-room tombstones (when a file path is given).
// The server never sees plaintext: it stores and relays encrypted envelopes.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'guest_page.dart';

const int kServerProtocolVersion = 3;

const int _maxMessagesPerRoom = 100;
const int _maxNameLength = 32;
const int _maxRoomNameLength = 50;
// A 10 MB file travels as chunks now, but a legacy message still fits here.
const int _maxCipherLength = 19000000;
const int _maxRoomCipherChars = 64000000;
const int _maxWsPayloadBytes = 32 * 1024 * 1024;
const int _maxHistoryChunkChars = _maxCipherLength + 1024 * 1024;
// A file record in history may carry its saved blob (base64 of sealed chunks).
const int _maxFileBlobChars = 19000000;
const int _maxWrappedKeyLength = 256;
const int _maxTombstones = 5000;
const int _maxFileBytes = 10 * 1024 * 1024;
const int _fileChunkMin = 256 * 1024;
const int _fileChunkMax = 512 * 1024;
const int _fileFrameTag = 0x46;
const int _fileFrameHeader = 1 + 16 + 4;
// How members see deleted messages; set per room by its owner (same as server/index.js).
const List<String> _deletedMessageModes = ['placeholder', 'hide'];
// Room logos the owner can pick from (same list as server/index.js).
const List<String> _roomIcons = [
  'chat', 'star', 'bolt', 'heart', 'leaf', 'moon', 'sun', 'rocket', 'shield', 'fire', 'music', 'book',
];
const int _fileChunkOverhead = 12 + 16;
const int _maxTransfersPerClient = 2;
const int _maxFileMetaChars = 4096;
const int _x25519Bytes = 32;
const int _aesIvBytes = 12;
const int _aesMacBytes = 16;

final RegExp _roomIdPattern =
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final RegExp _fileIdPattern = RegExp(r'^[0-9a-f]{32}$');
// A device's permanent user code: "U-" plus 6 to 16 letters or digits.
final RegExp _userCodePattern = RegExp(r'^U-[A-Za-z0-9]{6,16}$');
final RegExp _base64Re = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

/// True when [value] is base64 that decodes to exactly [bytes] bytes.
bool _isBase64OfLength(Object? value, int bytes) {
  if (value is! String || value.isEmpty || !_base64Re.hasMatch(value)) return false;
  try {
    return base64Decode(value).length == bytes;
  } catch (_) {
    return false;
  }
}

/// True when [value] is a non-empty base64 string no longer than [maxChars].
bool _isBase64Bounded(Object? value, int maxChars) {
  return value is String &&
      value.isNotEmpty &&
      value.length <= maxChars &&
      _base64Re.hasMatch(value);
}

/// An integer JSON number (JavaScript has one number type, so 1.0 counts).
int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is double && value == value.truncateToDouble() && value.abs() <= 9007199254740991) {
    return value.toInt();
  }
  return null;
}

String _cleanName(Object? value, int maxLength) {
  if (value is! String) return '';
  final trimmed = value.trim();
  return trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
}

class _Client {
  _Client(this.id, this.ws);

  final String id;
  final WebSocket ws;
  String? name;
  String? publicKey;
  String? roomId;
  String? userCode;

  /// True for a browser connection (it sends an Origin header). Browser
  /// connections are guests: they may chat but not manage rooms.
  bool browser = false;
}

/// Management commands a browser guest may not send (same list as server/index.js).
const Set<String> _guestBlockedTypes = {
  'delete_room',
  'set_room_settings',
  'rename_room',
  'kick_member',
  'delete_message',
};

/// Headers for the guest page (same as server/index.js).
const Map<String, String> _guestPageHeaders = {
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy':
      "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self' ws: wss:; img-src 'none'; base-uri 'none'; form-action 'none'",
};

class _Member {
  _Member(this.clientId, this.name, this.publicKey, {this.userCode});

  final String clientId;
  final String name;
  final String publicKey;
  final String? userCode;
}

class _Transfer {
  _Transfer(this.senderId, this.chunkSize, this.chunks);

  final String senderId;
  final int chunkSize;
  final int chunks;
  int next = 0;
}

class _Room {
  _Room({
    required this.id,
    required this.name,
    required this.ownerToken,
    required this.ownerId,
  });

  final String id;
  String name;
  final String ownerToken;
  String ownerId;
  final Map<String, _Member> members = {};
  List<Map<String, dynamic>> messages = [];
  final Set<String> deletedMessageIds = {};
  final Map<String, _Transfer> transfers = {};
  String deletedMessageMode = 'placeholder';
  String roomIcon = 'chat';
}

/// The chat host. Create it, then call [start]; call [stop] to close everything.
class ChatServer {
  ChatServer({
    this.port = 8080,
    this.host = '0.0.0.0',
    this.roomCipherBudget = _maxRoomCipherChars,
    this.tombstoneFile,
  });

  final int port;
  final String host;
  final int roomCipherBudget;

  /// Where deleted-room tombstones are saved. Null keeps them in memory only.
  final String? tombstoneFile;

  HttpServer? _http;
  final Map<String, _Client> _clients = {};
  final Map<String, _Room> _rooms = {};
  final Set<String> _deletedRoomIds = {};
  final Random _rng = Random.secure();

  /// The port actually listening (useful when [port] is 0 in tests).
  int get boundPort => _http?.port ?? port;

  bool get isRunning => _http != null;

  Future<void> start() async {
    if (_http != null) return;
    _deletedRoomIds.addAll(_loadTombstones());
    final http = await HttpServer.bind(host, port);
    _http = http;
    http.listen(_onRequest, onError: (_) {});
  }

  Future<void> stop() async {
    final http = _http;
    _http = null;
    for (final client in _clients.values.toList()) {
      try {
        await client.ws.close();
      } catch (_) {
        // Already closed.
      }
    }
    _clients.clear();
    _rooms.clear();
    await http?.close(force: true);
  }

  // ------------------------------------------------------------ connections

  void _onRequest(HttpRequest request) {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      _servePage(request);
      return;
    }
    // A browser always sends Origin on a WebSocket connection; the app does not.
    final browser = request.headers.value('origin') != null;
    WebSocketTransformer.upgrade(request).then((ws) => _onConnection(ws, browser: browser), onError: (_) {});
  }

  /// Plain GET: the guest web page on `/` (or `/guest`). Everything else is 404.
  void _servePage(HttpRequest request) {
    final response = request.response;
    if (request.method == 'GET' && (request.uri.path == '/' || request.uri.path == '/guest')) {
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      _guestPageHeaders.forEach(response.headers.set);
      response.write(kGuestPageHtml);
    } else {
      response.statusCode = HttpStatus.notFound;
      response.write('Not found');
    }
    response.close().catchError((_) {});
  }

  void _onConnection(WebSocket ws, {bool browser = false}) {
    final client = _Client(_uuid(), ws)..browser = browser;
    _clients[client.id] = client;
    ws.listen(
      (data) => _onData(client, data),
      onDone: () => _onClose(client.id),
      onError: (_) => _onClose(client.id),
      cancelOnError: true,
    );
  }

  void _onClose(String clientId) {
    _leaveCurrentRoom(clientId);
    _clients.remove(clientId);
  }

  void _onData(_Client client, Object? data) {
    if (data is List<int>) {
      _handleFileChunk(client, data is Uint8List ? data : Uint8List.fromList(data));
      return;
    }
    if (data is! String) return;
    if (data.length > _maxWsPayloadBytes) return _sendError(client, 'Message too large');
    final Object? parsed;
    try {
      parsed = jsonDecode(data);
    } catch (_) {
      return _sendError(client, 'Invalid message');
    }
    if (parsed is! Map<String, dynamic>) return _sendError(client, 'Invalid message');
    _dispatch(client, parsed);
  }

  void _send(_Client client, Map<String, dynamic> payload) {
    try {
      if (client.ws.readyState == WebSocket.open) client.ws.add(jsonEncode(payload));
    } catch (_) {
      // The socket closed while sending. Cleanup happens in onDone.
    }
  }

  void _sendError(_Client client, String message) {
    _send(client, {'type': 'error', 'message': message});
  }

  void _broadcastAll(Map<String, dynamic> payload) {
    for (final client in _clients.values.toList()) {
      _send(client, payload);
    }
  }

  void _broadcastToRoom(_Room room, Map<String, dynamic> payload, {String? exceptClientId}) {
    for (final clientId in room.members.keys.toList()) {
      if (clientId == exceptClientId) continue;
      final client = _clients[clientId];
      if (client != null) _send(client, payload);
    }
  }

  // ------------------------------------------------------------ dispatch

  void _dispatch(_Client client, Map<String, dynamic> data) {
    final type = data['type'];
    final clientId = client.id;

    // Only "join" is allowed before the client has a name and public key.
    if (type == 'join') {
      final name = _cleanName(data['name'], _maxNameLength);
      if (name.isEmpty) return _sendError(client, 'Name is required');
      if (!_isBase64OfLength(data['publicKey'], _x25519Bytes)) {
        return _sendError(client, 'Invalid public key');
      }
      client.name = name;
      client.publicKey = data['publicKey'] as String;
      // Optional and kept only when well-formed; older apps send no code.
      final code = data['userCode'];
      client.userCode = code is String && _userCodePattern.hasMatch(code) ? code : null;
      return _send(client, {
        'type': 'welcome',
        'clientId': clientId,
        'protocol': kServerProtocolVersion,
        'deletedRoomIds': _deletedRoomIds.toList(),
      });
    }

    if (client.name == null) return _sendError(client, 'Join first');
    if (client.browser && _guestBlockedTypes.contains(type)) {
      return _sendError(client, 'Guests cannot manage rooms');
    }

    switch (type) {
      case 'list_rooms':
        return _send(client, {
          'type': 'rooms',
          'rooms': _rooms.values.map(_roomSummary).toList(),
          'deletedRoomIds': _deletedRoomIds.toList(),
        });

      case 'create_room':
        return _createRoom(client, data);

      case 'join_room':
        return _joinRoom(client, data);

      case 'delete_room': {
        // Owner only. Removes the room, its messages and its members.
        final room = _rooms[data['roomId']];
        if (room == null) return _sendError(client, 'Room not found');
        if (!_isOwnerToken(room, data['ownerToken'])) {
          return _sendError(client, 'Only the room owner can do this');
        }
        for (final memberId in room.members.keys) {
          final member = _clients[memberId];
          if (member != null) member.roomId = null;
        }
        room.members.clear();
        room.messages = [];
        _rooms.remove(room.id);
        _rememberDeletedRoom(room.id);
        return _broadcastAll({'type': 'room_deleted', 'roomId': room.id});
      }

      case 'set_room_settings': {
        // Owner only. Changes the room's logo and/or how deleted messages show.
        // Applies to every member, and is announced to them with both values.
        final room = _rooms[data['roomId']];
        if (room == null) return _sendError(client, 'Room not found');
        if (!_isOwnerToken(room, data['ownerToken'])) {
          return _sendError(client, 'Only the room owner can do this');
        }
        final hasMode = data.containsKey('deletedMessageMode');
        final hasIcon = data.containsKey('roomIcon');
        if (!hasMode && !hasIcon) return _sendError(client, 'Nothing to change');
        final mode = data['deletedMessageMode'];
        if (hasMode && (mode is! String || !_deletedMessageModes.contains(mode))) {
          return _sendError(client, 'Invalid deleted message mode');
        }
        final icon = data['roomIcon'];
        if (hasIcon && (icon is! String || !_roomIcons.contains(icon))) {
          return _sendError(client, 'Invalid room icon');
        }
        if (mode is String) room.deletedMessageMode = mode;
        if (icon is String) room.roomIcon = icon;
        return _broadcastToRoom(room, {
          'type': 'room_settings_updated',
          'roomId': room.id,
          'deletedMessageMode': room.deletedMessageMode,
          'roomIcon': room.roomIcon,
        });
      }

      case 'rename_room': {
        final room = _rooms[data['roomId']];
        if (room == null) return _sendError(client, 'Room not found');
        if (!_isOwnerToken(room, data['ownerToken'])) {
          return _sendError(client, 'Only the room owner can do this');
        }
        final name = _cleanName(data['newName'], _maxRoomNameLength);
        if (name.isEmpty) return _sendError(client, 'Room name is required');
        room.name = name;
        return _broadcastAll({'type': 'room_renamed', 'roomId': room.id, 'name': name});
      }

      case 'kick_member': {
        final room = _rooms[data['roomId']];
        if (room == null) return _sendError(client, 'Room not found');
        if (!_isOwnerToken(room, data['ownerToken'])) {
          return _sendError(client, 'Only the room owner can do this');
        }
        final targetId = data['targetClientId'];
        if (targetId is! String || !room.members.containsKey(targetId)) {
          return _sendError(client, 'Target is not a member of this room');
        }
        if (targetId == room.ownerId) return _sendError(client, 'The owner cannot be removed');
        // Send before removing so the target gets the notice too.
        _broadcastToRoom(room, {'type': 'member_kicked', 'roomId': room.id, 'clientId': targetId});
        room.members.remove(targetId);
        final target = _clients[targetId];
        if (target != null) target.roomId = null;
        return;
      }

      case 'leave_room':
        if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
        return _leaveCurrentRoom(clientId);

      case 'message':
        return _message(client, data);

      case 'delete_message':
        return _deleteMessage(client, data);

      case 'file_start':
        return _fileStart(client, data);

      case 'file_cancel': {
        if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
        final room = _rooms[client.roomId];
        final transfer = room?.transfers[data['transferId']];
        if (room == null || transfer == null || transfer.senderId != clientId) {
          return _sendError(client, 'Unknown file transfer');
        }
        return _dropTransfer(room, data['transferId'] as String, 'cancelled');
      }

      case 'file_end':
        return _fileEnd(client, data);

      case 'wrapped_key':
        return _wrappedKey(client, data);

      case 'key_request': {
        // The server only relays the request; it never sees key material.
        final room = _rooms[client.roomId];
        if (room == null || client.roomId != data['roomId']) {
          return _sendError(client, 'You are not in this room');
        }
        final member = room.members[clientId]!;
        return _broadcastToRoom(
          room,
          {'type': 'key_request', 'roomId': room.id, 'fromId': clientId, 'publicKey': member.publicKey},
          exceptClientId: clientId,
        );
      }

      case 'history_request': {
        final room = _rooms[client.roomId];
        if (room == null || client.roomId != data['roomId']) {
          return _sendError(client, 'You are not in this room');
        }
        final member = room.members[clientId]!;
        final responder = _pickHistoryResponder(room, clientId);
        if (responder == null) {
          return _send(client, {'type': 'history_unavailable', 'roomId': room.id});
        }
        final target = _clients[responder];
        if (target == null) return;
        return _send(target, {
          'type': 'history_request',
          'roomId': room.id,
          'fromId': clientId,
          'publicKey': member.publicKey,
        });
      }

      case 'history_start':
      case 'history_chunk':
      case 'history_end':
        return _relayHistory(client, data, type as String);

      default:
        return _sendError(client, 'Unknown message type');
    }
  }

  void _createRoom(_Client client, Map<String, dynamic> data) {
    final name = _cleanName(data['name'], _maxRoomNameLength);
    if (name.isEmpty) return _sendError(client, 'Room name is required');
    // Restoring a room this device still has locally: same id, new owner.
    // Refused when the room is live or was deleted by its owner.
    var roomId = _uuid();
    if (data.containsKey('restoreRoomId')) {
      final restore = data['restoreRoomId'];
      if (restore is! String || !_roomIdPattern.hasMatch(restore)) {
        return _sendError(client, 'Invalid room id');
      }
      if (_rooms.containsKey(restore)) return _sendError(client, 'Room already exists');
      if (_deletedRoomIds.contains(restore)) return _sendError(client, 'Room was deleted');
      roomId = restore;
    }
    // Joining the new room leaves any previous one.
    _leaveCurrentRoom(client.id);
    final room = _Room(
      id: roomId,
      name: name,
      ownerToken: _randomToken(24),
      ownerId: client.id,
    );
    _rooms[room.id] = room;
    room.members[client.id] = _Member(client.id, client.name!, client.publicKey!, userCode: client.userCode);
    client.roomId = room.id;
    _send(client, {
      'type': 'room_created',
      'room': _roomSummary(room),
      // Only the creator ever receives the owner token.
      'ownerToken': room.ownerToken,
    });
  }

  void _joinRoom(_Client client, Map<String, dynamic> data) {
    final room = _rooms[data['roomId']];
    if (room == null) return _sendError(client, 'Room not found');
    if (!_isBase64OfLength(data['publicKey'], _x25519Bytes)) {
      return _sendError(client, 'Invalid public key');
    }
    // Presenting the owner token (e.g. after a reconnect) restores ownership.
    _claimOwnership(room, client.id, data['ownerToken']);
    final isOwner = room.ownerId == client.id;

    // Already a member: answer with the current state, nothing re-broadcast.
    if (client.roomId == room.id) {
      final member = room.members[client.id];
      if (member != null) {
        room.members[client.id] = _Member(member.clientId, member.name, data['publicKey'] as String, userCode: client.userCode);
      }
      final holder = room.ownerId == client.id && room.members.length == 1
          ? null
          : _keyHolderFor(room, client.id);
      return _send(client, _roomJoinedPayload(room, holder, isOwner));
    }
    // Joining a room leaves the previous one.
    _leaveCurrentRoom(client.id);

    final keyHolderId = _keyHolderFor(room, client.id);
    final member = _Member(client.id, client.name!, data['publicKey'] as String, userCode: client.userCode);
    room.members[client.id] = member;
    client.roomId = room.id;

    _send(client, _roomJoinedPayload(room, keyHolderId, isOwner));
    _broadcastToRoom(
      room,
      {
        'type': 'member_joined',
        'roomId': room.id,
        'member': _memberPublicView(room, member),
        'keyHolderId': keyHolderId,
      },
      exceptClientId: client.id,
    );
  }

  void _message(_Client client, Map<String, dynamic> data) {
    if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
    // Plaintext is never accepted.
    if (data.containsKey('text')) return _sendError(client, 'Plaintext messages are not accepted');
    final id = data['id'];
    if (id is! String || id.isEmpty || id.length > 64) return _sendError(client, 'Invalid message id');
    final timestamp = _asInt(data['timestamp']);
    if (timestamp == null || timestamp <= 0) return _sendError(client, 'Invalid timestamp');
    if (!_isBase64OfLength(data['iv'], _aesIvBytes) ||
        !_isBase64OfLength(data['mac'], _aesMacBytes) ||
        !_isBase64Bounded(data['ciphertext'], _maxCipherLength)) {
      return _sendError(client, 'Invalid encrypted message');
    }
    final room = _rooms[client.roomId];
    if (room == null) return _sendError(client, 'Room not found');

    final message = <String, dynamic>{
      'id': id,
      'roomId': room.id,
      'senderId': client.id,
      'senderName': client.name,
      'senderCode': client.userCode,
      'timestamp': timestamp,
      'iv': data['iv'],
      'ciphertext': data['ciphertext'],
      'mac': data['mac'],
    };
    _storeMessage(room, message);
    _broadcastToRoom(room, {'type': 'message', ...message});
  }

  /// Keeps the room's history within its count and memory budget: the oldest go first.
  void _storeMessage(_Room room, Map<String, dynamic> message) {
    room.messages.add(message);
    if (room.messages.length > _maxMessagesPerRoom) {
      room.messages.removeRange(0, room.messages.length - _maxMessagesPerRoom);
    }
    var total = room.messages.fold<int>(0, (n, m) => n + (m['ciphertext'] as String).length);
    while (room.messages.length > 1 && total > roomCipherBudget) {
      total -= (room.messages.removeAt(0)['ciphertext'] as String).length;
    }
  }

  void _deleteMessage(_Client client, Map<String, dynamic> data) {
    if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
    final room = _rooms[data['roomId']];
    final messageId = data['messageId'];
    if (room == null || messageId is! String) return _sendError(client, 'Invalid message');
    final index = room.messages.indexWhere((m) => m['id'] == messageId);
    if (index < 0) return _sendError(client, 'Message not found');
    final isSender = room.messages[index]['senderId'] == client.id;
    if (!isSender && !_isOwnerToken(room, data['ownerToken'])) {
      return _sendError(client, 'Only the sender or the room owner can delete this message');
    }
    room.messages.removeAt(index);
    _addCapped(room.deletedMessageIds, messageId);
    _broadcastToRoom(room, {'type': 'message_deleted', 'roomId': room.id, 'messageId': messageId});
  }

  void _fileStart(_Client client, Map<String, dynamic> data) {
    if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
    final room = _rooms[client.roomId];
    if (room == null) return _sendError(client, 'Room not found');
    final transferId = data['transferId'];
    if (transferId is! String || !_fileIdPattern.hasMatch(transferId)) {
      return _sendError(client, 'Invalid transfer id');
    }
    final size = _asInt(data['size']);
    if (size == null || size <= 0 || size > _maxFileBytes) {
      return _sendError(client, 'File is empty or larger than 10 MB');
    }
    final chunkSize = _asInt(data['chunkSize']);
    if (chunkSize == null || chunkSize < _fileChunkMin || chunkSize > _fileChunkMax) {
      return _sendError(client, 'Invalid chunk size');
    }
    final chunks = (size + chunkSize - 1) ~/ chunkSize;
    if (_asInt(data['chunks']) != chunks) return _sendError(client, 'Invalid chunk count');
    if (room.transfers.containsKey(transferId)) return _sendError(client, 'Transfer already exists');
    var active = 0;
    for (final t in room.transfers.values) {
      if (t.senderId == client.id) active += 1;
    }
    if (active >= _maxTransfersPerClient) {
      return _sendError(client, 'Too many file transfers at once');
    }
    room.transfers[transferId] = _Transfer(client.id, chunkSize, chunks);
    _broadcastToRoom(
      room,
      {
        'type': 'file_start',
        'roomId': room.id,
        'transferId': transferId,
        'fromId': client.id,
        'size': size,
        'chunkSize': chunkSize,
        'chunks': chunks,
      },
      exceptClientId: client.id,
    );
  }

  void _fileEnd(_Client client, Map<String, dynamic> data) {
    // The chunks are all relayed. This envelope carries the encrypted file name
    // and type, and is stored like any other message.
    if (client.roomId != data['roomId']) return _sendError(client, 'You are not in this room');
    final room = _rooms[client.roomId];
    if (room == null) return _sendError(client, 'Room not found');
    final transferId = data['transferId'];
    final transfer = transferId is String ? room.transfers[transferId] : null;
    if (transfer == null || transfer.senderId != client.id) {
      return _sendError(client, 'Unknown file transfer');
    }
    if (transfer.next != transfer.chunks) return _sendError(client, 'File is incomplete');
    final id = data['id'];
    if (id is! String || id.isEmpty || id.length > 64) return _sendError(client, 'Invalid message id');
    final timestamp = _asInt(data['timestamp']);
    if (timestamp == null || timestamp <= 0) return _sendError(client, 'Invalid timestamp');
    if (!_isBase64OfLength(data['iv'], _aesIvBytes) ||
        !_isBase64OfLength(data['mac'], _aesMacBytes) ||
        !_isBase64Bounded(data['ciphertext'], _maxFileMetaChars)) {
      return _sendError(client, 'Invalid encrypted message');
    }
    room.transfers.remove(transferId);
    final message = <String, dynamic>{
      'id': id,
      'roomId': room.id,
      'senderId': client.id,
      'senderName': client.name,
      'senderCode': client.userCode,
      'timestamp': timestamp,
      'iv': data['iv'],
      'ciphertext': data['ciphertext'],
      'mac': data['mac'],
      'transferId': transferId,
    };
    _storeMessage(room, message);
    _broadcastToRoom(room, {'type': 'message', ...message});
  }

  /// One binary chunk frame from the sender: check it, relay it, acknowledge it.
  void _handleFileChunk(_Client client, Uint8List buf) {
    final room = client.roomId == null ? null : _rooms[client.roomId];
    if (room == null) return _sendError(client, 'You are not in this room');
    if (buf.length <= _fileFrameHeader || buf[0] != _fileFrameTag) {
      return _sendError(client, 'Invalid file chunk');
    }
    final transferId = _hex(buf, 1, 17);
    final index = ByteData.sublistView(buf, 17, 21).getUint32(0, Endian.big);
    final transfer = room.transfers[transferId];
    if (transfer == null || transfer.senderId != client.id) {
      return _sendError(client, 'Unknown file transfer');
    }
    if (index != transfer.next || index >= transfer.chunks) {
      return _sendError(client, 'Chunk out of order');
    }
    if (buf.length - _fileFrameHeader > transfer.chunkSize + _fileChunkOverhead) {
      return _sendError(client, 'Chunk too large');
    }
    transfer.next += 1;
    // Relay the same bytes to every other member.
    for (final memberId in room.members.keys.toList()) {
      if (memberId == client.id) continue;
      final member = _clients[memberId];
      if (member == null || member.ws.readyState != WebSocket.open) continue;
      try {
        member.ws.add(buf);
      } catch (_) {
        // That member is closing; its cleanup runs on its own.
      }
    }
    _send(client, {'type': 'file_ack', 'transferId': transferId, 'index': index});
  }

  void _dropTransfer(_Room room, String transferId, String reason, {String? exceptClientId}) {
    if (room.transfers.remove(transferId) == null) return;
    _broadcastToRoom(
      room,
      {'type': 'file_cancel', 'roomId': room.id, 'transferId': transferId, 'reason': reason},
      exceptClientId: exceptClientId,
    );
  }

  void _wrappedKey(_Client client, Map<String, dynamic> data) {
    // A room key wrapped for one member. Routed only to that member.
    final room = _rooms[client.roomId];
    if (room == null || client.roomId != data['roomId']) {
      return _sendError(client, 'You are not in this room');
    }
    final toId = data['toId'];
    if (toId is! String || !room.members.containsKey(toId) || toId == client.id) {
      return _sendError(client, 'Target is not a member of this room');
    }
    if (!_isBase64OfLength(data['iv'], _aesIvBytes) ||
        !_isBase64OfLength(data['mac'], _aesMacBytes) ||
        !_isBase64Bounded(data['ciphertext'], _maxWrappedKeyLength)) {
      return _sendError(client, 'Invalid wrapped key');
    }
    final target = _clients[toId];
    if (target == null) return _sendError(client, 'Target is not connected');
    _send(target, {
      'type': 'wrapped_key',
      'roomId': room.id,
      'fromId': client.id,
      'toId': toId,
      'iv': data['iv'],
      'ciphertext': data['ciphertext'],
      'mac': data['mac'],
    });
  }

  void _relayHistory(_Client client, Map<String, dynamic> data, String type) {
    // Encrypted history frames go from the responder to the new member only.
    // The server checks the route and size but never decrypts anything.
    final room = _rooms[client.roomId];
    if (room == null || client.roomId != data['roomId']) {
      return _sendError(client, 'You are not in this room');
    }
    final toId = data['toId'];
    final target = toId is String ? _clients[toId] : null;
    if (target == null || !room.members.containsKey(toId)) {
      return _sendError(client, 'History target is not in this room');
    }
    final payload = Map<String, dynamic>.from(data)
      ..['fromId'] = client.id
      ..remove('toId');
    if (type == 'history_chunk') {
      // A chunk carries saved records. Each is checked, but its content stays encrypted.
      final records = data['records'];
      if (records is! List) return _sendError(client, 'History chunk is malformed');
      var total = 0;
      for (final record in records) {
        if (record is! Map || record['ciphertext'] is! String) {
          return _sendError(client, 'History chunk is malformed');
        }
        final ciphertext = record['ciphertext'] as String;
        if (ciphertext.length > _maxCipherLength) return _sendError(client, 'History record too large');
        total += ciphertext.length;
        // A file record may carry its saved blob (base64 of sealed chunks).
        if (record.containsKey('blob')) {
          final blob = record['blob'];
          if (blob is! String) return _sendError(client, 'History chunk is malformed');
          if (blob.length > _maxFileBlobChars) return _sendError(client, 'History file too large');
          total += blob.length;
        }
      }
      if (total > _maxHistoryChunkChars) return _sendError(client, 'History chunk too large');
      // Records deleted for everyone are never passed on.
      payload['records'] = records
          .where((r) => !room.deletedMessageIds.contains((r as Map)['id']))
          .toList();
    }
    _send(target, payload);
  }

  void _leaveCurrentRoom(String clientId) {
    final client = _clients[clientId];
    if (client == null || client.roomId == null) return;
    final room = _rooms[client.roomId];
    client.roomId = null;
    if (room == null) return;

    // A sender who leaves takes their unfinished transfers with them.
    for (final entry in room.transfers.entries.toList()) {
      if (entry.value.senderId == clientId) {
        _dropTransfer(room, entry.key, 'sender left', exceptClientId: clientId);
      }
    }
    room.members.remove(clientId);
    if (room.members.isNotEmpty) {
      _broadcastToRoom(room, {'type': 'member_left', 'roomId': room.id, 'clientId': clientId});
    }
  }

  // ------------------------------------------------------------ helpers

  Map<String, dynamic> _roomSummary(_Room room) => {
        'id': room.id,
        'name': room.name,
        'memberCount': room.members.length,
        'ownerId': room.ownerId,
        'deletedMessageMode': room.deletedMessageMode,
        'roomIcon': room.roomIcon,
      };

  Map<String, dynamic> _memberPublicView(_Room room, _Member member) => {
        'clientId': member.clientId,
        'name': member.name,
        'publicKey': member.publicKey,
        'isOwner': room.ownerId == member.clientId,
        'userCode': member.userCode,
      };

  Map<String, dynamic> _roomJoinedPayload(_Room room, String? keyHolderId, bool isOwner) => {
        'type': 'room_joined',
        'roomId': room.id,
        'name': room.name,
        // Null when the joiner is alone and must create the room key itself.
        'keyHolderId': keyHolderId,
        'isOwner': isOwner,
        'members': room.members.values.map((m) => _memberPublicView(room, m)).toList(),
        'history': room.messages,
        'deletedMessageIds': room.deletedMessageIds.toList(),
        'deletedMessageMode': room.deletedMessageMode,
        'roomIcon': room.roomIcon,
      };

  /// The online member who answers a history request: the owner when online,
  /// otherwise the oldest online member. Never the requester.
  String? _pickHistoryResponder(_Room room, String requesterId) {
    bool online(String id) => id != requesterId && room.members.containsKey(id) && _clients.containsKey(id);
    if (online(room.ownerId)) return room.ownerId;
    for (final id in room.members.keys) {
      if (online(id)) return id;
    }
    return null;
  }

  String? _keyHolderFor(_Room room, String exceptClientId) {
    for (final id in room.members.keys) {
      if (id != exceptClientId) return id;
    }
    return null;
  }

  /// True when [token] is the secret owner token of [room] (constant-time compare).
  bool _isOwnerToken(_Room room, Object? token) {
    if (token is! String || token.isEmpty || token.length > 128) return false;
    final given = utf8.encode(token);
    final expected = utf8.encode(room.ownerToken);
    if (given.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < given.length; i++) {
      diff |= given[i] ^ expected[i];
    }
    return diff == 0;
  }

  void _claimOwnership(_Room room, String clientId, Object? token) {
    if (_isOwnerToken(room, token)) room.ownerId = clientId;
  }

  void _rememberDeletedRoom(String id) {
    _addCapped(_deletedRoomIds, id);
    _saveTombstones();
  }

  /// Adds to a set and keeps only the newest [_maxTombstones] entries.
  void _addCapped(Set<String> set, String id) {
    set.add(id);
    while (set.length > _maxTombstones) {
      set.remove(set.first);
    }
  }

  List<String> _loadTombstones() {
    final file = tombstoneFile;
    if (file == null) return const [];
    try {
      final list = jsonDecode(File(file).readAsStringSync());
      if (list is! List) return const [];
      return list.whereType<String>().where(_roomIdPattern.hasMatch).toList();
    } catch (_) {
      // A missing or damaged file means no tombstones.
      return const [];
    }
  }

  /// Writes tombstones atomically (temp file, then rename).
  void _saveTombstones() {
    final file = tombstoneFile;
    if (file == null) return;
    try {
      final target = File(file);
      target.parent.createSync(recursive: true);
      final tmp = File('$file.tmp');
      tmp.writeAsStringSync(jsonEncode(_deletedRoomIds.toList()), flush: true);
      tmp.renameSync(target.path);
    } catch (_) {
      // Keep serving: the deletion still holds until restart.
    }
  }

  String _hex(Uint8List data, int start, int end) {
    final buf = StringBuffer();
    for (var i = start; i < end; i++) {
      buf.write(data[i].toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  String _uuid() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = _hex(Uint8List.fromList(b), 0, 16);
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20, 32)}';
  }

  String _randomToken(int bytes) {
    final b = List<int>.generate(bytes, (_) => _rng.nextInt(256));
    return base64Url.encode(b).replaceAll('=', '');
  }
}
