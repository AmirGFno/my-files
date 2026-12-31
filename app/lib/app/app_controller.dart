import 'package:flutter/widgets.dart';

import 'dart:async';

import '../i18n/strings.dart';
import '../services/crypto_service.dart';
import '../services/local_host.dart';
import '../services/local_store.dart';
import '../services/settings_store.dart';
import '../services/ws_service.dart';
import '../theme/palette.dart';

/// Where the app is in its lifecycle.
enum Phase { loading, idle, connecting, connected, failed }

/// Exposes the [AppController] to the widget tree. Widgets that call
/// [AppScope.of] rebuild whenever the controller notifies.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required super.child})
      : super(notifier: controller);

  /// Reads the controller and subscribes to its changes.
  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this widget');
    return scope!.notifier!;
  }

  /// Reads the controller without subscribing. Use in initState only.
  static AppController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this widget');
    return scope!.notifier!;
  }
}

/// App-wide state: saved settings, the shared connection, theme and language.
class AppController extends ChangeNotifier {
  final WsService ws = WsService();
  final CryptoService crypto = CryptoService();
  /// Room keys and local history on this device.
  final LocalStore store = LocalStore();
  final LocalHost localHost = LocalHost();
  final SettingsStore _store = SettingsStore();

  Phase phase = Phase.loading;

  /// Message for the failed or disconnected state.
  String? error;

  /// Short progress text while connecting (e.g. starting the local server).
  String? progress;

  /// Saved server address. Null until the first successful connection.
  String? host;
  String? name;

  /// One of 'hacker', 'clean', 'bluepink', 'mono', 'normaldark'.
  String theme = 'clean';
  String language = 'fa';

  /// Font choice: 'auto' follows the theme and language.
  String font = 'auto';

  /// Chat background per theme (ids are listed in chat_backgrounds.dart).
  final Map<String, String> chatBackgrounds = {};

  /// Windows only: this machine's address for other devices, e.g. ws://192.168.1.50:8080.
  String? localAddress;

  /// Android only: this phone runs the chat host (settings switch).
  bool hostEnabled = false;

  /// Why the host could not start (shown in settings), or null.
  String? hostError;

  Palette get palette => Palette.of(theme);
  bool get isHacker => theme == 'hacker';

  /// Font family actually used by the app.
  String get resolvedFont {
    if (font != 'auto') return font;
    if (isHacker) return 'JetBrainsMono';
    return language == 'fa' ? 'Vazirmatn' : 'Inter';
  }

  /// Background id for the current theme.
  String get chatBackground => chatBackgrounds[theme] ?? defaultChatBackground(theme);

  static String defaultChatBackground(String theme) {
    switch (theme) {
      case 'hacker':
        return 'matrix';
      case 'bluepink':
        return 'gradient';
      case 'mono':
        return 'grid';
      case 'normaldark':
        return 'gradient';
      default:
        return 'dots';
    }
  }

  /// Keep file contents on this device (chat settings). Default: on.
  bool saveFilesLocally = true;

  /// 'placeholder' or 'remove' (chat settings). Default: placeholder.
  String deletedDisplay = 'placeholder';

  Future<void> init() async {
    final saved = await _store.load();
    theme = saved.theme;
    language = saved.language;
    S.setLanguage(language);
    font = await _store.loadFont();
    saveFilesLocally = await _store.loadSaveFilesLocally();
    deletedDisplay = await _store.loadDeletedDisplay();
    for (final t in const ['hacker', 'clean', 'bluepink', 'mono', 'normaldark']) {
      final bg = await _store.loadChatBackground(t);
      if (bg != null) chatBackgrounds[t] = bg;
    }
    host = saved.host;
    name = saved.name;
    ws.status.addListener(_onWsStatus);

    try {
      await crypto.init();
    } catch (_) {
      error = S.t('keyStoreFailed');
      phase = Phase.failed;
      notifyListeners();
      return;
    }

    hostEnabled = await _store.loadPhoneHost();
    if (hostEnabled && LocalHost.isAndroid) {
      await setPhoneHost(true);
    }
    await _refreshLocalAddress();

    if (host != null && name != null) {
      await connectWith(host!, name!);
    } else {
      phase = Phase.idle;
      notifyListeners();
    }
  }

  void _onWsStatus() {
    // The connection dropped after we were connected: show it and fall back.
    if (phase == Phase.connected && ws.status.value == ConnStatus.disconnected) {
      error = S.t('connectionLost');
      phase = Phase.failed;
      notifyListeners();
    }
  }

  /// Address other devices should use to reach this machine's server.
  Future<void> _refreshLocalAddress() async {
    if (!LocalHost.supported) return;
    // On Android the address exists only while this phone hosts the chat.
    if (LocalHost.isAndroid && !localHost.hostingHere) {
      localAddress = null;
      return;
    }
    final ip = await localHost.preferredLanIp();
    final port = localHost.activePort ?? LocalHost.defaultPort;
    localAddress = ip == null ? null : 'ws://$ip:$port';
  }

