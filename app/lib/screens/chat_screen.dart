import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../models/chat_item.dart';
import '../services/room_controller.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/status_dot.dart';

/// Live, end-to-end encrypted chat inside one room.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.roomId, required this.roomName});

  final String roomId;
  final String roomName;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final RoomController _room;
  late final StreamSubscription<RoomEvent> _eventSub;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    final app = AppScope.read(context);
    _room = RoomController(ws: app.ws, crypto: app.crypto, roomId: widget.roomId);
    _room.addListener(_onRoomChanged);
    _eventSub = _room.events.listen(_onEvent);
  }

  @override
  void dispose() {
    _room.removeListener(_onRoomChanged);
    _eventSub.cancel();
    // Leaving the screen leaves the room and drops the room key from memory.
    _room.leave();
    _room.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onRoomChanged() {
    if (!mounted) return;
    setState(() {});
    _scrollToEnd();
  }

  void _onEvent(RoomEvent event) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(event.message)));
    if (event.roomClosed) _pop();
  }

  void _pop() {
    if (_popped) return;
    _popped = true;
    Navigator.of(context).maybePop();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty || !_room.canSend) return;
    _input.clear();
    _room.send(text);
  }

  Color _keyColor(Palette p) => switch (_room.keyState) {
        KeyState.exchanging => p.accentSoft,
        KeyState.ready => p.accent,
        KeyState.failed => p.danger,
      };

  String _keyText() => switch (_room.keyState) {
        KeyState.exchanging => S.t('keyExchanging'),
        KeyState.ready => S.t('keyReady'),
        KeyState.failed => S.t('keyFailed'),
      };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;

    // The connection dropped while we were in the room: go back.
    if (app.phase != Phase.connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pop());
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.roomName),
            Row(
              children: [
                Flexible(
                  child: Text(
                    _keyText(),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: _keyColor(p)),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.lock_outline, size: 12, color: _keyColor(p)),
                const SizedBox(width: 8),
                Text(
                  S.t('members', {'n': '${_room.members.length}'}),
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_room.keyState == KeyState.failed)
            TextButton(
              onPressed: _room.retryKeyExchange,
              child: Text(S.t('retry')),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 16, left: 8),
            child: Center(child: StatusDot(color: _keyColor(p))),
          ),
        ],
      ),
      body: AppBackground(
        child: Column(
          children: [
            Expanded(
              child: _room.messages.isEmpty
                  ? Center(child: Text(S.t('noMessages'), style: TextStyle(color: p.textMuted)))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(12),
                      itemCount: _room.messages.length,
                      itemBuilder: (context, i) {
                        final item = _room.messages[i];
                        return _Bubble(
                          item: item,
                          mine: item.senderId == _room.selfId,
                          palette: p,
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
                        controller: _input,
                        enabled: _room.canSend,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 1000,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: S.t('typeMessage'),
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: S.t('typeMessage'),
                      onPressed: _room.canSend ? _send : null,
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

/// One message bubble with a short entrance animation.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.item, required this.mine, required this.palette});

  final ChatItem item;
  final bool mine;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;

    final Widget body = switch (item.state) {
      ItemState.ready => Text(item.text ?? ''),
      ItemState.pending => Text(
          S.t('waitingKey'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      ItemState.failed => Text(S.t('cannotDecrypt'), style: TextStyle(color: p.danger)),
    };

    final bubble = Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.75),
        decoration: BoxDecoration(
          color: mine ? p.bubbleMine : p.bubbleOther,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: mine ? p.accent.withValues(alpha: 0.4) : p.border),
          boxShadow: p.dark ? [BoxShadow(color: p.glow, blurRadius: 8)] : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  mine ? S.t('you') : item.senderName,
                  style: TextStyle(color: p.accent, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: S.t('encrypted'),
                  child: Icon(Icons.lock_outline, size: 12, color: p.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 2),
            body,
            const SizedBox(height: 2),
            Text(item.timeLabel, style: TextStyle(color: p.textMuted, fontSize: 11)),
          ],
        ),
      ),
    );

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(offset: Offset(0, 8 * (1 - value)), child: child),
        );
      },
      child: bubble,
    );
  }
}
