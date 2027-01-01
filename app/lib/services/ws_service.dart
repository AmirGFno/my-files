import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../i18n/strings.dart';

/// Connection state of the chat host.
enum ConnStatus { disconnected, connecting, connected }

/// Wire protocol version. Must match PROTOCOL_VERSION in server/index.js.
const int kProtocolVersion = 3;

/// Thin wrapper around one WebSocket connection to the chat host.
///
/// Every server message is decoded from JSON and published on [messages].
/// Nothing is persisted here.
class WsService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Current connection status (listen for UI updates).
  final ValueNotifier<ConnStatus> status = ValueNotifier(ConnStatus.disconnected);

  /// Human-readable reason for the last failure. Kept after disconnect.
  String? lastError;

  /// The clientId the server assigned for this connection.
  String? clientId;

  /// This device's permanent user code (sent on join).
  String? userCode;

  /// Rooms the host has deleted, as announced in the last welcome.
  List<String> deletedRoomIds = const [];

  /// Owner tokens of the rooms this device created or was restored as owner
  /// of (roomId -> token). Kept in memory only, for this app session.
  final Map<String, String> ownerTokens = {};

  /// Rooms this device is recreating (restore). Their room_created reply must not open a new screen.
  final Set<String> restoringRooms = {};

  Stream<Map<String, dynamic>> get messages => _controller.stream;

  bool get isConnected => status.value == ConnStatus.connected;

  /// Connects to [url], joins with [name] and [publicKey]. Throws on failure.
  Future<void> connect(String url, String name, String publicKey, {String? userCode}) async {
    this.userCode = userCode;
    await disconnect();
    lastError = null;
    status.value = ConnStatus.connecting;

    final welcome = Completer<void>();
    try {
      final channel = WebSocketChannel.connect(Uri.parse(url));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 8));

      _subscription = channel.stream.listen(
        (data) => _onData(data, welcome),
        onError: (Object error) => _onLost(_describe(error), welcome),
        onDone: () => _onLost(S.t('connectionLost'), welcome),
        cancelOnError: true,
      );

      channel.sink.add(jsonEncode({
        'type': 'join',
        'name': name,
        'publicKey': publicKey,
        if (userCode != null) 'userCode': userCode,
      }));
      await welcome.future.timeout(const Duration(seconds: 8));
      status.value = ConnStatus.connected;
    } catch (e) {
      lastError = _describe(e);
      await disconnect();
      rethrow;
    }
  }

  void _onData(dynamic data, Completer<void> welcome) {
    if (data is! String) {
      // Binary frames carry file chunks. Published as raw bytes.
      if (data is List<int>) {
        _controller.add({'type': '__binary', 'data': data is Uint8List ? data : Uint8List.fromList(data)});
      }
      return;
    }
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return; // Ignore malformed frames.
    }
    if (msg['type'] == 'welcome') {
      if (msg['protocol'] != kProtocolVersion) {
        // An old server is still running on this port (for example from an earlier build).
        if (!welcome.isCompleted) welcome.completeError(S.t('protocolMismatch'));
        return;
      }
      clientId = msg['clientId'] as String?;
      // Kept here too: the welcome is delivered before anyone subscribes to the
      // stream after connect, so the deleted-room list is read from this field.
      final deleted = msg['deletedRoomIds'];
      deletedRoomIds = deleted is List ? deleted.whereType<String>().toList() : <String>[];
      if (!welcome.isCompleted) welcome.complete();
      // Listeners need the welcome too: it carries the deleted-room list.
      _controller.add(msg);
      return;
    }
    if (msg['type'] == 'room_created') {
      final room = msg['room'];
      final token = msg['ownerToken'];
      if (room is Map && token is String) ownerTokens[room['id'].toString()] = token;
    }
    if (msg['type'] == 'room_deleted') {
      ownerTokens.remove(msg['roomId']);
    }
    if (msg['type'] == 'error' && !welcome.isCompleted) {
      welcome.completeError(msg['message']?.toString() ?? S.t('connectFailed'));
      return;
    }
    _controller.add(msg);
  }

  void _onLost(String reason, Completer<void> welcome) {
    if (!welcome.isCompleted) {
      welcome.completeError(reason);
      return;
    }
    if (status.value != ConnStatus.connected) return;
    lastError = reason;
    _cleanup();
    status.value = ConnStatus.disconnected;
  }

  /// Sends a JSON message. Returns false (and sends nothing) when not connected.
  bool send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !isConnected) return false;
    channel.sink.add(jsonEncode(payload));
    return true;
  }

  /// Sends one binary frame (a file chunk). Returns false when not connected.
  bool sendBytes(Uint8List bytes) {
    final channel = _channel;
    if (channel == null || !isConnected) return false;
    channel.sink.add(bytes);
    return true;
  }

  /// Closes the connection and resets state.
  Future<void> disconnect() async {
    final channel = _channel;
    _cleanup();
    if (channel != null) {
      try {
        await channel.sink.close().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Closing is best effort.
      }
    }
    status.value = ConnStatus.disconnected;
  }

  void _cleanup() {
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    clientId = null;
  }

  String _describe(Object e) {
    if (e is TimeoutException) return S.t('hostTimeout');
    if (e is String) return e;
    return '${S.t('connectFailed')} ($e)';
  }
}