  /// Adds the ws:// scheme when the user typed only host:port.
  static String normalizeUrl(String raw) {
    final value = raw.trim();
    if (value.startsWith('ws://') || value.startsWith('wss://')) return value;
    return 'ws://$value';
  }

  /// Connects and joins. Saves the address and name only on success.
  /// Returns the error message, or null on success.
  Future<String?> connectWith(String rawHost, String userName) async {
    var url = normalizeUrl(rawHost);
    phase = Phase.connecting;
    error = null;
    progress = null;
    notifyListeners();
    try {
      // On Android a local address only starts the host when the switch is on.
      final startsHost = LocalHost.isAndroid ? hostEnabled : LocalHost.supported;
      if (startsHost && await localHost.isThisMachine(url)) {
        progress = S.t('startingLocalServer');
        notifyListeners();
        // The local server may run on another port (busy default port).
        final port = await localHost.ensureRunning();
        url = Uri.parse(url).replace(port: port).toString();
        await _refreshLocalAddress();
      }
      progress = null;
      await ws.connect(url, userName, crypto.publicKeyB64);
      _watchTombstones();
      host = url;
      name = userName;
      await _store.saveConnection(url, userName);
      phase = Phase.connected;
      error = null;
      notifyListeners();
      return null;
    } catch (e) {
      error = e is LocalHostException ? e.message : (ws.lastError ?? S.t('connectFailed'));
      progress = null;
      phase = Phase.failed;
      notifyListeners();
      return error;
    }
  }

  StreamSubscription<Map<String, dynamic>>? _tombSub;

  /// Rooms the host has deleted lose their local data on this device. Checked
  /// against the rooms this device knows, since the host's list can be long.
  void _watchTombstones() {
    _tombSub?.cancel();
    _tombSub = ws.messages.listen((msg) async {
      final ids = <String>{};
      if (msg['type'] == 'room_deleted' && msg['roomId'] is String) {
        ids.add(msg['roomId'] as String);
      }
      final list = msg['deletedRoomIds'];
      if (list is List) ids.addAll(list.whereType<String>());
      if (ids.isEmpty) return;
      final known = await store.knownRooms();
      for (final id in ids) {
        if (known.containsKey(id)) store.deleteRoom(id).catchError((_) {});
      }
    });
  }

  /// Applies the settings form. Returns an error message, or null on success.
  Future<String?> submitConfig({
    required String host,
    required String name,
    required String theme,
    required String language,
  }) async {
    await setTheme(theme);
    await setLanguage(language);

    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return S.t('nameRequired');
    if (host.trim().isEmpty) return S.t('hostRequired');

    final url = normalizeUrl(host);
    // Nothing changed on the connection: just keep the current session.
    if (phase == Phase.connected && url == this.host && trimmedName == this.name) {
      return null;
    }
    return connectWith(url, trimmedName);
  }

  void retry() {
    final h = host;
    final n = name;
    if (h != null && n != null) {
      connectWith(h, n);
    }
  }

  /// User pressed "disconnect". Keeps saved settings and shows the reconnect screen.
  Future<void> disconnectByUser() async {
    phase = Phase.failed;
    error = S.t('disconnectedByUser');
    notifyListeners();
    await ws.disconnect();
  }

  /// Android: turns this phone's chat host on or off. Returns the error, or null.
  Future<String?> setPhoneHost(bool on) async {
    hostError = null;
    if (on) {
      try {
        await localHost.ensureRunning();
        hostEnabled = true;
      } on LocalHostException catch (e) {
        hostEnabled = false;
        hostError = e.message;
      }
    } else {
      await localHost.stop();
      hostEnabled = false;
    }
    await _store.savePhoneHost(hostEnabled);
    await _refreshLocalAddress();
    if (hostEnabled && localAddress == null) {
      hostError = S.t('hostNoWifi');
    }
    notifyListeners();
    return hostError;
  }

  Future<void> setTheme(String value) async {
    theme = value;
    await _store.saveTheme(value);
    notifyListeners();
  }

  Future<void> setFont(String value) async {
    font = value;
    await _store.saveFont(value);
    notifyListeners();
  }

  Future<void> setSaveFilesLocally(bool value) async {
    saveFilesLocally = value;
    await _store.saveSaveFilesLocally(value);
    notifyListeners();
  }

  Future<void> setDeletedDisplay(String value) async {
    deletedDisplay = value == 'remove' ? 'remove' : 'placeholder';
    await _store.saveDeletedDisplay(deletedDisplay);
    notifyListeners();
  }

  Future<void> setChatBackground(String id) async {
    chatBackgrounds[theme] = id;
    await _store.saveChatBackground(theme, id);
    notifyListeners();
  }

  Future<void> setLanguage(String value) async {
    language = value;
    S.setLanguage(value);
    await _store.saveLanguage(value);
    notifyListeners();
  }

  @override
  void dispose() {
    ws.status.removeListener(_onWsStatus);
    ws.disconnect();
    super.dispose();
  }
}
