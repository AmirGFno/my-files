import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../i18n/strings.dart';
import '../server/chat_server.dart';
import 'ws_service.dart';

/// Error with a message that is already translated for the user.
class LocalHostException implements Exception {
  LocalHostException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What answers on a port.
enum _PortState {
  /// Nothing listens: a server can be started there.
  free,

  /// Our chat server with the current protocol: reuse it.
  ourServer,

  /// Something else (another program, or an older server build).
  foreign,
}

/// Runs the chat host on this machine.
///
/// Windows: the build copies `server/` (with `index.js` and `node_modules`) and a
/// portable `node.exe` next to the app executable, and starts it.
/// Android: the chat protocol runs in this app as a Dart server ([ChatServer]),
/// kept alive by a foreground service while the host is on.
///
/// The app never assumes that a busy port is ours: it asks the port for the
/// chat protocol. Our server is reused; any other program makes the app move to
/// the next free port.
class LocalHost {
  static const defaultPort = 8080;

  /// Ports tried in order: the default first, then a few fallbacks.
  static const candidatePorts = [8080, 8081, 8082, 8083, 8084];

  static const _channel = MethodChannel('local_chat/host');

  /// Port of the server this app uses (after [ensureRunning]).
  int? activePort;

  Process? _process;
  ChatServer? _androidServer;
  RandomAccessFile? _lock;

  static bool get supported => Platform.isWindows || Platform.isAndroid;

  static bool get isAndroid => Platform.isAndroid;

  /// True while this app itself serves the chat (Node process or Dart server).
  bool get hostingHere => _process != null || (_androidServer?.isRunning ?? false);

  /// True when [url] points to this machine (loopback or one of its own IPs).
  Future<bool> isThisMachine(String url) async {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') return true;
    return (await _localIPv4()).any((ip) => ip.address == host);
  }

  /// The LAN address other devices should use. The same rules run on Windows
  /// and Android: Wi-Fi first, then home/office ranges. VPN, tunnel, loopback,
  /// link-local and mobile-data addresses are skipped.
  Future<String?> preferredLanIp() async {
    final addresses = await _lanAddresses();
    return pickPreferredIp(addresses.map((e) => (name: e.name, ip: e.address.address)));
  }

  /// Picks the address to show from (adapter name, IPv4) pairs. Pure, so it
  /// can be tested without a network stack. Returns null for an empty list.
  static String? pickPreferredIp(Iterable<({String name, String ip})> candidates) {
    String? best;
    var bestScore = 1 << 30;
    for (final c in candidates) {
      final score = _scoreOf(c.name, c.ip);
      if (score < bestScore) {
        bestScore = score;
        best = c.ip;
      }
    }
    return best;
  }

  /// Wi-Fi addresses come first, so a phone on a Wi-Fi network keeps the same
  /// address as before. When only the hotspot is on, the hotspot address is
  /// the one other devices can reach, so it beats every other adapter. Within
  /// a group the home range (192.168/16) beats 10/8, then 172.16/12, then others.
  static int _scoreOf(String name, String ip) {
    final group = _isWifiName(name) ? 0 : (_isHotspotName(name) || isHotspotAddress(ip) ? 2 : 4);
    return group + _rank(ip);
  }

  /// Hotspot adapter names: Android ap0 / swlan0 / softap*, and Windows
  /// "Mobile Hotspot" / "Microsoft Wi-Fi Direct Virtual Adapter" style names.
  static bool _isHotspotName(String name) {
    final n = name.toLowerCase();
    return RegExp(r'^ap\d+$').hasMatch(n) ||
        n.startsWith('swlan') ||
        n.contains('softap') ||
        n.contains('hotspot') ||
        n.contains('wi-fi direct');
  }

  /// Gateway addresses of a hotspot: Android (192.168.43.1), Wi-Fi Direct
  /// (192.168.49.1), and any other x.1 in 192.168/16. A device's own address
  /// is never x.1 on a client network, because the router takes that address.
  static bool isHotspotAddress(String ip) =>
      ip == '192.168.43.1' || ip == '192.168.49.1' || RegExp(r'^192\.168\.\d{1,3}\.1$').hasMatch(ip);

  /// Wi-Fi adapter names: Android wlan0, Windows "Wi-Fi" or "Wireless LAN".
  static bool _isWifiName(String name) {
    final n = name.toLowerCase();
    return n.startsWith('wlan') || n.contains('wi-fi') || n.contains('wifi') || n.contains('wireless');
  }

  /// Lower is better. 192.168/16 first, then 10/8, then 172.16/12, then others.
  static int _rank(String ip) {
    if (ip.startsWith('192.168.')) return 0;
    if (ip.startsWith('10.')) return 1;
    if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) return 2;
    return 3;
  }

