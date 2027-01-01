import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../services/local_host.dart';
import '../services/settings_store.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/chat_backgrounds.dart';
import '../widgets/local_address_card.dart';
import '../widgets/window_controls.dart';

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
        actions: [WindowControls(palette: p)],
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
                      _UserCodeSection(app: app),
                      const SizedBox(height: 20),
                      if (LocalHost.supported) ...[
                        const SizedBox(height: 20),
                        _HostSection(app: app),
                      ],
                      const SizedBox(height: 20),
                      Text(S.t('themeLabel'), style: TextStyle(color: p.textMuted)),
                      const SizedBox(height: 8),
                      _ThemePicker(app: app),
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

/// This device's permanent user code: it identifies your messages after a restart.
class _UserCodeSection extends StatelessWidget {
  const _UserCodeSection({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final p = app.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(S.t('yourUserCode'), style: TextStyle(color: p.textMuted)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                app.userCode.isEmpty ? '—' : app.userCode,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
              ),
            ),
            IconButton(
              tooltip: S.t('copy'),
              icon: const Icon(Icons.copy_rounded),
              onPressed: app.userCode.isEmpty
                  ? null
                  : () async {
                      await Clipboard.setData(ClipboardData(text: app.userCode));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text(S.t('userCodeCopied'))));
                    },
            ),
          ],
        ),
        Text(S.t('userCodeHint'), style: TextStyle(color: p.textMuted, fontSize: 12)),
      ],
    );
  }
}

/// The chat host on this device: status, start and stop, and the address
/// other devices use. Windows and Android share this section.
class _HostSection extends StatelessWidget {
  const _HostSection({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    // Rebuilds on every host change, so the status and buttons stay live.
    return ListenableBuilder(listenable: app, builder: (context, _) => _content(context));
  }

  Widget _content(BuildContext context) {
    final p = app.palette;
    final running = app.hostRunning;
    final String status;
    if (app.hostError != null) {
      status = app.hostError!;
    } else if (app.hostBusy) {
      status = S.t('hostWorking');
    } else if (running) {
      status = S.t('hostRunning', {'port': '${app.hostPort}'});
    } else {
      status = S.t('hostStopped');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(S.t('hostOnPhone'), style: TextStyle(color: p.textMuted)),
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: running ? p.accent : p.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                status,
                style: TextStyle(color: app.hostError != null ? p.danger : p.text),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(S.t('hostOnPhoneHint'), style: TextStyle(color: p.textMuted, fontSize: 12)),
        const SizedBox(height: 12),
        if (!running)
          FilledButton.icon(
            onPressed: app.hostBusy ? null : () => app.startHost(),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(S.t('hostStartBtn')),
          )
        else
          OutlinedButton.icon(
            onPressed: app.hostBusy ? null : () => app.stopHost(),
            icon: const Icon(Icons.stop_rounded),
            label: Text(S.t('hostStopBtn')),
          ),
        if (running && app.localAddress != null) ...[
          const SizedBox(height: 10),
          LocalAddressCard(address: app.localAddress!, webAddress: app.localWebAddress),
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

/// Theme choice as cards. Each card shows the theme's own colours and its full
/// name. Cards are at least ~150 px wide, so names wrap between words only and
/// never break inside a word, in narrow windows and on phones.
class _ThemePicker extends StatelessWidget {
  const _ThemePicker({required this.app});

  final AppController app;

  static const _themes = <(String, IconData, String)>[
    ('hacker', Icons.terminal, 'themeHacker'),
    ('clean', Icons.wb_sunny_outlined, 'themeClean'),
    ('bluepink', Icons.favorite_outline, 'themeBluePink'),
    ('mono', Icons.contrast, 'themeMono'),
    ('normaldark', Icons.dark_mode_outlined, 'themeNormalDark'),
    ('neonlight', Icons.light_mode_outlined, 'themeNeonLight'),
    ('glass', Icons.blur_on, 'themeGlass'),
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final columns = (constraints.maxWidth / 150).floor().clamp(2, 5);
        final cardWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (id, icon, labelKey) in _themes)
              SizedBox(
                width: cardWidth,
                child: _ThemeCard(
                  icon: icon,
                  label: S.t(labelKey),
                  preview: Palette.of(id),
                  current: app.palette,
                  selected: app.theme == id,
                  onTap: () => app.setTheme(id),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.icon,
    required this.label,
    required this.preview,
    required this.current,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Palette preview;
  final Palette current;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: preview.bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? current.accent : preview.border,
                width: selected ? 2 : 1,
              ),
              boxShadow: selected ? [BoxShadow(color: current.glow, blurRadius: 10)] : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: preview.card, shape: BoxShape.circle),
                  child: Icon(icon, size: 16, color: preview.accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    softWrap: true,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: preview.text,
                      fontSize: 13,
                      height: 1.25,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.check, size: 16, color: preview.accent),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

