import 'dart:io';

import 'package:path/path.dart' as p;

import '../i18n/strings.dart';

/// Error with a message that is already translated for the user.
class LocalHostException implements Exception {
  LocalHostException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs the chat server that ships with the Windows build.
///
/// The build copies `server/` (with `index.js` and `node_modules`) and a
/// portable `node.exe` next to the app executable. If the port is already
/// open, a server is running and nothing is started. Android never runs a host.
class LocalHost {
  static const port = 8080;

  Process? _process;

  static bool get supported => Platform.isWindows;

  /// True when [url] points to this machine (loopback or one of its own IPs).
  Future<bool> isThisMachine(String url) async {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') return true;
    return (await _localIPv4()).contains(host);
  }

  /// The LAN address other devices should use, preferring private ranges.
  Future<String?> preferredLanIp() async {
    final ips = await _localIPv4();
    for (final ip in ips) {
      if (_isPrivate(ip)) return ip;
    }
    return ips.isEmpty ? null : ips.first;
  }

  Future<List<String>> _localIPv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      return [for (final i in interfaces) for (final a in i.addresses) a.address];
    } catch (_) {
      return const [];
    }
  }

  static bool _isPrivate(String ip) {
    if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
    return RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
  }

  Future<bool> _portOpen() async {
    try {
      final socket = await Socket.connect('127.0.0.1', port, timeout: const Duration(milliseconds: 500));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Starts the bundled server if nothing listens on the port yet.
  /// Uses the bundled node.exe when present, otherwise `node` from PATH.
  Future<void> ensureRunning() async {
    if (!supported) return;
    if (await _portOpen()) return;

    final dir = Directory(p.join(p.dirname(Platform.resolvedExecutable), 'server'));
    if (!await File(p.join(dir.path, 'index.js')).exists()) {
      throw LocalHostException(S.t('localServerNotBundled'));
    }
    final bundledNode = File(p.join(dir.path, 'node.exe'));
    final executable = await bundledNode.exists() ? bundledNode.path : 'node';

    try {
      // No console window: the Dart runtime starts console children without
      // a window when the parent is a GUI process.
      _process = await Process.start(executable, ['index.js'], workingDirectory: dir.path);
    } on ProcessException catch (e) {
      throw LocalHostException(S.t('nodeMissing', {'error': e.message}));
    }

    // Drain output so the child never blocks on a full pipe.
    _process!.stdout.drain<void>();
    _process!.stderr.drain<void>();
    _process!.exitCode.then((_) => _process = null);

    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (await _portOpen()) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw LocalHostException(S.t('localServerTimeout'));
  }
}
