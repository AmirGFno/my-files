// Protocol tests for the Dart chat host. They talk to a real server over
// WebSocket, the same way a phone or PC client does.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_chat/server/chat_server.dart';
import 'package:local_chat/server/guest_page.dart';

final Random _rnd = Random.secure();
String _b64(int n) => base64Encode(List<int>.generate(n, (_) => _rnd.nextInt(256)));
String _publicKey() => _b64(32);

Map<String, dynamic> _envelope(String id) => {
      'id': id,
      'iv': _b64(12),
      'ciphertext': _b64(40),
      'mac': _b64(16),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

/// A connected client with an inbox: messages wait until a test asks for them.
class _Client {
  _Client(this.ws, this.publicKey) {
    ws.listen((data) {
      if (data is String) {
        _inbox.add(jsonDecode(data) as Map<String, dynamic>);
      } else {
        _inbox.add({'type': '__binary', 'data': data});
      }
    });
  }

  final WebSocket ws;
  final String publicKey;
  String clientId = '';
  Map<String, dynamic> welcome = {};
  final List<Map<String, dynamic>> _inbox = [];

  void send(Map<String, dynamic> payload) => ws.add(jsonEncode(payload));

  /// Waits for the next message of [type] (optionally matching [where]).
  Future<Map<String, dynamic>> next(String type, [bool Function(Map<String, dynamic>)? where]) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (true) {
      final i = _inbox.indexWhere((m) => m['type'] == type && (where == null || where(m)));
      if (i >= 0) return _inbox.removeAt(i);
      if (DateTime.now().isAfter(deadline)) {
        throw TestFailure('timed out waiting for $type; inbox: ${_inbox.map((m) => m['type']).toList()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// True when a message of [type] is waiting in the inbox.
  bool hasInbox(String type) => _inbox.any((m) => m['type'] == type);

  Future<void> close() => ws.close();
}

Future<_Client> _join(int port, String name, {String? userCode}) async {
  final ws = await WebSocket.connect('ws://127.0.0.1:$port');
  final key = _publicKey();
  final client = _Client(ws, key);
  client.send({
    'type': 'join',
    'name': name,
    'publicKey': key,
    if (userCode != null) 'userCode': userCode,
  });
  final welcome = await client.next('welcome');
  expect(welcome['protocol'], kServerProtocolVersion);
  client.clientId = welcome['clientId'] as String;
  client.welcome = welcome;
  return client;
}

/// Creates a room as [owner] and joins it. Returns the room id and owner token.
Future<({String roomId, String ownerToken})> _createRoom(_Client owner, String name) async {
  owner.send({'type': 'create_room', 'name': name});
  final created = await owner.next('room_created');
  final roomId = (created['room'] as Map)['id'] as String;
  owner.send({
    'type': 'join_room',
    'roomId': roomId,
    'publicKey': owner.publicKey,
    'ownerToken': created['ownerToken'],
  });
  await owner.next('room_joined');
  return (roomId: roomId, ownerToken: created['ownerToken'] as String);
}

Future<void> _joinRoom(_Client member, String roomId) async {
  member.send({'type': 'join_room', 'roomId': roomId, 'publicKey': member.publicKey});
  await member.next('room_joined');
}

void main() {
  late ChatServer server;

  setUp(() async {
    server = ChatServer(port: 0, host: '127.0.0.1');
    await server.start();
  });

  tearDown(() async {
    await server.stop();
  });

  test('join returns a welcome with the protocol version and tombstones', () async {
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.boundPort}');
    final client = _Client(ws, _publicKey());
    client.send({'type': 'join', 'name': 'alice', 'publicKey': client.publicKey});
    final welcome = await client.next('welcome');
    expect(welcome['protocol'], kServerProtocolVersion);
    expect(welcome['clientId'], isA<String>());
    expect(welcome['deletedRoomIds'], isEmpty);
    await client.close();
  });

  test('commands before join are rejected', () async {
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.boundPort}');
    final client = _Client(ws, '');
    client.send({'type': 'list_rooms'});
    expect((await client.next('error'))['message'], 'Join first');
    await client.close();
  });

  test('a join with a bad public key is refused', () async {
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.boundPort}');
    final client = _Client(ws, '');
    client.send({'type': 'join', 'name': 'x', 'publicKey': 'not-a-key'});
    final error = await client.next('error');
    expect(error['message'], 'Invalid public key');
    await client.close();
  });

  test('messages are relayed to other members and plaintext is refused', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'room');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');

    final env = _envelope('m1');
    owner.send({'type': 'message', 'roomId': room.roomId, ...env});
    final got = await member.next('message', (m) => m['id'] == 'm1');
    expect(got['ciphertext'], env['ciphertext']);
    expect(got['senderId'], owner.clientId);

    owner.send({'type': 'message', 'roomId': room.roomId, 'id': 'p', 'text': 'hello', 'timestamp': 1});
    expect((await owner.next('error'))['message'], 'Plaintext messages are not accepted');

    await owner.close();
    await member.close();
  });

  test('wrapped keys reach only their target', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'keys');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');

    owner.send({
      'type': 'wrapped_key',
      'roomId': room.roomId,
      'toId': member.clientId,
      'iv': _b64(12),
      'ciphertext': _b64(48),
      'mac': _b64(16),
    });
    final wrapped = await member.next('wrapped_key');
    expect(wrapped['fromId'], owner.clientId);

    await owner.close();
    await member.close();
  });

  test('only the sender or the owner can delete a message', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'delete');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');

    member.send({'type': 'message', 'roomId': room.roomId, ..._envelope('by-member')});
    await owner.next('message', (m) => m['id'] == 'by-member');

    // Another member cannot delete someone else's message.
    final other = await _join(server.boundPort, 'other');
    await _joinRoom(other, room.roomId);
    await member.next('member_joined');
    other.send({'type': 'delete_message', 'roomId': room.roomId, 'messageId': 'by-member'});
    expect((await other.next('error'))['message'], 'Only the sender or the room owner can delete this message');

    // The owner can, and everyone sees the removal.
    owner.send({
      'type': 'delete_message',
      'roomId': room.roomId,
      'messageId': 'by-member',
      'ownerToken': room.ownerToken,
    });
    final removed = await member.next('message_deleted');
    expect(removed['messageId'], 'by-member');

    // Late joiners do not get the deleted message in their history.
    final late = await _join(server.boundPort, 'late');
    late.send({'type': 'join_room', 'roomId': room.roomId, 'publicKey': late.publicKey});
    final joined = await late.next('room_joined');
    expect(joined['history'], isEmpty);
    expect(joined['deletedMessageIds'], ['by-member']);

    for (final c in [owner, member, other, late]) {
      await c.close();
    }
  });

  test('history is asked from the owner when online', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'history');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');

    member.send({'type': 'history_request', 'roomId': room.roomId});
    final request = await owner.next('history_request');
    expect(request['fromId'], member.clientId);

    owner.send({'type': 'history_start', 'roomId': room.roomId, 'toId': member.clientId, 'count': 1});
    owner.send({
      'type': 'history_chunk',
      'roomId': room.roomId,
      'toId': member.clientId,
      'seq': 0,
      'records': [
        {'id': 'r1', 'ciphertext': _b64(30), 'iv': _b64(12), 'mac': _b64(16)},
      ],
    });
    expect((await member.next('history_start'))['fromId'], owner.clientId);
    final chunk = await member.next('history_chunk');
    expect(chunk['seq'], 0);
    expect((chunk['records'] as List).length, 1);
    expect(chunk.containsKey('toId'), isFalse);

    await owner.close();
    await member.close();
  });

  test('history_request with nobody else online answers history_unavailable', () async {
    final solo = await _join(server.boundPort, 'solo');
    final room = await _createRoom(solo, 'alone');
    solo.send({'type': 'history_request', 'roomId': room.roomId});
    expect((await solo.next('history_unavailable'))['roomId'], room.roomId);
    await solo.close();
  });

  test('a deleted room is announced, and its id cannot be restored', () async {
    final dir = await Directory.systemTemp.createTemp('chat_tomb');
    final file = '${dir.path}/deleted-rooms.json';
    final first = ChatServer(port: 0, host: '127.0.0.1', tombstoneFile: file);
    await first.start();

    final owner = await _join(first.boundPort, 'owner');
    final room = await _createRoom(owner, 'gone');
    owner.send({'type': 'delete_room', 'roomId': room.roomId, 'ownerToken': room.ownerToken});
    await owner.next('room_deleted');
    await owner.close();
    await first.stop();

    // A new server run still knows the tombstone.
    final second = ChatServer(port: 0, host: '127.0.0.1', tombstoneFile: file);
    await second.start();
    final client = await _join(second.boundPort, 'again');
    expect(client.welcome['deletedRoomIds'], contains(room.roomId));
    client.send({'type': 'create_room', 'name': 'x', 'restoreRoomId': room.roomId});
    expect((await client.next('error'))['message'], 'Room was deleted');
    await client.close();
    await second.stop();
    await dir.delete(recursive: true);
  });

  test('a file is relayed as binary chunks, acknowledged, and completed', () async {
    final sender = await _join(server.boundPort, 'sender');
    final room = await _createRoom(sender, 'files');
    final receiver = await _join(server.boundPort, 'receiver');
    await _joinRoom(receiver, room.roomId);
    await sender.next('member_joined');

    const chunkSize = 256 * 1024;
    const size = chunkSize + 1000; // two chunks
    final transferId = List<int>.generate(16, (_) => _rnd.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    sender.send({
      'type': 'file_start',
      'roomId': room.roomId,
      'transferId': transferId,
      'size': size,
      'chunkSize': chunkSize,
      'chunks': 2,
    });
    final start = await receiver.next('file_start');
    expect(start['fromId'], sender.clientId);

    for (var index = 0; index < 2; index++) {
      final plainLength = index == 0 ? chunkSize : 1000;
      final frame = Uint8List(21 + plainLength + 28);
      frame[0] = 0x46;
      for (var i = 0; i < 16; i++) {
        frame[1 + i] = int.parse(transferId.substring(i * 2, i * 2 + 2), radix: 16);
      }
      ByteData.sublistView(frame).setUint32(17, index, Endian.big);
      for (var i = 21; i < frame.length; i++) {
        frame[i] = _rnd.nextInt(256);
      }
      sender.ws.add(frame);
      await sender.next('file_ack', (m) => m['index'] == index);
      final relayed = await receiver.next('__binary');
      expect((relayed['data'] as List<int>).length, frame.length);
    }

    sender.send({
      'type': 'file_end',
      'roomId': room.roomId,
      'transferId': transferId,
      'id': 'file-1',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'iv': _b64(12),
      'ciphertext': _b64(60),
      'mac': _b64(16),
    });
    final message = await receiver.next('message', (m) => m['id'] == 'file-1');
    expect(message['transferId'], transferId);

    await sender.close();
    await receiver.close();
  });

  test('a file over 10 MB is refused, and exactly 10 MB is accepted', () async {
    final sender = await _join(server.boundPort, 'sender');
    final room = await _createRoom(sender, 'cap');
    const maxBytes = 10 * 1024 * 1024;
    final big = _fileId();
    sender.send({
      'type': 'file_start',
      'roomId': room.roomId,
      'transferId': big,
      'size': maxBytes + 1,
      'chunkSize': 512 * 1024,
      'chunks': 21,
    });
    expect((await sender.next('error'))['message'], 'File is empty or larger than 10 MB');

    final exact = _fileId();
    sender.send({
      'type': 'file_start',
      'roomId': room.roomId,
      'transferId': exact,
      'size': maxBytes,
      'chunkSize': 512 * 1024,
      'chunks': 20,
    });
    // Exactly 10 MB is allowed: no error arrives for the second start.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(sender.hasInbox('error'), isFalse);
    await sender.close();
  });

  test('chunks out of order and from a non-sender are refused', () async {
    final sender = await _join(server.boundPort, 'sender');
    final room = await _createRoom(sender, 'order');
    final other = await _join(server.boundPort, 'other');
    await _joinRoom(other, room.roomId);
    await sender.next('member_joined');

    final id = _fileId();
    sender.send({
      'type': 'file_start',
      'roomId': room.roomId,
      'transferId': id,
      'size': 300 * 1024,
      'chunkSize': 256 * 1024,
      'chunks': 2,
    });
    await other.next('file_start');

    // Chunk 1 before chunk 0.
    sender.ws.add(_frame(id, 1, 1000));
    expect((await sender.next('error'))['message'], 'Chunk out of order');

    // Another member cannot send chunks for this transfer.
    other.ws.add(_frame(id, 0, 1000));
    expect((await other.next('error'))['message'], 'Unknown file transfer');

    await sender.close();
    await other.close();
  });

  test('the room memory budget drops the oldest encrypted messages first', () async {
    await server.stop();
    server = ChatServer(port: 0, host: '127.0.0.1', roomCipherBudget: 150);
    await server.start();

    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'budget');
    // Each envelope is about 56 characters of ciphertext: only two fit in 150.
    for (final id in ['b1', 'b2', 'b3']) {
      owner.send({'type': 'message', 'roomId': room.roomId, ..._envelope(id)});
      await owner.next('message', (m) => m['id'] == id);
    }

    final late = await _join(server.boundPort, 'late');
    late.send({'type': 'join_room', 'roomId': room.roomId, 'publicKey': late.publicKey});
    final joined = await late.next('room_joined');
    final ids = (joined['history'] as List).map((m) => (m as Map)['id']).toList();
    expect(ids, isNot(contains('b1')));
    expect(ids, contains('b3'));

    await owner.close();
    await late.close();
  });

  test('deleted message mode: only the owner changes it, and every member is told', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'modes');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');
    expect(owner.welcome['protocol'], kServerProtocolVersion);

    // A member is refused, with the same wording as other owner commands.
    member.send({'type': 'set_room_settings', 'roomId': room.roomId, 'deletedMessageMode': 'hide'});
    expect((await member.next('error'))['message'], 'Only the room owner can do this');

    // A wrong owner token is refused too.
    owner.send({'type': 'set_room_settings', 'roomId': room.roomId, 'ownerToken': 'nope', 'deletedMessageMode': 'hide'});
    expect((await owner.next('error'))['message'], 'Only the room owner can do this');

    owner.send({
      'type': 'set_room_settings',
      'roomId': room.roomId,
      'ownerToken': room.ownerToken,
      'deletedMessageMode': 'shred',
    });
    expect((await owner.next('error'))['message'], 'Invalid deleted message mode');

    owner.send({
      'type': 'set_room_settings',
      'roomId': room.roomId,
      'ownerToken': room.ownerToken,
      'deletedMessageMode': 'hide',
    });
    final toMember = await member.next('room_settings_updated');
    expect(toMember['deletedMessageMode'], 'hide');
    expect(toMember['roomId'], room.roomId);
    await owner.next('room_settings_updated');

    // A late joiner, and the room list, see the new value.
    final late = await _join(server.boundPort, 'late');
    late.send({'type': 'join_room', 'roomId': room.roomId, 'publicKey': late.publicKey});
    expect((await late.next('room_joined'))['deletedMessageMode'], 'hide');
    late.send({'type': 'list_rooms'});
    final list = await late.next('rooms');
    final listed = (list['rooms'] as List).cast<Map<String, dynamic>>();
    expect(listed.firstWhere((r) => r['id'] == room.roomId)['deletedMessageMode'], 'hide');

    for (final c in [owner, member, late]) {
      await c.close();
    }
  });

  test('deleted message mode is per room and defaults to placeholder', () async {
    final owner = await _join(server.boundPort, 'owner');
    final first = await _createRoom(owner, 'first');
    owner.send({
      'type': 'set_room_settings',
      'roomId': first.roomId,
      'ownerToken': first.ownerToken,
      'deletedMessageMode': 'hide',
    });
    await owner.next('room_settings_updated');
    final second = await _createRoom(owner, 'second');

    final other = await _join(server.boundPort, 'other');
    other.send({'type': 'join_room', 'roomId': second.roomId, 'publicKey': other.publicKey});
    expect((await other.next('room_joined'))['deletedMessageMode'], 'placeholder');
    await owner.close();
    await other.close();
  });

  test('room logo: owner only, validated, broadcast, and returned in replies', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'logo');
    final member = await _join(server.boundPort, 'member');
    await _joinRoom(member, room.roomId);
    await owner.next('member_joined');

    member.send({'type': 'set_room_settings', 'roomId': room.roomId, 'roomIcon': 'star'});
    expect((await member.next('error'))['message'], 'Only the room owner can do this');

    owner.send({'type': 'set_room_settings', 'roomId': room.roomId, 'ownerToken': room.ownerToken, 'roomIcon': 'dragon'});
    expect((await owner.next('error'))['message'], 'Invalid room icon');

    owner.send({'type': 'set_room_settings', 'roomId': room.roomId, 'ownerToken': room.ownerToken});
    expect((await owner.next('error'))['message'], 'Nothing to change');

    owner.send({'type': 'set_room_settings', 'roomId': room.roomId, 'ownerToken': room.ownerToken, 'roomIcon': 'rocket'});
    final update = await member.next('room_settings_updated');
    expect(update['roomIcon'], 'rocket');
    expect(update['deletedMessageMode'], 'placeholder');
    await owner.next('room_settings_updated');

    final late = await _join(server.boundPort, 'late');
    late.send({'type': 'join_room', 'roomId': room.roomId, 'publicKey': late.publicKey});
    expect((await late.next('room_joined'))['roomIcon'], 'rocket');
    late.send({'type': 'list_rooms'});
    final listed = ((await late.next('rooms'))['rooms'] as List).cast<Map<String, dynamic>>();
    expect(listed.firstWhere((r) => r['id'] == room.roomId)['roomIcon'], 'rocket');

    for (final c in [owner, member, late]) {
      await c.close();
    }
  });

  test('user code: carried on messages and member views; invalid codes ignored', () async {
    final owner = await _join(server.boundPort, 'owner', userCode: 'U-ABC123');
    final room = await _createRoom(owner, 'codes');
    final member = await _join(server.boundPort, 'member', userCode: 'not a code');
    await _joinRoom(member, room.roomId);
    final joined = await owner.next('member_joined');
    expect((joined['member'] as Map)['userCode'], isNull);

    owner.send({'type': 'message', 'roomId': room.roomId, ..._envelope('code-1')});
    final got = await member.next('message', (m) => m['id'] == 'code-1');
    expect(got['senderCode'], 'U-ABC123');
    expect(got['senderId'], owner.clientId);
    await owner.next('message', (m) => m['id'] == 'code-1');

    await owner.close();
    await member.close();
  });

  test('history file blobs: relayed to the named member only and size-checked', () async {
    final a = await _join(server.boundPort, 'a');
    final room = await _createRoom(a, 'blobs');
    final b = await _join(server.boundPort, 'b');
    await _joinRoom(b, room.roomId);
    await a.next('member_joined');

    const transfer = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    a.send({
      'type': 'history_chunk',
      'roomId': room.roomId,
      'toId': b.clientId,
      'seq': 0,
      'records': [
        {'id': 'f1', 'ciphertext': 'QUJD', 'iv': 'QUJD', 'mac': 'QUJD', 'transferId': transfer, 'blob': 'QUJDRA=='},
      ],
    });
    final got = await b.next('history_chunk');
    expect((got['records'] as List).first['blob'], 'QUJDRA==');

    a.send({
      'type': 'history_chunk',
      'roomId': room.roomId,
      'toId': b.clientId,
      'seq': 1,
      'records': [
        {'id': 'f2', 'ciphertext': 'QUJD', 'iv': 'QUJD', 'mac': 'QUJD', 'transferId': transfer, 'blob': 'A' * 19000001},
      ],
    });
    expect((await a.next('error'))['message'], contains('too large'));

    await a.close();
    await b.close();
  });

  test('guest page: plain GET on the same port serves the page; other paths 404', () async {
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:${server.boundPort}/'))).close();
      expect(res.statusCode, 200);
      expect(res.headers.contentType?.mimeType, 'text/html');
      expect(res.headers.value('content-security-policy'), contains("connect-src 'self' ws: wss:"));
      final body = await res.transform(utf8.decoder).join();
      expect(body, contains('Local chat'));
      expect(body, kGuestPageHtml);

      final missing = await (await client.getUrl(Uri.parse('http://127.0.0.1:${server.boundPort}/nope'))).close();
      expect(missing.statusCode, 404);
      await missing.drain<void>();
    } finally {
      client.close(force: true);
    }
  });

  test('guest web client: browser connections may chat but not manage rooms', () async {
    final owner = await _join(server.boundPort, 'owner');
    final room = await _createRoom(owner, 'guests');

    final ws = await WebSocket.connect(
      'ws://127.0.0.1:${server.boundPort}',
      headers: {'origin': 'http://192.168.1.5:8080'},
    );
    final guest = _Client(ws, _publicKey());
    guest.send({'type': 'join', 'name': 'WebGuest', 'publicKey': guest.publicKey});
    final welcome = await guest.next('welcome');
    guest.clientId = welcome['clientId'] as String;
    guest.send({'type': 'join_room', 'roomId': room.roomId, 'publicKey': guest.publicKey});
    await guest.next('room_joined');
    await owner.next('member_joined');

    final blocked = <Map<String, dynamic>>[
      {'type': 'delete_room', 'roomId': room.roomId, 'ownerToken': room.ownerToken},
      {'type': 'rename_room', 'roomId': room.roomId, 'name': 'x'},
      {'type': 'set_room_settings', 'roomId': room.roomId, 'ownerToken': room.ownerToken, 'roomIcon': 'star'},
      {'type': 'kick_member', 'roomId': room.roomId, 'clientId': owner.clientId},
      {'type': 'delete_message', 'roomId': room.roomId, 'messageId': 'x'},
    ];
    for (final msg in blocked) {
      guest.send(msg);
      expect((await guest.next('error'))['message'], contains('Guests cannot manage rooms'), reason: '${msg['type']}');
    }

    // Chat still works for a guest.
    guest.send({'type': 'message', 'roomId': room.roomId, ..._envelope('web-1')});
    final got = await owner.next('message', (m) => m['id'] == 'web-1');
    expect(got['senderId'], guest.clientId);
    await guest.close();
    await owner.close();
  });
}

String _fileId() => List<int>.generate(16, (_) => _rnd.nextInt(256))
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

/// A binary file chunk frame: tag 0x46, 16-byte transfer id, uint32 index, payload.
Uint8List _frame(String transferId, int index, int payloadLength) {
  final frame = Uint8List(21 + payloadLength);
  frame[0] = 0x46;
  for (var i = 0; i < 16; i++) {
    frame[1 + i] = int.parse(transferId.substring(i * 2, i * 2 + 2), radix: 16);
  }
  ByteData.sublistView(frame).setUint32(17, index, Endian.big);
  for (var i = 21; i < frame.length; i++) {
    frame[i] = _rnd.nextInt(256);
  }
  return frame;
}
