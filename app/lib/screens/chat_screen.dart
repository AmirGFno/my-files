import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../models/chat_item.dart';
import '../services/room_controller.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/linked_text.dart';
import '../widgets/status_dot.dart';

/// Live, end-to-end encrypted chat inside one room.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.roomId, required this.roomName});

  final String roomId;
  final String roomName;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

/// Distance from the bottom (in logical pixels) still counted as "at the end".
const double _nearEnd = 160;

class _ChatScreenState extends State<ChatScreen> {
  late final RoomController _room;
  late final StreamSubscription<RoomEvent> _eventSub;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _itemKeys = {};
  ReplyRef? _replyTo;
  bool _popped = false;
  bool _showJump = false;

  @override
  void initState() {
    super.initState();
    final app = AppScope.read(context);
    _room = RoomController(ws: app.ws, crypto: app.crypto, roomId: widget.roomId);
    _room.addListener(_onRoomChanged);
    _eventSub = _room.events.listen(_onEvent);
    _scroll.addListener(_onScroll);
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

  bool get _nearBottom => !_scroll.hasClients || _scroll.position.extentAfter < _nearEnd;

  void _onScroll() {
    final away = !_nearBottom;
    if (away != _showJump && mounted) setState(() => _showJump = away);
  }

  void _onRoomChanged() {
    if (!mounted) return;
    final wasNear = _nearBottom;
    setState(() {});
    if (wasNear) _scrollToEnd();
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

  void _scrollToEnd({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty || !_room.canSend) return;
    final reply = _replyTo;
    _input.clear();
    setState(() => _replyTo = null);
    _room.send(text, replyTo: reply);
    _scrollToEnd();
  }

  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// Desktop: Enter sends, Shift+Enter adds a new line. Mobile uses the send button.
  KeyEventResult _onInputKey(FocusNode node, KeyEvent event) {
    if (_isDesktop &&
        event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _startReply(ChatItem item) {
    final me = AppScope.read(context).ws.clientId;
    final text = item.text ?? '';
    setState(() {
      _replyTo = ReplyRef(
        id: item.id,
        senderName: item.senderId == me ? S.t('you') : item.senderName,
        snippet: String.fromCharCodes(text.runes.take(100)),
      );
    });
  }

  void _jumpTo(String id) {
    final context = _itemKeys[id]?.currentContext;
    if (context == null) {
      _snack(S.t('quotedMissing'));
      return;
    }
    Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 260), alignment: 0.5);
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _showActions(ChatItem item) async {
    if (item.state != ItemState.ready || item.text == null) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: Text(S.t('reply')),
              onTap: () => Navigator.pop(ctx, 'reply'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: Text(S.t('copyText')),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'reply') {
      _startReply(item);
    } else if (choice == 'copy') {
      await Clipboard.setData(ClipboardData(text: item.text!));
      if (mounted) _snack(S.t('copied'));
    }
  }

  Color _keyColor(Palette p) => switch (_room.keyState) {
        KeyState.exchanging => p.accentSoft,
        KeyState.ready => p.accent,
        KeyState.failed => p.danger,
      };

  String _keyText() {
    if (!_room.joined) {
      return _room.joinState == JoinState.failed ? S.t('joinFailed') : S.t('joiningRoom');
    }
    return switch (_room.keyState) {
      KeyState.exchanging => S.t('keyExchanging'),
      KeyState.ready => S.t('keyReady'),
      KeyState.failed => S.t('keyFailed'),
    };
  }

  /// Date separators, plus the messages in order.
  List<Object> _rows() {
    final rows = <Object>[];
    String? lastDay;
    for (final item in _room.messages) {
      final t = item.localTime;
      final day = '${t.year}-${t.month}-${t.day}';
      if (day != lastDay) {
        rows.add(t);
        lastDay = day;
      }
      rows.add(item);
    }
    return rows;
  }

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return S.t('today');
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return localDigits('${d.year}/$mm/$dd');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final me = app.ws.clientId;

    // The connection dropped while we were in the room: go back.
    if (app.phase != Phase.connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pop());
    }

    final rows = _rows();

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
                  S.t('members', {'n': localDigits('${_room.memberCount}')}),
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_room.keyState == KeyState.failed && _room.joined)
            TextButton(onPressed: _room.retryKeyExchange, child: Text(S.t('retry'))),
          Padding(
            padding: const EdgeInsets.only(right: 16, left: 8),
            child: Center(child: StatusDot(color: _keyColor(p))),
          ),
        ],
      ),
      body: AppBackground(
        child: _room.joinState == JoinState.failed
            ? _JoinFailed(message: _room.joinError ?? S.t('joinFailed'), onRetry: _room.retryJoin, palette: p)
            : _room.joinState == JoinState.joining
                ? Center(child: Text(S.t('joiningRoom'), style: TextStyle(color: p.textMuted)))
                : _room.messages.isEmpty
                    ? Center(child: Text(S.t('noMessages'), style: TextStyle(color: p.textMuted)))
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final row = rows[i];
                          if (row is DateTime) {
                            return _DateChip(label: _dayLabel(row), palette: p);
                          }
                          final item = row as ChatItem;
                          final key = _itemKeys.putIfAbsent(item.id, () => GlobalKey());
                          final mine = item.senderId == me;
                          return KeyedSubtree(
                            key: key,
                            child: _Bubble(
                              item: item,
                              mine: mine,
                              palette: p,
                              onLongPress: () => _showActions(item),
                              onQuoteTap: _jumpTo,
                            ),
                          );
                        },
                      ),
      ),
      floatingActionButton: _showJump
          ? FloatingActionButton.small(
              tooltip: S.t('jumpToLatest'),
              onPressed: () => _scrollToEnd(),
              child: const Icon(Icons.arrow_downward),
            )
          : null,
      bottomNavigationBar: Material(
        color: p.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_replyTo != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.only(right: 4, top: 4, bottom: 4),
                    decoration: BoxDecoration(
                      color: p.card,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Container(width: 3, height: 34, color: p.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                S.t('replyingTo', {'name': _replyTo!.senderName}),
                                style: TextStyle(color: p.accent, fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                _replyTo!.snippet,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.textMuted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() => _replyTo = null),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Focus(
                        onKeyEvent: _onInputKey,
                        child: TextField(
                          controller: _input,
                          enabled: _room.canSend,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: 1000,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: InputDecoration(
                            hintText: _room.canSend
                                ? S.t('typeMessage')
                                : (_room.joined ? S.t('keyExchanging') : S.t('joiningRoom')),
                            counterText: '',
                          ),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when joining the room failed: the reason and a retry button.
class _JoinFailed extends StatelessWidget {
  const _JoinFailed({required this.message, required this.onRetry, required this.palette});

  final String message;
  final VoidCallback onRetry;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: palette.danger, size: 40),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: TextStyle(color: palette.text)),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: Text(S.t('retry'))),
          ],
        ),
      ),
    );
  }
}

