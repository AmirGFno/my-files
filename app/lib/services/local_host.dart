import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../i18n/strings.dart';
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

/// Runs the chat server that ships with the Windows build.
///
/// The build copies `server/` (with `index.js` and `node_modules`) and a
/// portable `node.exe` next to the app executable. The app never assumes that
/// a busy port is ours: it asks the port for the chat protocol. Our server is
/// reused; any other program makes the app move to the next free port.
/// Android never runs a host.
class LocalHost {
  static const defaultPort = 8080;

  /// Ports tried in order: the default first, then a few fallbacks.
  static const candidatePorts = [8080, 8081, 8082, 8083, 8084];

  /// Port of the server this app uses (after [ensureRunning]).
  int? activePort;

  Process? _process;

  static bool get supported => Platform.isWindows;

  /// True when [url] points to this machine (loopback or one of its own IPs).
  Future<bool> isThisMachine(String url) async {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') return true;
    return (await _localIPv4()).any((ip) => ip.address == host);
  }

  /// The LAN address other devices should use. Virtual adapters (VPN, TUN,
  /// Hyper-V, WSL, Docker) are skipped, and home/office ranges win.
  Future<String?> preferredLanIp() async {
    final ips = await _localIPv4();
    if (ips.isEmpty) return null;
    ips.sort((a, b) => _rank(a.address).compareTo(_rank(b.address)));
    return ips.first.address;
  }

  /// Lower is better. 192.168/16 first, then 10/8, then 172.16/12, then others.
  static int _rank(String ip) {
    if (ip.startsWith('192.168.')) return 0;
    if (ip.startsWith('10.')) return 1;
    if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) return 2;
    return 3;
  }

  /// Adapter names that usually belong to VPNs, tunnels or virtual networks.
  static bool _isVirtualAdapter(String name) {
    final n = name.toLowerCase();
    const markers = [
      'tun', 'tap', 'vpn', 'wintun', 'singbox', 'sing-box', 'wireguard', 'tailscale',
      'zerotier', 'virtual', 'vethernet', 'hyper-v', 'wsl', 'docker', 'loopback', 'bluetooth',
    ];
    return markers.any((m) => n.contains(m));
  }

  Future<List<InternetAddress>> _localIPv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final out = <InternetAddress>[];
      for (final i in interfaces) {
        if (_isVirtualAdapter(i.name)) continue;
        for (final a in i.addresses) {
          // Loopback and link-local (169.254.x.x) are never useful to other devices.
          if (a.isLoopback || a.isLinkLocal) continue;
          out.add(a);
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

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

  /// Stops the server this app started. A server started by an earlier run is
  /// left alone; the next run reuses it.
  void stop() {
    _process?.kill();
    _process = null;
  }
}