  /// Adapter names that usually belong to VPNs, tunnels, mobile data or
  /// virtual networks. Android: rmnet/ccmni are mobile data, v4-/clat/ip6tnl are
  /// tunnels to the carrier.
  static bool _isVirtualAdapter(String name) {
    final n = name.toLowerCase();
    const markers = [
      'tun', 'tap', 'vpn', 'wintun', 'singbox', 'sing-box', 'wireguard', 'tailscale',
      'zerotier', 'virtual', 'vethernet', 'hyper-v', 'wsl', 'docker', 'loopback', 'bluetooth',
    ];
    const prefixes = ['rmnet', 'ccmni', 'v4-', 'clat', 'dummy', 'ip6tnl', 'sit', 'pdp'];
    return markers.any((m) => n.contains(m)) || prefixes.any((m) => n.startsWith(m));
  }

  /// Carrier-grade NAT (100.64.0.0/10) is used by mobile networks and overlays.
  static bool _isCarrierNat(String ip) =>
      RegExp(r'^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.').hasMatch(ip);

  Future<List<({String name, InternetAddress address})>> _lanAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final out = <({String name, InternetAddress address})>[];
      for (final i in interfaces) {
        if (_isVirtualAdapter(i.name)) continue;
        for (final a in i.addresses) {
          // Loopback and link-local (169.254.x.x) are never useful to other devices.
          if (a.isLoopback || a.isLinkLocal) continue;
          if (_isCarrierNat(a.address)) continue;
          out.add((name: i.name, address: a));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Any LAN address of this device (used to check that a host still has one).
  Future<List<InternetAddress>> _localIPv4() async =>
      (await _lanAddresses()).map((e) => e.address).toList();

  /// Checks what answers on [port]. Our server answers `welcome` with the
  /// current protocol version to a join request.
  Future<_PortState> _probe(int port) async {
    try {
      final socket = await Socket.connect('127.0.0.1', port, timeout: const Duration(milliseconds: 400));
      socket.destroy();
    } catch (_) {
      return _PortState.free;
    }
    WebSocket? ws;
    try {
      ws = await WebSocket.connect('ws://127.0.0.1:$port').timeout(const Duration(seconds: 2));
      // 32 zero bytes, base64: a valid X25519 shape for the probe only.
      ws.add(jsonEncode({
        'type': 'join',
        'name': 'probe',
        'publicKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      }));
      final raw = await ws.first.timeout(const Duration(seconds: 2));
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      return msg['type'] == 'welcome' && msg['protocol'] == kProtocolVersion
          ? _PortState.ourServer
          : _PortState.foreign;
    } catch (_) {
      return _PortState.foreign;
    } finally {
      await ws?.close();
    }
  }

  /// Makes sure a chat server is reachable on this machine and returns its port.
  ///
  /// Order: reuse our server if one runs on a candidate port; otherwise start
  /// the bundled server on the first free candidate port.
  Future<int> ensureRunning() async {
    if (!supported) return defaultPort;

    final states = <int, _PortState>{};
    for (final port in candidatePorts) {
      final state = await _probe(port);
      states[port] = state;
      if (state == _PortState.ourServer) {
        activePort = port;
        return port;
      }
    }

    final free = candidatePorts.where((port) => states[port] == _PortState.free).toList();
    if (free.isEmpty) {
      throw LocalHostException(S.t('noFreePort', {'ports': candidatePorts.join(', ')}));
    }
    final port = free.first;

    if (isAndroid) return _startAndroidHost(port);

    final dir = Directory(p.join(p.dirname(Platform.resolvedExecutable), 'server'));
    if (!await File(p.join(dir.path, 'index.js')).exists()) {
      throw LocalHostException(S.t('localServerNotBundled'));
    }
    final bundledNode = File(p.join(dir.path, 'node.exe'));
    final executable = await bundledNode.exists() ? bundledNode.path : 'node';

    try {
      // No console window: the Dart runtime starts console children without
      // a window when the parent is a GUI process.
      _process = await Process.start(
        executable,
        ['index.js'],
        workingDirectory: dir.path,
        environment: {'PORT': '$port', 'HOST': '0.0.0.0'},
      );
    } on ProcessException catch (e) {
      throw LocalHostException(S.t('nodeMissing', {'error': e.message}));
    }

    // Record the PID and port, so a later run or "stop" can end this process.
    await _writeRecord(_process!.pid, port);

    // Drain output so the child never blocks on a full pipe.
    _process!.stdout.drain<void>();
    _process!.stderr.drain<void>();
    _process!.exitCode.then((_) => _process = null);

    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (await _probe(port) == _PortState.ourServer) {
        activePort = port;
        return port;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw LocalHostException(S.t('localServerTimeout'));
  }

  /// Starts the Dart chat server on Android and keeps it alive in the background.
  Future<int> _startAndroidHost(int port) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await _acquireLock(dir);

    final server = ChatServer(
      port: port,
      host: '0.0.0.0',
      tombstoneFile: p.join(dir.path, 'deleted-rooms.json'),
    );
    try {
      await server.start();
    } on SocketException {
      await _releaseLock();
      throw LocalHostException(S.t('noFreePort', {'ports': candidatePorts.join(', ')}));
    }
    _androidServer = server;
    activePort = port;
    await _setForeground(true);
    return port;
  }

  /// One host per app data folder: the lock file holds the PID and port of the
  /// running host. A lock held by a live process blocks a second host.
  Future<void> _acquireLock(Directory dir) async {
    if (_lock != null) return;
    final file = File(p.join(dir.path, 'host.lock'));
    // Append mode: opening must not wipe the PID of a host that is running.
    final raf = await file.open(mode: FileMode.append);
    try {
      await raf.lock(FileLock.exclusive);
    } on FileSystemException {
      await raf.close();
      throw LocalHostException(S.t('hostAlreadyRunning'));
    }
    _lock = raf;
    await raf.truncate(0);
    await raf.writeString('$pid');
  }

  Future<void> _releaseLock() async {
    final raf = _lock;
    _lock = null;
    if (raf == null) return;
    try {
      await raf.unlock();
    } catch (_) {
      // Closing the file drops the lock anyway.
    }
    await raf.close();
  }

  /// Keeps the Android process alive through the foreground service.
  /// Failures are ignored: the host still works while the app is open.
  Future<void> _setForeground(bool on) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>(on ? 'start' : 'stop');
    } on PlatformException {
      // The service could not start (e.g. background start not allowed).
    } on MissingPluginException {
      // Running without the native side (tests).
    }
  }

  /// First candidate port where our chat server answers, or null when none does.
  /// Used to show the status of a host, also one started by an earlier run.
  Future<int?> findRunningPort() async {
    for (final port in candidatePorts) {
      if (await _probe(port) == _PortState.ourServer) return port;
    }
    return null;
  }

  /// Stops the chat host on this device and waits until its port is free.
  ///
  /// Windows: ends the Node process this app started, or the one recorded in the
  /// PID file (only if it still answers as our server). Android: stops the Dart
  /// server and its foreground service. Throws [LocalHostException] when the
  /// server keeps answering, so the UI can say so.
  Future<void> stop() async {
    final port = activePort ?? await _recordedPort() ?? defaultPort;
    _process?.kill();
    _process = null;

    final server = _androidServer;
    _androidServer = null;
    if (server != null) {
      await server.stop();
      await _releaseLock();
      await _setForeground(false);
    }

    if (Platform.isWindows) await _endRecordedProcess(port);
    activePort = null;

    if (!await _waitUntilStopped(port)) {
      throw LocalHostException(S.t('hostStopFailed'));
    }
  }

  /// True once nothing of ours answers on [port] (checked for about 5 seconds).
  Future<bool> _waitUntilStopped(int port) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      if (await _probe(port) != _PortState.ourServer) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  Future<File> _recordFile() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return File(p.join(dir.path, 'node_host.json'));
  }

  Future<void> _writeRecord(int pid, int port) async {
    if (isAndroid) return;
    try {
      await (await _recordFile()).writeAsString(jsonEncode({'pid': pid, 'port': port}));
    } catch (_) {
      // Without the record a later stop still ends the process this run started.
    }
  }

  Future<Map<String, dynamic>?> _readRecord() async {
    try {
      final file = await _recordFile();
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<int?> _recordedPort() async => (await _readRecord())?['port'] as int?;

  /// Ends a Node host from the PID record, but only when its port still answers
  /// as our server (so a reused PID of another program is never touched).
  Future<void> _endRecordedProcess(int port) async {
    final record = await _readRecord();
    if (record == null) return;
    final pid = record['pid'] as int?;
    final recordedPort = record['port'] as int? ?? port;
    if (pid != null && await _probe(recordedPort) == _PortState.ourServer) {
      try {
        await Process.run('taskkill', ['/PID', '$pid', '/T', '/F']);
      } catch (_) {
        // Checked below: if the port still answers, the stop fails.
      }
    }
    try {
      final file = await _recordFile();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A stale record is harmless: it is checked before use.
    }
  }
}
