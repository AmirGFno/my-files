import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../models/room_icons.dart';
import '../models/chat_item.dart';
import '../services/room_controller.dart';
import '../theme/palette.dart';
import 'chat_room_menus.dart';
import '../widgets/chat_backgrounds.dart';
import '../widgets/glass.dart';
import '../widgets/linked_text.dart';
import '../widgets/status_dot.dart';
import '../widgets/window_controls.dart';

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

/// Text preview is capped so a large text file cannot freeze the dialog.
const int _previewChars = 20000;

class _ChatScreenState extends State<ChatScreen> {
  late final RoomController _room;
  late final StreamSubscription<RoomEvent> _eventSub;
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _itemKeys = {};
  ReplyRef? _replyTo;
  bool _popped = false;
  bool _showJump = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onInputFocus);
    final app = AppScope.read(context);
    _room = RoomController(
      ws: app.ws,
      crypto: app.crypto,
      store: app.store,
      roomId: widget.roomId,
      saveFilesLocally: () => app.saveFilesLocally,
    );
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
    _inputFocus.removeListener(_onInputFocus);
    _inputFocus.dispose();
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
    if (_room.roomMissing && !_restorePrompted) {
      _restorePrompted = true;
      _askRestore();
    }
  }

  bool _restorePrompted = false;

  /// The host does not know this room (restart, or it was never recreated).
  /// Offers to recreate it with the same id and the key already on this device.
  Future<void> _askRestore() async {
    final roomName = _room.name.isEmpty ? widget.roomName : _room.name;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Text(S.t('roomMissingRestore', {'name': roomName})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'delete'), child: Text(S.t('deleteFromDevice'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'restore'), child: Text(S.t('restoreRoom'))),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'restore') {
      final result = await _room.restore(roomName);
      switch (result) {
        case RestoreResult.restored:
        case RestoreResult.joinExisting:
          _snack(S.t('roomRestored'));
        case RestoreResult.deleted:
          // The host deleted this chat on purpose: do not offer it again.
          _room.deleteFromDevice();
          _snack(S.t('roomDeletedByHost'));
          _pop();
        case RestoreResult.failed:
          _snack(S.t('restoreFailed'));
          _restorePrompted = false;
      }
      return;
    }
    if (choice == 'delete') {
      _room.deleteFromDevice();
      _pop();
    }
  }

  Future<void> _confirmDeleteLocal() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(S.t('deleteFromDeviceConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.t('deleteFromDevice'))),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    _room.deleteFromDevice();
    _pop();
  }

  void _onEvent(RoomEvent event) {
    if (!mounted) return;
    if (event.historyPrompt) {
      _askHistory();
      return;
    }
    _snack(event.message);
    if (event.roomClosed) _pop();
  }

  /// Shown when this device is missing older messages the host still holds.
  Future<void> _askHistory() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(S.t('historyPromptBody')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.t('historyNo'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.t('historyYes'))),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    if (!_room.requestHistory()) _snack(S.t('historyUnavailable'));
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(S.t('clearLocalHistoryConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.t('clearLocalHistory'))),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await _room.clearLocalHistory();
    _snack(S.t('historyCleared'));
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _pop() {
    if (_popped) return;
    _popped = true;
    // Close any dialog open above this screen first, then this route.
    // Navigator.pop ignores PopScope, which blocks the system back gesture.
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null) nav.popUntil((r) => r == route);
    nav.pop();
  }

  /// Back gesture or button. An owner gets a choice: delete the room or keep it open.
  Future<void> _onBackPressed() async {
    if (!_room.canManage) {
      _pop();
      return;
    }
    final choice = await showDialog<_LeaveChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.t('leaveRoomTitle')),
        content: Text(S.t('leaveRoomBody')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.t('cancel'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _LeaveChoice.keep),
            child: Text(S.t('leaveKeep')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _LeaveChoice.delete),
            child: Text(S.t('deleteAndLeave')),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == _LeaveChoice.delete && !_room.deleteRoom()) {
      _snack(S.t('notConnected'));
      return;
    }
    _pop();
  }

  /// Full room menu, opened by tapping the header. Role-based items.
  Future<void> _showRoomSheet() async {
    final p = AppScope.read(context).palette;
    final action = await showModalBottomSheet<RoomMenuAction>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final item in roomSheetItems(canManage: _room.canManage))
              ListTile(
                leading: Icon(item.icon, color: item.danger ? p.danger : p.textMuted),
                title: Text(
                  S.t(item.label),
                  style: TextStyle(color: item.danger ? p.danger : null),
                ),
                onTap: () => Navigator.pop(ctx, item.action),
              ),
            ListTile(
              leading: Icon(Icons.link_off, color: p.textMuted),
              title: Text(S.t('deleteFromDevice')),
              onTap: () => Navigator.pop(ctx, RoomMenuAction.deleteFromDevice),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case RoomMenuAction.members:
        _showMembers();
      case RoomMenuAction.rename:
        _renameRoom();
      case RoomMenuAction.logo:
        _pickLogo();
      case RoomMenuAction.deletedMode:
        _pickDeletedMode();
      case RoomMenuAction.deleteRoom:
        _confirmDelete();
      case RoomMenuAction.roomInfo:
        _showRoomInfo();
      case RoomMenuAction.requestHistory:
        if (!_room.requestHistory()) _snack(S.t('historyUnavailable'));
      case RoomMenuAction.clearHistory:
        _confirmClearHistory();
      case RoomMenuAction.deleteFromDevice:
        _confirmDeleteLocal();
      default:
        break;
    }
  }

  /// Owner only: choose the room logo. The host checks the owner token.
  Future<void> _pickLogo() async {
    if (!_room.canManage) return;
    final palette = AppScope.read(context).palette;
    final picked = await pickRoomIcon(context, current: _room.roomIcon, palette: palette);
    if (!mounted || picked == null || picked == _room.roomIcon) return;
    if (!_room.setRoomIcon(picked)) _snack(S.t('notConnected'));
  }

  void _showRoomInfo() {
    final p = AppScope.read(context).palette;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.t('menuRoomInfo')),
        content: ListenableBuilder(
          listenable: _room,
          builder: (_, child) => roomInfoBody(room: _room, palette: p, keyText: _keyText()),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.t('close')))],
      ),
    );
  }

  void _showMembers() {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => ListenableBuilder(
        listenable: _room,
        builder: (innerCtx, _) {
          final p = AppScope.read(context).palette;
          final list = _room.members.values.toList();
          return AlertDialog(
            title: Text(S.t('membersTitle')),
            content: SizedBox(
              width: 360,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final m in list)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        m.isOwner ? Icons.workspace_premium_outlined : Icons.person_outline,
                        color: m.isOwner ? p.accent : p.textMuted,
                      ),
                      title: Text(m.name.isEmpty ? '…' : m.name),
                      subtitle: Text(
                        [
                          m.isOwner ? S.t('ownerBadge') : S.t('memberOnline'),
                          if (m.userCode != null) m.userCode!,
                        ].join(' · '),
                        style: TextStyle(color: m.isOwner ? p.accent : p.textMuted, fontSize: 12),
                      ),
                      trailing: _room.canManage && !m.isOwner && m.clientId != _room.selfId
                          ? IconButton(
                              tooltip: S.t('kickMember'),
                              icon: const Icon(Icons.person_remove_outlined),
                              onPressed: () => _confirmKick(innerCtx, m),
                            )
                          : null,
                    ),
                ],
              ),
            ),
            actions: [
              if (_room.canManage)
                TextButton(
                  onPressed: () {
                    Navigator.pop(innerCtx);
                    _renameRoom();
                  },
                  child: Text(S.t('renameRoom')),
                ),
              if (_room.canManage)
                TextButton(
                  onPressed: () {
                    Navigator.pop(innerCtx);
                    _confirmDelete();
                  },
                  child: Text(S.t('deleteRoom')),
                ),
              TextButton(onPressed: () => Navigator.pop(innerCtx), child: Text(S.t('close'))),
            ],
          );
        },
      ),
    );
  }

  static String _deletedModeLabel(String mode) =>
      mode == 'hide' ? S.t('deletedRemove') : S.t('deletedPlaceholder');

  /// Owner only: how deleted messages look for everyone in this room.
  Future<void> _pickDeletedMode() async {
    final current = _room.deletedMessageMode;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(S.t('deletedModeTitle')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(S.t('deletedModeHint')),
          ),
          for (final mode in const ['placeholder', 'hide'])
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(mode),
              child: Row(
                children: [
                  Icon(
                    mode == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_deletedModeLabel(mode))),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || picked == current) return;
    if (!_room.setDeletedMessageMode(picked)) _snack(S.t('notConnected'));
  }

  Future<void> _renameRoom() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NamePromptDialog(
        title: S.t('renameRoom'),
        initial: _room.name.isEmpty ? widget.roomName : _room.name,
        label: S.t('newRoomName'),
      ),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    if (!_room.renameRoom(trimmed)) _snack(S.t('notConnected'));
  }

  Future<void> _confirmKick(BuildContext ctx, RoomMember member) async {
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        content: Text(S.t('kickConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(S.t('kickMember'))),
        ],
      ),
    );
    if (ok == true && !_room.kickMember(member.clientId)) _snack(S.t('notConnected'));
  }

  Future<void> _confirmDelete() async {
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
    if (ok != true || !mounted) return;
    if (!_room.deleteRoom()) {
      _snack(S.t('notConnected'));
      return;
    }
    _pop();
  }

  /// When the message field gets focus the keyboard opens and shrinks the list.
  /// Keep the newest message in view once the keyboard has finished animating.
  void _onInputFocus() {
    if (!_inputFocus.hasFocus) return;
    Future.delayed(const Duration(milliseconds: 350), () {
      if (mounted && _inputFocus.hasFocus) _scrollToEnd();
    });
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

  Future<void> _pickFile() async {
    if (_busy || !_room.canSend) return;
    final result = await FilePicker.platform.pickFiles(withData: true, type: FileType.any);
    if (result == null || result.files.isEmpty || !mounted) return;
    final picked = result.files.single;
    // Check the size before reading the file into memory.
    if (picked.size > kMaxFileBytes) {
      _snack(S.t('fileTooLarge'));
      return;
    }
    final Uint8List? bytes = picked.bytes;
    if (bytes == null) {
      _snack(S.t('fileReadFailed'));
      return;
    }
    if (bytes.length > kMaxFileBytes) {
      _snack(S.t('fileTooLarge'));
      return;
    }
    // Warn before sending: show the name and size, optional caption, and confirm.
    final captionController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(S.t('confirmSendFileTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.t('confirmSendFileBody', {
              'name': _safeName(picked.name),
              'size': formatFileSize(bytes.length),
            })),
            const SizedBox(height: 12),
            TextField(
              controller: captionController,
              maxLength: kMaxCaptionChars,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(labelText: S.t('captionHint')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(S.t('confirmSend'))),
        ],
      ),
    );
    final caption = captionController.text;
    captionController.dispose();
    if (ok != true || !mounted) return;
    final reply = _replyTo;
    setState(() {
      _busy = true;
      _replyTo = null;
    });
    final error = await _room.sendFile(
      _safeName(picked.name),
      bytes,
      mimeForName(picked.name),
      replyTo: reply,
      caption: caption,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) _snack(error);
    _scrollToEnd();
  }

  static String _safeName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final short = String.fromCharCodes(cleaned.runes.take(120));
    return short.isEmpty ? 'file' : short;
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

  String _snippetOf(ChatItem item) {
    final file = item.file;
    final raw = file != null ? '📎 ${file.name}' : (item.text ?? '');
    return String.fromCharCodes(raw.runes.take(100));
  }

  void _startReply(ChatItem item) {
    final me = AppScope.read(context).ws.clientId;
    setState(() {
      _replyTo = ReplyRef(
        id: item.id,
        senderName: item.senderId == me ? S.t('you') : item.senderName,
        snippet: _snippetOf(item),
      );
    });
  }

  void _jumpTo(String id) {
    final target = _itemKeys[id]?.currentContext;
    if (target == null) {
      _snack(S.t('quotedMissing'));
      return;
    }
    Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 260), alignment: 0.5);
  }

  // ------------------------------------------------------------ menu

  /// Small popup next to the pointer (right-click on desktop, long-press on mobile).
  Future<void> _showMenu(ChatItem item, Offset position) async {
    final p = AppScope.read(context).palette;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    // Removed messages have nothing left to act on.
    if (item.state == ItemState.deleted) return;
    final file = item.file;
    final canCopy = item.text != null;
    final canPreview = file != null && (_isImage(file) || _isText(file));
    // Deletion rights follow the session id, exactly as the host checks them. A
    // user code is public (anyone can show it), so it never grants rights.
    final mine = item.senderId == _room.selfId;
    final canDeleteAll = mine || _room.canManage;

    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      color: p.card,
      elevation: p.dark ? 0 : 10,
      shadowColor: p.glow,
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 240),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.accent.withValues(alpha: p.dark ? 0.7 : 0.2)),
      ),
      items: [
        _menuItem('reply', Icons.reply, S.t('reply'), p),
        if (canCopy) _menuItem('copy', Icons.copy_rounded, S.t('copyText'), p),
        if (canPreview) _menuItem('preview', Icons.visibility_outlined, S.t('previewFile'), p),
        if (file != null) _menuItem('save', Icons.download_rounded, S.t('saveFile'), p),
        if (file != null) _menuItem('copyName', Icons.badge_outlined, S.t('copyFileName'), p),
        _menuItem('details', Icons.info_outline, S.t('details'), p),
        _menuItem('hide', Icons.visibility_off_outlined, S.t('hideHere'), p),
        _menuItem('deleteMe', Icons.delete_outline, S.t('deleteForMe'), p),
        if (canDeleteAll) _menuItem('deleteAll', Icons.delete_forever_outlined, S.t('deleteForEveryone'), p),
      ],
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case 'deleteMe':
        _room.deleteForMe(item);
      case 'deleteAll':
        await _confirmDeleteForEveryone(item);
      case 'reply':
        _startReply(item);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: item.text!));
        _snack(S.t('copied'));
      case 'preview':
        await _preview(file!);
      case 'save':
        await _saveFile(file!);
      case 'copyName':
        await Clipboard.setData(ClipboardData(text: file!.name));
        _snack(S.t('copied'));
      case 'details':
        _showDetails(item);
      case 'hide':
        setState(() => item.hiddenHere = true);
    }
  }

  Future<void> _confirmDeleteForEveryone(ChatItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(S.t('deleteForEveryoneConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.t('deleteForEveryone'))),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    if (!_room.deleteForEveryone(item)) _snack(S.t('notConnected'));
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label, Palette p) {
    return PopupMenuItem<String>(
      value: value,
      height: 42,
      child: Row(
        children: [
          Icon(icon, size: 18, color: p.accent),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: TextStyle(color: p.text, fontSize: 14))),
        ],
      ),
    );
  }

  void _showDetails(ChatItem item) {
    final p = AppScope.read(context).palette;
    final file = item.file;
    final t = item.localTime;
    final stamp = localDigits(
      '${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
    );
    final rows = <(String, String)>[
      (S.t('detailSender'), item.senderName.isEmpty ? S.t('you') : item.senderName),
      (S.t('detailTime'), stamp),
      if (file != null) (S.t('detailSize'), _formatSize(file.size)),
      if (file != null) (S.t('detailType'), file.mime),
      (S.t('detailEncryption'), S.t('encryptionValue')),
    ];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        title: Text(S.t('details')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '$label: ', style: TextStyle(color: p.textMuted)),
                  TextSpan(text: value, style: TextStyle(color: p.text)),
                ])),
              ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.t('close')))],
      ),
    );
  }

  // ------------------------------------------------------------ files

  static bool _isImage(FileRef f) => f.mime.startsWith('image/') || kImageExtensions.contains(f.extension);

  static bool _isText(FileRef f) => f.mime.startsWith('text/') || kTextExtensions.contains(f.extension);

  Future<void> _saveFile(FileRef file) async {
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('saveFile'),
        fileName: file.name,
        bytes: file.bytes,
      );
      if (path == null) return; // The user cancelled the dialog.
      if (_isDesktop) {
        // Windows, Linux and macOS: the picker only returns the chosen path. Write
        // the bytes here so the file is really there, then report success.
        await File(path).writeAsBytes(file.bytes, flush: true);
      }
      _snack(S.t('fileSaved'));
    } catch (_) {
      _snack(S.t('fileSaveFailed'));
    }
  }

  Future<void> _preview(FileRef file) async {
    if (_isImage(file)) {
      _openLightbox(file);
      return;
    }
    final p = AppScope.read(context).palette;
    final text = _isText(file) ? _decodeText(file.bytes) : null;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: p.card,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 520),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(file.name, style: TextStyle(color: p.accent, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Flexible(
                  child: text == null
                      ? Text(S.t('previewUnavailable'), style: TextStyle(color: p.textMuted))
                      : SingleChildScrollView(
                          child: SelectableText(text, style: TextStyle(color: p.text, fontSize: 13)),
                        ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.t('close'))),
                    FilledButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _saveFile(file);
                      },
                      child: Text(S.t('saveFile')),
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

  static String _decodeText(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    return text.length > _previewChars ? '${text.substring(0, _previewChars)}\n…' : text;
  }

  void _openLightbox(FileRef file) {
    final p = AppScope.read(context).palette;
    showDialog<void>(
      context: context,
      barrierColor: p.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 6,
              child: Center(child: Image.memory(file.bytes, fit: BoxFit.contain)),
            ),
            PositionedDirectional(
              top: 0,
              end: 0,
              child: IconButton(
                icon: Icon(Icons.close, color: p.onScrim),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openFileFromBubble(FileRef file) {
    if (_isImage(file)) {
      _openLightbox(file);
    } else {
      _preview(file);
    }
  }

  static String _formatSize(int bytes) => formatFileSize(bytes);

  // ------------------------------------------------------------ build helpers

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

  /// Date separators, plus the visible messages in order.
  List<Object> _rows() {
    final rows = <Object>[];
    String? lastDay;
    final removeDeleted = _room.deletedMessageMode == 'hide';
    for (final item in _room.messages) {
      if (item.hiddenHere) continue;
      if (removeDeleted && item.state == ItemState.deleted) continue;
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackPressed();
      },
      child: Scaffold(
      appBar: AppBar(
        flexibleSpace: GlassBar(palette: AppScope.of(context).palette),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: _showRoomSheet,
              borderRadius: BorderRadius.circular(8),
              child: Row(
              children: [
                Icon(roomIconFor(_room.roomIcon), size: 18, color: p.accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _room.name.isEmpty ? widget.roomName : _room.name,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_room.isOwner) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: S.t('ownerBadge'),
                    child: Icon(Icons.workspace_premium_outlined, size: 16, color: p.accent),
                  ),
                ],
              ],
              ),
            ),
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
                InkWell(
                  onTap: _showRoomSheet,
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.people_outline, size: 13, color: p.textMuted),
                      const SizedBox(width: 3),
                      Text(
                        S.t('members', {'n': localDigits('${_room.memberCount}')}),
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_room.keyState == KeyState.failed && _room.joined)
            TextButton(onPressed: _room.retryKeyExchange, child: Text(S.t('retry'))),
          PopupMenuButton<RoomMenuAction>(
            tooltip: S.t('menuMore'),
            icon: Icon(Icons.more_vert, color: p.text),
            onSelected: (action) {
              switch (action) {
                case RoomMenuAction.copyLink:
                  copyRoomLink(
                    context,
                    host: AppScope.read(context).host ?? '',
                    roomId: _room.roomId,
                    name: _room.name.isEmpty ? widget.roomName : _room.name,
                  );
                case RoomMenuAction.leave:
                  _onBackPressed();
                default:
                  break;
              }
            },
            itemBuilder: (_) => quickRoomMenuItems(p),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16, left: 8),
            child: Center(child: StatusDot(color: _keyColor(p))),
          ),
          WindowControls(palette: p),
        ],
      ),
      body: ChatBackground(
        id: app.chatBackground,
        palette: p,
        child: _room.joinState == JoinState.failed
            ? _JoinFailed(message: _room.joinError ?? S.t('joinFailed'), onRetry: _room.retryJoin, palette: p)
            : _room.joinState == JoinState.joining
                ? Center(child: Text(S.t('joiningRoom'), style: TextStyle(color: p.textMuted)))
                : rows.isEmpty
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
                          return KeyedSubtree(
                            key: key,
                            child: _Bubble(
                              item: item,
                              mine: item.senderId == me,
                              filesSaved: _room.saveFilesLocally(),
                              palette: p,
                              onMenu: (pos) => _showMenu(item, pos),
                              onQuoteTap: _jumpTo,
                              onOpenFile: _openFileFromBubble,
                              onRetryKey: () {
                                if (!_room.requestKeyAgain()) _snack(S.t('keyNoOneOnline'));
                              },
                              onCancelTransfer: () => _room.cancelFile(item),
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
      // The composer is the bottom bar: it must rise with the keyboard, not hide behind it.
      resizeToAvoidBottomInset: true,
      bottomNavigationBar: GlassFill(
        palette: p,
        color: p.surface,
        child: Material(
        color: Colors.transparent,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 8),
                        Text(S.t('sendingFile'), style: TextStyle(color: p.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                if (_replyTo != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.only(right: 4, top: 4, bottom: 4),
                    decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(10)),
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
                    IconButton(
                      tooltip: S.t('attachFile'),
                      onPressed: _room.canSend && !_busy ? _pickFile : null,
                      icon: const Icon(Icons.attach_file),
                    ),
                    Expanded(
                      child: Focus(
                        onKeyEvent: _onInputKey,
                        child: TextField(
                          controller: _input,
                          focusNode: _inputFocus,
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
                      onPressed: _room.canSend && !_busy ? _send : null,
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    ),
  );
  }
}

/// Shown when joining the room failed: the reason and a retry button.
enum _LeaveChoice { delete, keep }

/// Single-line text prompt that owns its controller (so it is not disposed during the close animation).
class _NamePromptDialog extends StatefulWidget {
  const _NamePromptDialog({required this.title, required this.initial, required this.label});

  final String title;
  final String initial;
  final String label;

  @override
  State<_NamePromptDialog> createState() => _NamePromptDialogState();
}

class _NamePromptDialogState extends State<_NamePromptDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        decoration: InputDecoration(labelText: widget.label),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(S.t('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: Text(S.t('save'))),
      ],
    );
  }
}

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

/// One message bubble (text or file) with a short entrance animation.
class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.item,
    required this.mine,
    required this.filesSaved,
    required this.palette,
    required this.onMenu,
    required this.onQuoteTap,
    required this.onOpenFile,
    required this.onRetryKey,
    required this.onCancelTransfer,
  });

  final ChatItem item;
  final bool mine;
  /// Whether this device keeps file data (the "save files locally" setting).
  final bool filesSaved;
  final Palette palette;
  final void Function(Offset globalPosition) onMenu;
  final void Function(String id) onQuoteTap;
  final void Function(FileRef file) onOpenFile;
  final void Function() onRetryKey;
  final void Function() onCancelTransfer;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final file = item.file;
    final progress = item.transferProgress;

    final Widget body = progress != null
        ? _TransferBody(
            name: item.fileName ?? '',
            progress: progress,
            palette: p,
            onCancel: mine ? onCancelTransfer : null,
          )
        : switch (item.state) {
      ItemState.pending => Text(
          S.t('waitingKey'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      ItemState.failed => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(S.t('needOldKey'), style: TextStyle(color: p.danger)),
            TextButton(onPressed: onRetryKey, child: Text(S.t('requestKeyAgain'))),
          ],
        ),
      ItemState.ready when file != null => _FileBody(
          file: file,
          palette: p,
          onOpen: () => onOpenFile(file),
        ),
      ItemState.deleted => Text(
          S.t('messageDeleted'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      ItemState.unavailable => Text(
          S.t('fileNotSaved'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      // A file record whose data is not here. With saving on, the data should be
      // here, so say it is missing; with saving off, it was never kept.
      ItemState.ready when item.transferId != null => Text(
          S.t(filesSaved ? 'fileMissingLocally' : 'fileNotSaved'),
          style: TextStyle(color: p.textMuted, fontStyle: FontStyle.italic),
        ),
      ItemState.ready => LinkedText(
          text: item.text ?? '',
          style: TextStyle(color: p.text),
          linkColor: p.accent,
        ),
    };

    final reply = item.replyTo;

    final bubble = Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (d) => onMenu(d.globalPosition),
        onSecondaryTapDown: (d) => onMenu(d.globalPosition),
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
              const SizedBox(height: 4),
              body,
              if (item.caption != null) ...[
                const SizedBox(height: 4),
                LinkedText(
                  text: item.caption!,
                  style: TextStyle(color: p.text),
                  linkColor: p.accent,
                ),
              ],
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

/// Body of a file message: a thumbnail for images, otherwise a file card.
class _FileBody extends StatelessWidget {
  const _FileBody({required this.file, required this.palette, required this.onOpen});

  final FileRef file;
  final Palette palette;
  final VoidCallback onOpen;

  static IconData iconFor(String ext, String mime) {
    if (mime.startsWith('image/') || kImageExtensions.contains(ext)) return Icons.image_outlined;
    if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    return switch (ext) {
      'pdf' => Icons.picture_as_pdf_outlined,
      'zip' || 'rar' || '7z' || 'tar' || 'gz' => Icons.folder_zip_outlined,
      'doc' || 'docx' || 'odt' || 'rtf' => Icons.description_outlined,
      'xls' || 'xlsx' || 'csv' || 'ods' => Icons.table_chart_outlined,
      'ppt' || 'pptx' => Icons.slideshow_outlined,
      _ => kTextExtensions.contains(ext) ? Icons.article_outlined : Icons.insert_drive_file_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final isImage = file.mime.startsWith('image/') || kImageExtensions.contains(file.extension);

    if (isImage) {
      return GestureDetector(
        onTap: onOpen,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240, maxHeight: 260),
            child: Image.memory(file.bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        ),
      );
    }

    final size = formatFileSize(file.size);
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.accent.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(iconFor(file.extension, file.mime), color: p.accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text)),
                  Text(
                    '${file.extension.isEmpty ? '—' : file.extension.toUpperCase()} · $size',
                    style: TextStyle(color: p.textMuted, fontSize: 11),
                  ),
                  Text(S.t('fileCardHint'), style: TextStyle(color: p.textMuted, fontSize: 10)),
                ],
              ),
            ),
          ],
        ),
      ),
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

/// Progress of a chunked file being sent or received, with cancel for the sender.
class _TransferBody extends StatelessWidget {
  const _TransferBody({required this.name, required this.progress, required this.palette, this.onCancel});

  final String name;
  final double progress;
  final Palette palette;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final value = progress.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name.isEmpty ? S.t('fileTransferring') : name,
          style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: 220,
          child: LinearProgressIndicator(
            value: value,
            color: p.accent,
            backgroundColor: p.accent.withValues(alpha: 0.15),
          ),
        ),
        Row(
          children: [
            Text(localDigits('${(value * 100).round()}%'), style: TextStyle(color: p.textMuted, fontSize: 12)),
            const Spacer(),
            if (onCancel != null) TextButton(onPressed: onCancel, child: Text(S.t('cancel'))),
          ],
        ),
      ],
    );
  }
}

