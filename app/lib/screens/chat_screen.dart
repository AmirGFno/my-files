import 'dart:async';

import 'package:flutter/material.dart';

import '../models/chat_message.dart';
import '../services/ws_service.dart';

/// Live chat inside one room. History is whatever the host keeps in memory.
class ChatScreen extends StatefulWidget {
  final WsService service;
  final String roomId;
  final String roomName;

  const ChatScreen({
    super.key,
    required this.service,
    required this.roomId,
    required this.roomName,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final List<ChatMessage> _messages = [];
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _joined = false;
  bool _leaving = false;

  WsService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _sub = _service.messages.listen(_onMessage);
    _service.status.addListener(_onStatusChanged);
    _service.send({'type': 'join_room', 'roomId': widget.roomId});
  }

  @override
  void dispose() {
    _service.status.removeListener(_onStatusChanged);
    _sub?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _isCurrentRoute => ModalRoute.of(context)?.isCurrent ?? false;

  void _onStatusChanged() {
    // Connection lost: the root screen has already switched to the connect
    // screen, so close this room too.
    if (!_service.isConnected && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _onMessage(Map<String, dynamic> msg) {
    if (!mounted || _leaving) return;
    switch (msg['type']) {
      case 'room_joined':
        if (msg['roomId'] != widget.roomId) return;
        _joined = true;
        setState(() {
          _messages
            ..clear()
            ..addAll(
              (msg['history'] as List)
                  .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m as Map))),
            );
        });
        _scrollToBottom();
        break;
      case 'message':
        if (msg['roomId'] != widget.roomId) return;
        setState(() => _messages.add(ChatMessage.fromJson(msg)));
        _scrollToBottom();
        break;
      case 'room_deleted':
        if (msg['roomId'] != widget.roomId || !_isCurrentRoute) return;
        _showSnack('این روم بسته شد.');
        Navigator.of(context).pop();
        break;
      case 'error':
        if (!_isCurrentRoute) return;
        _showSnack(msg['message']?.toString() ?? 'خطا');
        // If we could not even join, there is nothing to show here.
        if (!_joined) Navigator.of(context).pop();
        break;
    }
  }

  void _showSnack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _send() {
    final text = _inputController.text.trim();
    if (text.isEmpty || !_joined) return;
    _service.send({'type': 'message', 'roomId': widget.roomId, 'text': text});
    _inputController.clear();
  }

  /// Tells the host we left, then returns to the room list.
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    if (_joined) {
      _service.send({'type': 'leave_room', 'roomId': widget.roomId});
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final myId = _service.clientId;
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.roomName),
          leading: IconButton(
            icon: const Icon(Icons.arrow_forward),
            tooltip: 'بازگشت',
            onPressed: _leave,
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? const Center(child: Text('هنوز پیامی نیست.'))
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(12),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) {
                        final m = _messages[i];
                        final mine = m.senderId == myId;
                        return Align(
                          alignment:
                              mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width * 0.75,
                            ),
                            decoration: BoxDecoration(
                              color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  mine ? 'شما' : m.senderName,
                                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                ),
                                const SizedBox(height: 2),
                                Text(m.text),
                                const SizedBox(height: 2),
                                Text(
                                  m.timeLabel,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inputController,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 1000,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(
                          hintText: 'پیام خود را بنویسید...',
                          counterText: '',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'ارسال',
                      onPressed: _joined ? _send : null,
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
