import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Values saved on this device. Messages and rooms are never saved.
class SavedPrefs {
  const SavedPrefs({
    required this.host,
    required this.name,
    required this.theme,
    required this.language,
  });

  /// Null until the first successful connection (first run).
  final String? host;
  final String? name;

  /// 'hacker', 'clean', 'bluepink', 'mono' or 'normaldark'.
  final String theme;

  /// 'fa' or 'en'.
  final String language;
}

/// Reads and writes non-secret preferences (shared_preferences).
/// The E2EE private key lives in secure storage instead; see CryptoService.
class SettingsStore {
  static const _hostKey = 'serverAddress';
  static const _nameKey = 'displayName';
  static const _themeKey = 'theme';

  /// Older builds saved the purple theme as 'purple'; it is now 'bluepink'.
  static String _migrateTheme(String? saved) {
    const known = {'hacker', 'clean', 'bluepink', 'mono', 'normaldark'};
    if (saved == 'purple') return 'bluepink';
    return saved != null && known.contains(saved) ? saved : 'clean';
  }
  static const _langKey = 'language';
  static const _saveFilesKey = 'saveFilesLocally';
  static const _deletedDisplayKey = 'deletedDisplay';
  static const _fontKey = 'fontChoice';
  static const _phoneHostKey = 'phoneHostEnabled';
  static String _bgKey(String theme) => 'chatBackground.$theme';

  // Keys used by the first version of the app, read as a fallback.
  static const _legacyHostKey = 'host';
  static const _legacyNameKey = 'display_name';

  /// Default host shown on first run: loopback on Windows, a sample LAN address elsewhere.
  static String defaultHost() => Platform.isWindows ? 'ws://127.0.0.1:8080' : 'ws://192.168.1.104:8080';

  Future<SavedPrefs> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SavedPrefs(
      host: prefs.getString(_hostKey) ?? prefs.getString(_legacyHostKey),
      name: prefs.getString(_nameKey) ?? prefs.getString(_legacyNameKey),
      theme: _migrateTheme(prefs.getString(_themeKey)),
      language: prefs.getString(_langKey) ?? 'fa',
    );
  }

  Future<void> saveConnection(String host, String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hostKey, host);
    await prefs.setString(_nameKey, name);
  }

  Future<void> saveTheme(String theme) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, theme);
  }

  /// Android only: whether this phone runs the chat host. Default: off.
  Future<bool> loadPhoneHost() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_phoneHostKey) ?? false;
  }

  Future<void> savePhoneHost(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_phoneHostKey, value);
  }

  /// Whether files and photos are kept on this device. Default: on.
  Future<bool> loadSaveFilesLocally() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_saveFilesKey) ?? true;
  }

  Future<void> saveSaveFilesLocally(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_saveFilesKey, value);
  }

  /// How deleted messages look: 'placeholder' (text) or 'remove' (gone). Default: placeholder.
  Future<String> loadDeletedDisplay() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_deletedDisplayKey);
    return value == 'remove' ? 'remove' : 'placeholder';
  }

  Future<void> saveDeletedDisplay(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deletedDisplayKey, value);
  }

  Future<void> saveLanguage(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, language);
  }

  /// Font choice: 'auto', 'Vazirmatn', 'Inter' or 'JetBrainsMono'.
  Future<String> loadFont() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_fontKey) ?? 'auto';
  }

  Future<void> saveFont(String font) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_fontKey, font);
  }

  /// Chat background id for [theme]; null when the user never chose one.
  Future<String?> loadChatBackground(String theme) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_bgKey(theme));
  }

  Future<void> saveChatBackground(String theme, String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bgKey(theme), id);
  }
}
