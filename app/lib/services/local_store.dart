import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Durable per-device storage for rooms: keys, history, and the room index.
///
/// - Room keys live in secure storage: one JSON list of base64 keys per room.
/// - History is an append-only JSON-lines file per room. Each line is one
///   record: the encrypted message as it arrived, or a stub that replaces it
///   (`deleted: true` after deletion, `fileStub: true` when files are not kept).
///   Plain text never reaches the disk. When a record id appears twice, the
///   later line wins.
/// - The room index (`known_rooms.json`) maps room id to name for every room
///   this device has joined. It is used to offer restoring rooms the server
///   no longer has.
class LocalStore {
  LocalStore({FlutterSecureStorage? storage, Directory? directory})
      : _storage = storage ?? const FlutterSecureStorage(),
        _baseOverride = directory;

  final FlutterSecureStorage _storage;
  final Directory? _baseOverride;
  Directory? _base;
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

  Future<Directory> _baseDir() async {
    var dir = _base;
    if (dir == null) {
      dir = _baseOverride ?? await getApplicationSupportDirectory();
      if (!await dir.exists()) await dir.create(recursive: true);
      _base = dir;
    }
    return dir;
  }

  Future<File?> _historyFile(String roomId) async {
    if (!_safeId.hasMatch(roomId)) return null;
    final historyDir = Directory(p.join((await _baseDir()).path, 'history'));
    if (!await historyDir.exists()) await historyDir.create(recursive: true);
    return File(p.join(historyDir.path, '$roomId.jsonl'));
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

  // ---------------------------------------------------------------- index

  /// Rooms this device has joined: id -> name.
  Future<Map<String, String>> knownRooms() {
    return _serial(() async {
      final file = File(p.join((await _baseDir()).path, 'known_rooms.json'));
      if (!await file.exists()) return <String, String>{};
      try {
        final obj = jsonDecode(await file.readAsString());
        if (obj is! Map) return <String, String>{};
        return {
          for (final entry in obj.entries)
            if (entry.key is String && entry.value is String) entry.key as String: entry.value as String,
        };
      } catch (_) {
        return <String, String>{};
      }
    });
  }

  Future<void> rememberRoom(String roomId, String name) {
    if (!_safeId.hasMatch(roomId) || name.trim().isEmpty) return Future<void>.value();
    return _editIndex((index) => index[roomId] = name.trim());
  }

  Future<void> _forgetInIndex(String roomId) {
    return _editIndex((index) => index.remove(roomId));
  }

  Future<void> _editIndex(void Function(Map<String, String> index) change) {
    return _serial(() async {
      final file = File(p.join((await _baseDir()).path, 'known_rooms.json'));
      final index = <String, String>{};
      if (await file.exists()) {
        try {
          final obj = jsonDecode(await file.readAsString());
          if (obj is Map) {
            obj.forEach((k, v) {
              if (k is String && v is String) index[k] = v;
            });
          }
        } catch (_) {
          // A damaged index is rebuilt from the next join.
        }
      }
      change(index);
      // Write to a temp file, then rename, so a crash never leaves half an index.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(index), flush: true);
      await tmp.rename(file.path);
    });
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

  /// All saved records of a room, oldest first, one per id (the latest wins).
  /// A damaged line is skipped.
  Future<List<Map<String, dynamic>>> readRecords(String roomId) {
    return _serial(() async {
      final file = await _historyFile(roomId);
      if (file == null || !await file.exists()) return <Map<String, dynamic>>[];
      final byId = <String, Map<String, dynamic>>{};
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final obj = jsonDecode(line);
          if (obj is Map) {
            final record = obj.cast<String, dynamic>();
            final id = record['id'];
            if (id is String) byId[id] = record;
          }
        } catch (_) {
          // A torn last line (app closed mid-write) is skipped.
        }
      }
      return byId.values.toList();
    });
  }

  /// Deletes this device's history for a room. Keys and the index entry stay.
  Future<void> clearHistory(String roomId) {
    return _serial(() async {
      final file = await _historyFile(roomId);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    });
  }

  /// Removes everything saved for a room: history, keys and the index entry.
  Future<void> deleteRoom(String roomId) async {
    await clearHistory(roomId);
    await _storage.delete(key: _keysName(roomId));
    if (_safeId.hasMatch(roomId)) {
      final dir = Directory(p.join((await _baseDir()).path, 'files', roomId));
      if (await dir.exists()) await dir.delete(recursive: true);
      await _forgetInIndex(roomId);
    }
  }

  static final RegExp _safeTransfer = RegExp(r'^[0-9a-f]{32}$');

  Future<File?> _blobFile(String roomId, String transferId) async {
    if (!_safeId.hasMatch(roomId) || !_safeTransfer.hasMatch(transferId)) return null;
    return File(p.join((await _baseDir()).path, 'files', roomId, '$transferId.bin'));
  }

  /// Saves the sealed chunks of one file, exactly as they travelled. Never plain bytes.
  Future<void> writeFileBlob(String roomId, String transferId, Uint8List data) {
    return _serial(() async {
      final file = await _blobFile(roomId, transferId);
      if (file == null) return;
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(data, flush: true);
      await tmp.rename(file.path);
    });
  }

  Future<Uint8List?> readFileBlob(String roomId, String transferId) {
    return _serial(() async {
      final file = await _blobFile(roomId, transferId);
      if (file == null || !await file.exists()) return null;
      return file.readAsBytes();
    });
  }

  Future<void> deleteFileBlob(String roomId, String transferId) {
    return _serial(() async {
      final file = await _blobFile(roomId, transferId);
      if (file != null && await file.exists()) await file.delete();
    });
  }
}
