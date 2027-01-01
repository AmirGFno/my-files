import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../models/room_icons.dart';
import '../models/room_list_diff.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/window_controls.dart';
import 'chat_screen.dart';
import 'config_screen.dart';

/// Lists active rooms and lets the user create one or open one.
class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> with WidgetsBindingObserver {
  /// How often the list asks the host for its rooms while the screen is shown.
  static const _refreshEvery = Duration(seconds: 5);

  List<Map<String, dynamic>> _rooms = [];
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _timer;
  late final AppController _app;
  bool _started = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _app = AppScope.read(context);
    _sub = _app.ws.messages.listen(_onMessage);
    _refresh();
    _startTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Stop polling while the app is in the background.
    _visible = state == AppLifecycleState.resumed;
    if (_visible) {
      _startTimer();
    } else {
      _stopTimer();
    }
  }

  /// Polls the host only while this screen is the visible route.
  void _startTimer() {
    _timer?.cancel();
    _timer = null;
    if (!mounted || !_visible) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _timer = Timer.periodic(_refreshEvery, (_) => _tick());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _tick() {
    if (!mounted || !_visible) return;
    // A room is open on top of this list: pause until it is popped.
    if (ModalRoute.of(context)?.isCurrent != true) {
      _stopTimer();
      return;
    }
    if (_timer == null) _startTimer();
    // The Wi-Fi address can change while the host runs; re-read it each tick.
    unawaited(_app.refreshHostAddress());
    if (_app.phase != Phase.connected) return;
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    _sub?.cancel();
    super.dispose();
  }

  void _refresh() => _app.ws.send({'type': 'list_rooms'});

  /// Rooms this device still has but the host does not list (for example after
  /// a host restart). Opening one offers to restore it.
  Future<void> _addLocalRooms() async {
    final known = await _app.store.knownRooms();
    if (!mounted) return;
    setState(() {
      final listed = _rooms.map((r) => r['id']).toSet();
      for (final entry in known.entries) {
        if (listed.contains(entry.key)) continue;
        _rooms.add({'id': entry.key, 'name': entry.value, 'memberCount': 0, 'local': true});
      }
    });
  }

  void _onMessage(Map<String, dynamic> msg) {
    if (!mounted) return;
    switch (msg['type']) {
      case 'rooms':
        final next = (msg['rooms'] as List).cast<Map<String, dynamic>>().toList();
        // Rebuild only on a real change; an identical list keeps the screen still.
        if (roomListChanged(_rooms, next)) {
          setState(() => _rooms = next);
        }
        _addLocalRooms();
      case 'room_deleted':
        setState(() => _rooms.removeWhere((r) => r['id'] == msg['roomId']));
      case 'room_renamed':
        setState(() {
          for (final r in _rooms) {
            if (r['id'] == msg['roomId']) r['name'] = msg['name'];
          }
        });
      case 'room_created':
        // Only the creator gets this reply, so open the new room right away.
        final room = msg['room'] as Map<String, dynamic>;
        if (_app.ws.restoringRooms.contains(room['id'])) break;
        _openRoom(room['id'] as String, room['name'] as String);
      case 'error':
        _snack(msg['message']?.toString() ?? '');
    }
  }

  void _snack(String text) {
    if (text.isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openRoom(String id, String name) async {
    if (!mounted) return;
    // Pause polling while the room is open; it restarts once we are back here.
    _stopTimer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ChatScreen(roomId: id, roomName: name)),
    );
    if (!mounted) return;
    // Member counts may have changed while we were inside.
    _refresh();
    _startTimer();
  }

  /// Actions from the list ⋮ menu: open, leave (this device only), delete (owner).
  Future<void> _onRoomAction(String action, Map<String, dynamic> room) async {
    final id = room['id'] as String;
    final token = _app.ws.ownerTokens[id];
    switch (action) {
      case 'open':
        await _openRoom(id, room['name'] as String);
      case 'leave':
        // Leaving only removes the room and its local copy from this device.
        await _app.store.deleteRoom(id);
        if (mounted) {
          setState(() => _rooms.removeWhere((r) => r['id'] == id));
        }
      case 'delete':
        if (token == null) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            content: Text(S.t('deleteRoomConfirm')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.t('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(S.t('deleteRoom'))),
            ],
          ),
        );
        if (ok == true) {
          _app.ws.send({'type': 'delete_room', 'roomId': id, 'ownerToken': token});
          await _app.store.deleteRoom(id);
        }
      case 'clearHistory':
        final clear = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            content: Text(S.t('clearLocalHistoryConfirm')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.t('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(S.t('clearLocalHistory'))),
            ],
          ),
        );
        if (clear == true) {
          await _app.store.clearHistory(id);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(S.t('historyCleared'))));
          }
        }
    }
  }

  Future<void> _createRoom() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NewRoomDialog(),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    // The server answers with room_created (which also carries the owner
    // token, stored by WsService), and that opens the room.
    _app.ws.send({'type': 'create_room', 'name': trimmed});
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: GlassBar(palette: AppScope.of(context).palette),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('roomsTitle'), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (app.localAddress != null)
              Text(
                app.localAddress!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: S.t('refresh'),
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
          IconButton(
            tooltip: S.t('settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ConfigScreen(isSetup: false)),
              );
            },
          ),
          IconButton(
            tooltip: S.t('disconnect'),
            icon: const Icon(Icons.logout),
            onPressed: app.disconnectByUser,
          ),
          WindowControls(palette: p),
        ],
      ),
      body: AppBackground(
        child: RefreshIndicator(
          onRefresh: () async => _refresh(),
          child: _rooms.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    const SizedBox(height: 160),
                    Center(
                      child: Text(
                        S.t('noRooms'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.textMuted),
                      ),
                    ),
                  ],
                )
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: _rooms.length,
                  itemBuilder: (context, i) {
                    final room = _rooms[i];
                    final count = room['memberCount'] as int? ?? 0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Panel(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          leading: CircleAvatar(
                            backgroundColor: p.accent.withValues(alpha: 0.15),
                            child: Icon(roomIconFor(roomIconIdOf(room)), color: p.accent),
                          ),
                          title: Text(room['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            room['local'] == true ? S.t('notOnServer') : S.t('members', {'n': '$count'}),
                          ),
                          trailing: PopupMenuButton<String>(
                            tooltip: S.t('menuMore'),
                            icon: Icon(Icons.more_vert, color: p.textMuted),
                            onSelected: (action) => _onRoomAction(action, room),
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'open', child: Text(S.t('menuOpen'))),
                              PopupMenuItem(value: 'leave', child: Text(S.t('leaveRoomList'))),
                              if (_app.ws.ownerTokens.containsKey(room['id']))
                                PopupMenuItem(value: 'delete', child: Text(S.t('deleteRoom'))),
                            ],
                          ),
                          onTap: () => _openRoom(room['id'] as String, room['name'] as String),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createRoom,
        icon: const Icon(Icons.add),
        label: Text(S.t('createRoom')),
      ),
    );
  }
}

/// Dialog that asks for a room name. It owns its controller so the controller
/// is not disposed while the dialog is still animating out.
class _NewRoomDialog extends StatefulWidget {
  const _NewRoomDialog({this.title, this.initial = ''});

  final String? title;
  final String initial;

  @override
  State<_NewRoomDialog> createState() => _NewRoomDialogState();
}

class _NewRoomDialogState extends State<_NewRoomDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title ?? S.t('createRoom')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        decoration: InputDecoration(labelText: S.t('roomNameLabel')),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(S.t('create')),
        ),
      ],
    );
  }
}
