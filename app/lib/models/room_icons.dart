import 'package:flutter/material.dart';

/// Preset room logos. The ids are stored on the server as `roomIcon`; the
/// server accepts only these ids (see server/index.js ROOM_ICONS).
const List<String> kRoomIconIds = [
  'chat', 'star', 'bolt', 'heart', 'leaf', 'moon',
  'sun', 'rocket', 'shield', 'fire', 'music', 'book',
];

/// Used when a room has no logo yet (older servers or rooms).
const String kDefaultRoomIcon = 'chat';

const Map<String, IconData> _roomIconData = {
  'chat': Icons.forum_outlined,
  'star': Icons.star_outline_rounded,
  'bolt': Icons.bolt_rounded,
  'heart': Icons.favorite_border_rounded,
  'leaf': Icons.eco_outlined,
  'moon': Icons.nightlight_round,
  'sun': Icons.wb_sunny_outlined,
  'rocket': Icons.rocket_outlined,
  'shield': Icons.shield_outlined,
  'fire': Icons.local_fire_department_outlined,
  'music': Icons.music_note_outlined,
  'book': Icons.menu_book_outlined,
};

/// Icon for a room id. An unknown or missing id falls back to the default.
IconData roomIconFor(String? id) =>
    _roomIconData[id] ?? _roomIconData[kDefaultRoomIcon]!;

/// Room logo id from a server payload, with fallback to the default.
String roomIconIdOf(Map<String, dynamic> room) {
  final id = room['roomIcon'];
  return id is String && kRoomIconIds.contains(id) ? id : kDefaultRoomIcon;
}
