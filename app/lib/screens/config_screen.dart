import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../services/local_host.dart';
import '../services/settings_store.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/chat_backgrounds.dart';
import '../widgets/local_address_card.dart';

/// Server address, name, theme and language.
///
/// [isSetup] is true on first run (shown by the root gate). Saving connects
/// and stores the values on success. Otherwise it is pushed from the rooms or
/// connecting screen.
class ConfigScreen extends StatefulWidget {
  const ConfigScreen({super.key, required this.isSetup});

  final bool isSetup;

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  final TextEditingController _host = TextEditingController();
  final TextEditingController _name = TextEditingController();
  bool _initialised = false;
  String? _message;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    final app = AppScope.of(context);
    _host.text = app.host ?? SettingsStore.defaultHost();
    _name.text = app.name ?? '';
  }

  @override
  void dispose() {
    _host.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final app = AppScope.of(context);
    final error = await app.submitConfig(
      host: _host.text,
      name: _name.text,
      theme: app.theme,
      language: app.language,
    );
    if (!mounted) return;
    if (error == null && !widget.isSetup) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _message = error);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final busy = app.phase == Phase.connecting;
    final shownError = _message ?? (app.phase == Phase.failed ? app.error : null);

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: GlassBar(palette: AppScope.of(context).palette),
        title: Text(S.t(widget.isSetup ? 'setupTitle' : 'settingsTitle')),
      ),
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.isSetup) ...[
                        Text(S.t('setupIntro'), style: TextStyle(color: p.textMuted)),
                        const SizedBox(height: 20),
                      ],
                      TextField(
                        controller: _host,
                        enabled: !busy,
                        keyboardType: TextInputType.url,
                        textDirection: TextDirection.ltr,
                        decoration: InputDecoration(
                          labelText: S.t('hostLabel'),
                          hintText: 'ws://192.168.1.50:8080',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _name,
                        enabled: !busy,
                        decoration: InputDecoration(labelText: S.t('nameLabel')),
                      ),
                      if (LocalHost.isAndroid) ...[
                        const SizedBox(height: 20),
                        _PhoneHostSection(app: app),
                      ],
                      const SizedBox(height: 20),
                      Text(S.t('themeLabel'), style: TextStyle(color: p.textMuted)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: [
                          ButtonSegment(value: 'hacker', label: Text(S.t('themeHacker')), icon: const Icon(Icons.terminal)),
                          ButtonSegment(value: 'clean', label: Text(S.t('themeClean')), icon: const Icon(Icons.wb_sunny_outlined)),
                          ButtonSegment(value: 'bluepink', label: Text(S.t('themeBluePink')), icon: const Icon(Icons.favorite_outline)),
                          ButtonSegment(value: 'mono', label: Text(S.t('themeMono')), icon: const Icon(Icons.contrast)),
                          ButtonSegment(value: 'normaldark', label: Text(S.t('themeNormalDark')), icon: const Icon(Icons.dark_mode_outlined)),
                        ],
                        selected: {app.theme},
                        onSelectionChanged: (selection) {
                          app.setTheme(selection.first);
                        },
                      ),
                      const SizedBox(height: 16),
                      Text(S.t('languageLabel'), style: TextStyle(color: p.textMuted)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: [
                          ButtonSegment(value: 'fa', label: Text(S.t('langFa'))),
                          ButtonSegment(value: 'en', label: Text(S.t('langEn'))),
                        ],
                        selected: {app.language},
                        onSelectionChanged: (selection) {
                          app.setLanguage(selection.first);
                        },
                      ),
                      const SizedBox(height: 20),
                      Text(S.t('appearance'), style: TextStyle(color: p.textMuted)),
                      const SizedBox(height: 6),
                      _PickerRow(
                        label: S.t('chatBackgroundLabel'),
                        value: app.chatBackground,
                        options: {
                          for (final id in backgroundsFor(app.theme))
                            id: S.t('bg_$id'),
                        },
                        palette: p,
                        onChanged: app.setChatBackground,
                      ),
                      const SizedBox(height: 10),
                      _PickerRow(
                        label: S.t('fontLabel'),
                        value: app.font,
                        options: {
                          'auto': S.t('fontAuto'),
                          'Vazirmatn': S.t('fontVazirmatn'),
                          'Inter': S.t('fontInter'),
                          'JetBrainsMono': S.t('fontJetBrains'),
                        },
                        palette: p,
                        onChanged: app.setFont,
                      ),
                      const SizedBox(height: 20),
                      Text(S.t('chatSettings'), style: TextStyle(color: p.textMuted)),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: p.accent,
                        title: Text(S.t('saveFilesLocally'), style: TextStyle(color: p.text)),
                        value: app.saveFilesLocally,
                        onChanged: (v) => app.setSaveFilesLocally(v),
                      ),
                      const SizedBox(height: 6),
                      _PickerRow(
                        label: S.t('deletedDisplayLabel'),
                        value: app.deletedDisplay,
                        options: {
                          'placeholder': S.t('deletedPlaceholder'),
                          'remove': S.t('deletedRemove'),
                        },
                        palette: p,
                        onChanged: app.setDeletedDisplay,
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: busy ? null : _submit,
                        child: busy
                            ? Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                  const SizedBox(width: 10),
                                  Flexible(child: Text(app.progress ?? S.t('connecting'))),
                                ],
                              )
                            : Text(S.t(widget.isSetup ? 'connectAndSave' : 'saveAndReconnect')),
                      ),
                      if (shownError != null && !busy) ...[
                        const SizedBox(height: 14),
                        Text(shownError, textAlign: TextAlign.center, style: TextStyle(color: p.danger)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A labeled dropdown used for the background and font choices.
/// Android: switch that makes this phone the chat host, with its status and address.
class _PhoneHostSection extends StatelessWidget {
  const _PhoneHostSection({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final p = app.palette;
    final running = app.hostEnabled && app.localAddress != null;
    final port = app.localHost.activePort ?? LocalHost.defaultPort;
    final status = app.hostError ??
        (running ? S.t('hostRunning', {'port': '$port'}) : S.t('hostStopped'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: app.hostEnabled,
          title: Text(S.t('hostOnPhone')),
          subtitle: Text(S.t('hostOnPhoneHint'), style: TextStyle(color: p.textMuted, fontSize: 12)),
          onChanged: (on) => app.setPhoneHost(on),
        ),
        Text(status, style: TextStyle(color: app.hostError != null ? p.danger : p.textMuted)),
        if (running && app.localAddress != null) ...[
          const SizedBox(height: 10),
          LocalAddressCard(address: app.localAddress!),
        ],
      ],
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.label,
    required this.value,
    required this.options,
    required this.palette,
    required this.onChanged,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final Palette palette;
  final Future<void> Function(String value) onChanged;

  @override
  Widget build(BuildContext context) {
    // Keep the current value selectable even if it is not in the list.
    final current = options.containsKey(value) ? value : options.keys.first;
    return InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4)),
      child: DropdownButton<String>(
        value: current,
        isExpanded: true,
        underline: const SizedBox.shrink(),
        dropdownColor: palette.card,
        style: TextStyle(color: palette.text),
        items: [
          for (final entry in options.entries)
            DropdownMenuItem<String>(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: (next) {
          if (next != null) onChanged(next);
        },
      ),
    );
  }
}

