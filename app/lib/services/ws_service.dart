import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Connection state of the chat host.
enum ConnStatus { disconnected, connecting, connected }

/// Thin wrapper around a WebSocket connection to the chat host.
///
/// Incoming JSON messages are published on [messages]. Nothing is persisted
/// here: rooms and messages live only in memory for the app's lifetime.
class WsService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Current connection status (listen for UI updates).
  final ValueNotifier<ConnStatus> status = ValueNotifier(ConnStatus.disconnected);

  /// Human-readable reason for the last disconnect or failed connection.
  String? lastError;

  /// The clientId assigned by the server after a successful join.
  String? clientId;

  /// Every server message, decoded from JSON.
  Stream<Map<String, dynamic>> get messages => _controller.stream;

  bool get isConnected => status.value == ConnStatus.connected;

  /// Connects to [url] and joins with [name]. Throws on failure.
  Future<void> connect(String url, String name) async {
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
        onError: (Object error) => _onLost('Connection error: $error', welcome),
        onDone: () => _onLost('Connection closed', welcome),
        cancelOnError: true,
      );

      channel.sink.add(jsonEncode({'type': 'join', 'name': name}));
      await welcome.future.timeout(const Duration(seconds: 8));
      status.value = ConnStatus.connected;
    } catch (e) {
      await disconnect();
      lastError = _describe(e);
      status.value = ConnStatus.disconnected;
      rethrow;
    }
  }

  void _onData(dynamic data, Completer<void> welcome) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(data as String) as Map<String, dynamic>;
    } catch (_) {
      return; // Ignore malformed frames.
    }
    if (msg['type'] == 'welcome') {
      clientId = msg['clientId'] as String?;
      if (!welcome.isCompleted) welcome.complete();
    } else if (msg['type'] == 'error' && !welcome.isCompleted) {
      welcome.completeError(msg['message']?.toString() ?? 'Join failed');
      return;
    }
    _controller.add(msg);
  }

  void _onLost(String reason, Completer<void> welcome) {
    if (!welcome.isCompleted) {
      welcome.completeError(reason);
      return;
    }
    if (status.value == ConnStatus.disconnected) return;
    lastError = reason;
    _cleanup();
    status.value = ConnStatus.disconnected;
  }

  /// Sends a JSON message to the server. No-op when not connected.
  void send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !isConnected) return;
    channel.sink.add(jsonEncode(payload));
  }

  /// Closes the connection and resets state.
  Future<void> disconnect() async {
    final channel = _channel;
    _cleanup();
    if (channel != null) {
      try {
        await channel.sink.close();
      } catch (_) {}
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
    if (e is TimeoutException) return 'Host did not respond (check address and network)';
    if (e is String) return e;
    return 'Could not connect: $e';
  }
}
