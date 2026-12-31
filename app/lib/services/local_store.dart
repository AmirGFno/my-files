import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Durable per-device storage for room keys and room history.
///
/// - Room keys live in secure storage: one JSON list of base64 keys per room.
///   They survive leaving the room and restarting the app.
/// - History is an append-only JSON-lines file per room. Each line is one
///   message record exactly as it arrived: ciphertext, iv, mac, sender and
///   time. Plain text never reaches the disk.
class LocalStore {
  LocalStore({FlutterSecureStorage? storage, Directory? directory})
      : _storage = storage ?? const FlutterSecureStorage(),
        _directory = directory;

  final FlutterSecureStorage _storage;
  Directory? _directory;
  Future<void> _queue = Future<void>.value();

  /// Room ids come from the host (UUIDs). Anything else never becomes a file name.
  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String _keysName(String roomId) => 'room_keys_$roomId';

  /// Runs file operations one after another, so lines never interleave.
  Future<T> _serial<T>(Future<T> Function() action) {
    final run = _queue.then((_) => action());
    _queue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<File?> _historyFile(String roomId) async {
    if (!_safeId.hasMatch(roomId)) return null;
    var dir = _directory;
    if (dir == null) {
      final base = await getApplicationSupportDirectory();
      dir = Directory(p.join(base.path, 'history'));
      _directory = dir;
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, '$roomId.jsonl'));
  }

  // ---------------------------------------------------------------- keys

  /// Saved room keys (base64), oldest first. Empty when none are saved.
  Future<List<String>> readRoomKeys(String roomId) async {
    final raw = await _storage.read(key: _keysName(roomId));
    if (raw == null) return <String>[];
    final list = jsonDecode(raw);
    return list is List ? list.whereType<String>().toList() : <String>[];
  }

  Future<void> writeRoomKeys(String roomId, List<String> keys) {
    return _storage.write(key: _keysName(roomId), value: jsonEncode(keys));
  }

  // ------------------------------------------------------------- history

  /// Adds records to the end of the room's history file.
  Future<void> appendRecords(String roomId, List<Map<String, dynamic>> records) {
    if (records.isEmpty) return Future<void>.value();
    return _serial(() async {
      final file = await _historyFile(roomId);
      if (file == null) return;
      final buffer = StringBuffer();
      for (final record in records) {
        buffer
          ..write(jsonEncode(record))
          ..write('\n');
      }
      await file.writeAsString(buffer.toString(), mode: FileMode.append, flush: true);
    });
  }

  /// All saved records of a room, oldest first. A damaged line is skipped.
  Future<List<Map<String, dynamic>>> readRecords(String roomId) {
    return _serial(() async {
      final file = await _historyFile(roomId);
      if (file == null || !await file.exists()) return <Map<String, dynamic>>[];
      final out = <Map<String, dynamic>>[];
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final obj = jsonDecode(line);
          if (obj is Map) out.add(obj.cast<String, dynamic>());
        } catch (_) {
          // A torn last line (app closed mid-write) is skipped.
        }
      }
      return out;
    });
  }

  /// Deletes this device's history for a room. Keys are kept.
  Future<void> clearHistory(String roomId) {
    return _serial(() async {
      final file = await _historyFile(roomId);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    });
  }

  /// Removes everything saved for a room: history and keys.
  Future<void> deleteRoom(String roomId) async {
    await clearHistory(roomId);
    await _storage.delete(key: _keysName(roomId));
  }
}