/// A centered pill with the day, between messages of different days.
class _DateChip extends StatelessWidget {
  const _DateChip({required this.label, required this.palette});

  final String label;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.border),
          ),
          child: Text(label, style: TextStyle(color: palette.textMuted, fontSize: 12)),
        ),
      ),
    );
  }
}

/// One message bubble with a short entrance animation.
class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.item,
    required this.mine,
    required this.palette,
    required this.onLongPress,
    required this.onQuoteTap,
  });

  final ChatItem item;
  final bool mine;
  final Palette palette;
  final VoidCallback onLongPress;
  final void Function(String id) onQuoteTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;

    final Widget body = switch (item.state) {
      ItemState.ready => LinkedText(
          text: item.text ?? '',
          style: TextStyle(color: p.text),
          linkColor: p.accent,
        ),
      ItemState.pending => Text(
          S.t('waitingKey'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      ItemState.failed => Text(S.t('cannotDecrypt'), style: TextStyle(color: p.danger)),
    };

    final reply = item.replyTo;

    final bubble = Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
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
              if (reply != null) ...[
                const SizedBox(height: 4),
                InkWell(
                  onTap: () => onQuoteTap(reply.id),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.only(right: 6, top: 4, bottom: 4),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(width: 3, color: p.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  reply.senderName,
                                  style: TextStyle(color: p.accent, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  reply.snippet,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.textMuted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 2),
              body,
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(item.timeLabel, style: TextStyle(color: p.textMuted, fontSize: 11)),
                  if (mine && item.sendStatus != null) ...[
                    const SizedBox(width: 4),
                    _StatusIcon(status: item.sendStatus!, palette: p),
                  ],
                ],
              ),
            ],
          ),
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

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status, required this.palette});

  final SendStatus status;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (status) {
      SendStatus.sending => (Icons.schedule, palette.textMuted, S.t('sending')),
      SendStatus.sent => (Icons.done_all, palette.accent, S.t('sent')),
      SendStatus.failed => (Icons.error_outline, palette.danger, S.t('sendFailed')),
    };
    return Tooltip(message: label, child: Icon(icon, size: 13, color: color));
  }
}
