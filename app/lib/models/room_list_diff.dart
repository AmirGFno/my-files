/// Decides whether a fresh `rooms` list differs from the one on screen.
///
/// The list screen refreshes every few seconds. Only a real change (a room
/// added or removed, a rename, a new member count, a new logo) may rebuild it.
/// Same content means no rebuild, so the screen does not flicker and the
/// scroll position stays put.
bool roomListChanged(
  List<Map<String, dynamic>> current,
  List<Map<String, dynamic>> next,
) {
  if (current.length != next.length) return true;
  for (var i = 0; i < current.length; i++) {
    final a = current[i];
    final b = next[i];
    if (a['id'] != b['id'] ||
        a['name'] != b['name'] ||
        a['memberCount'] != b['memberCount'] ||
        a['roomIcon'] != b['roomIcon'] ||
        a['local'] != b['local']) {
      return true;
    }
  }
  return false;
}
