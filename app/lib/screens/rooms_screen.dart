import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ws_service.dart';
import 'chat_screen.dart';

/// Lists active rooms, lets the user create one, and opens a room.
class RoomsScreen extends StatefulWidget {
  final WsService service;

  const RoomsScreen({super.key, required this.service});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  List<Map<String, dynamic>> _rooms = [];
  StreamSubscription<Map<String, dynamic>>? _sub;

  WsService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _sub = _service.messages.listen(_onMessage);
    _refresh();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _refresh() => _service.send({'type': 'list_rooms'});

  void _onMessage(Map<String, dynamic> msg) {
    switch (msg['type']) {
      case 'rooms':
        if (!mounted) return;
        setState(() {
          _rooms = (msg['rooms'] as List)
              .map((r) => Map<String, dynamic>.from(r as Map))
              .toList();
        });
        break;
      case 'room_deleted':
        if (!mounted) return;
        setState(() {
          _rooms.removeWhere((r) => r['id'] == msg['roomId']);
        });
        break;
      case 'room_created':
        {
          // Only the creator receives this; open the new room right away.
          final room = Map<String, dynamic>.from(msg['room'] as Map);
          _openRoom(room['id'] as String, room['name'] as String);
        }
        break;
      case 'error':
        // The chat screen handles its own errors; only show ours here.
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          _showSnack(msg['message']?.toString() ?? 'خطا');
        }
        break;
    }
  }

  void _showSnack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openRoom(String id, String name) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(service: _service, roomId: id, roomName: name),
      ),
    );
    // Member counts may have changed while we were inside.
    _refresh();
  }

  Future<void> _showCreateDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ساخت روم جدید'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 50,
          decoration: const InputDecoration(labelText: 'نام روم'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('ساخت'),
          ),
        ],
      ),
    );
    controller.dispose();

    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    // The server replies with room_created, which opens the room.
    _service.send({'type': 'create_room', 'name': trimmed});
  }

  Future<void> _disconnect() => _service.disconnect();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('روم‌های فعال'),
        actions: [
          IconButton(
            tooltip: 'به‌روزرسانی',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
          IconButton(
            tooltip: 'قطع اتصال',
            icon: const Icon(Icons.logout),
            onPressed: _disconnect,
          ),
        ],
      ),
      body: _rooms.isEmpty
          ? const Center(
              child: Text(
                'روم فعالی وجود ندارد.\nیک روم جدید بسازید.',
                textAlign: TextAlign.center,
              ),
            )
          : RefreshIndicator(
              onRefresh: () async => _refresh(),
              child: ListView.separated(
                itemCount: _rooms.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final room = _rooms[i];
                  final count = room['memberCount'] as int? ?? 0;
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.forum_outlined)),
                    title: Text(room['name'] as String),
                    subtitle: Text('$count عضو'),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => _openRoom(room['id'] as String, room['name'] as String),
                  );
                },
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showCreateDialog,
        icon: const Icon(Icons.add),
        label: const Text('ساخت روم جدید'),
      ),
    );
  }
}
