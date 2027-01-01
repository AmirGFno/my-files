import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/strings.dart';
import '../models/room_icons.dart';
import '../services/room_controller.dart';
import '../theme/palette.dart';

/// Actions the chat screen handles when a menu item is chosen.
enum RoomMenuAction {
  leave,
  copyLink,
  members,
  kick,
  rename,
  logo,
  deletedMode,
  deleteRoom,
  roomInfo,
  clearHistory,
  requestHistory,
  deleteFromDevice,
}

/// The quick `⋮` menu in the chat header: only leave and copy link.
List<PopupMenuEntry<RoomMenuAction>> quickRoomMenuItems(Palette p) => [
      PopupMenuItem(
        value: RoomMenuAction.copyLink,
        child: Text(S.t('copyRoomLink')),
      ),
      PopupMenuItem(
        value: RoomMenuAction.leave,
        child: Text(S.t('leaveRoomMenu')),
      ),
    ];

/// Text shared by "copy link": the host address and the room id on that host.
/// There is no link scheme in the app, so this is what another device needs
/// to join the same room.
String roomLinkText({required String host, required String roomId, required String name}) =>
    '$host\n$roomId ($name)';

Future<void> copyRoomLink(BuildContext context, {required String host, required String roomId, required String name}) async {
  await Clipboard.setData(ClipboardData(text: roomLinkText(host: host, roomId: roomId, name: name)));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(S.t('roomLinkCopied'))));
}

/// Full room menu, opened by tapping the header. Items depend on the role:
/// every member sees members and info; only the owner sees the settings.
class RoomSheetItem {
  const RoomSheetItem(this.action, this.icon, this.label, {this.danger = false});

  final RoomMenuAction action;
  final IconData icon;
  final String label;
  final bool danger;
}

/// The items for the full room menu, by role. Pure so it can be tested.
List<RoomSheetItem> roomSheetItems({required bool canManage}) => [
      const RoomSheetItem(RoomMenuAction.members, Icons.people_outline, 'membersTitle'),
      if (canManage) ...[
        const RoomSheetItem(RoomMenuAction.rename, Icons.edit_outlined, 'renameRoom'),
        const RoomSheetItem(RoomMenuAction.logo, Icons.palette_outlined, 'roomLogo'),
        const RoomSheetItem(RoomMenuAction.deletedMode, Icons.auto_delete_outlined, 'deletedModeMenu'),
        const RoomSheetItem(RoomMenuAction.deleteRoom, Icons.delete_forever_outlined, 'deleteRoom', danger: true),
      ],
      const RoomSheetItem(RoomMenuAction.roomInfo, Icons.info_outline, 'menuRoomInfo'),
      const RoomSheetItem(RoomMenuAction.requestHistory, Icons.history, 'requestHistory'),
      const RoomSheetItem(RoomMenuAction.clearHistory, Icons.cleaning_services, 'clearLocalHistory'),
    ];

/// Logo picker: a grid of the preset icons, with the current one selected.
Future<String?> pickRoomIcon(BuildContext context, {required String current, required Palette palette}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(S.t('roomLogo')),
      content: SizedBox(
        width: 320,
        child: GridView.count(
          shrinkWrap: true,
          crossAxisCount: 4,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          children: [
            for (final id in kRoomIconIds)
              InkWell(
                onTap: () => Navigator.pop(ctx, id),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: id == current ? palette.accent : palette.border,
                      width: id == current ? 2 : 1,
                    ),
                    color: palette.accent.withValues(alpha: id == current ? 0.18 : 0.06),
                  ),
                  child: Icon(roomIconFor(id), color: palette.accent),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.t('cancel'))),
      ],
    ),
  );
}

/// Room info for everyone: id, member count, and the key status.
Widget roomInfoBody({
  required RoomController room,
  required Palette palette,
  required String keyText,
}) {
  TextStyle label() => TextStyle(color: palette.textMuted, fontSize: 12);
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(S.t('roomIdLabel'), style: label()),
      SelectableText(room.roomId, style: const TextStyle(fontFamily: 'monospace')),
      const SizedBox(height: 12),
      Text(S.t('membersCountLabel'), style: label()),
      Text('${room.memberCount}'),
      const SizedBox(height: 12),
      Text(S.t('securityLabel'), style: label()),
      Text(keyText),
    ],
  );
}
