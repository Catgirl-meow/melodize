import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/companion_http.dart' show serverUrlError;
import '../../core/api/navidrome_native_client.dart';
import '../../core/api/subsonic_client.dart' show SubsonicConfig;
import '../../core/models/app_preferences.dart';
import '../../core/errors/app_errors.dart';
import '../../core/providers.dart';
import '../../shared/utils/song_actions.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/platform_dirs.dart';
import '../../core/utils/platform_info.dart';
import '../../shared/theme/app_theme.dart';
import '../../widgets/grouped_list_tile.dart';
import 'debug_screen.dart';
import 'recommendations_settings_screen.dart';
import 'downloaded_songs_screen.dart';

const _streamQualityOptions = [
  _ChoiceOption(
    value: 'lossless',
    title: 'Lossless (FLAC/ALAC)',
    subtitle: 'Best quality, larger files',
  ),
  _ChoiceOption(
    value: '320',
    title: '320 kbps',
    subtitle: 'High quality',
  ),
  _ChoiceOption(
    value: '192',
    title: '192 kbps',
    subtitle: 'Good quality',
  ),
  _ChoiceOption(
    value: '128',
    title: '128 kbps',
    subtitle: 'Smaller files',
  ),
];

const _autoDownloadOptions = [
  _ChoiceOption(
    value: 'never',
    title: 'Never',
    subtitle: 'Songs are not downloaded automatically',
  ),
  _ChoiceOption(
    value: 'on_play',
    title: 'When played',
    subtitle: 'Download each song after playback starts',
  ),
  _ChoiceOption(
    value: 'all',
    title: 'All songs',
    subtitle: 'Download the entire library in the background',
  ),
];

const _themeOptions = [
  _ChoiceOption(
    value: 'dark',
    title: 'Dark',
    subtitle: 'Always use dark theme',
  ),
  _ChoiceOption(
    value: 'light',
    title: 'Light',
    subtitle: 'Always use light theme',
  ),
  _ChoiceOption(
    value: 'system',
    title: 'System default',
    subtitle: 'Follow device theme',
  ),
];

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesNotifierProvider);
    final activeDownloadCount = ref.watch(
      downloadNotifierProvider.select(
        (m) => m.values
            .where((d) => d.status == 'downloading' || d.status == 'queued')
            .length,
      ),
    );
    final config = ref.watch(serverConfigProvider).valueOrNull;
    return _SettingsPageScaffold(
      title: 'Settings',
      automaticallyImplyLeading: false,
      children: [
        const _SectionHeader('Appearance'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.brightness_6_rounded),
              title: const Text('Theme'),
              subtitle: Text(_themeLabel(prefs.themeMode)),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ChoiceSettingScreen<String>(
                      title: 'Theme',
                      currentValue: prefs.themeMode,
                      options: _themeOptions,
                      onSelected: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(themeMode: value),
                            );
                      },
                    ),
                  ),
                );
              },
            ),
            SwitchListTile.adaptive(
              title: const Text('Floating navigation bar'),
              subtitle: const Text('Use the floating pill dock'),
              secondary: const Icon(Icons.dock_rounded),
              value: prefs.floatingNavBar,
              onChanged: (value) {
                Haptics.tick(ref);
                ref.read(preferencesNotifierProvider.notifier).update(
                      prefs.copyWith(floatingNavBar: value),
                    );
              },
            ),
            // Desktop has no vibration motor.
            if (isMobilePlatform)
              SwitchListTile.adaptive(
                title: const Text('Haptic feedback'),
                subtitle: const Text('Light taps on playback controls'),
                secondary: const Icon(Icons.vibration_rounded),
                value: prefs.hapticFeedback,
                onChanged: (value) {
                  ref.read(preferencesNotifierProvider.notifier).update(
                        prefs.copyWith(hapticFeedback: value),
                      );
                  // Confirms turning it on; turning it off stays silent.
                  if (value) HapticFeedback.selectionClick();
                },
              ),
          ],
        ),
        const _SectionHeader('Playback'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.high_quality_rounded),
              title: const Text('Streaming quality'),
              subtitle: Text(_qualityLabel(prefs.streamQuality)),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ChoiceSettingScreen<String>(
                      title: 'Streaming quality',
                      currentValue: prefs.streamQuality,
                      options: _streamQualityOptions,
                      onSelected: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(streamQuality: value),
                            );
                      },
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('Smart transitions'),
              subtitle: const Text('Auto crossfade per song pair'),
              trailing: const _TileTrailing(),
              onTap: () => _showSmartTransitionsSheet(context),
            ),
          ],
        ),
        const _SectionHeader('Downloads'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Download quality'),
              subtitle: Text(_qualityLabel(prefs.downloadQuality)),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ChoiceSettingScreen<String>(
                      title: 'Download quality',
                      currentValue: prefs.downloadQuality,
                      options: _streamQualityOptions,
                      onSelected: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(downloadQuality: value),
                            );
                      },
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.sync_rounded),
              title: const Text('Auto-download'),
              subtitle: Text(_autoDownloadLabel(prefs.autoDownload)),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ChoiceSettingScreen<String>(
                      title: 'Auto-download',
                      currentValue: prefs.autoDownload,
                      options: _autoDownloadOptions,
                      onSelected: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(autoDownload: value),
                            );
                      },
                    ),
                  ),
                );
              },
            ),
            SwitchListTile.adaptive(
              title: const Text('Download liked songs'),
              subtitle: const Text('Save every liked song on this device'),
              secondary: const Icon(Icons.favorite_rounded),
              value: prefs.downloadLikedOffline,
              onChanged: (value) async {
                Haptics.tick(ref);
                ref.read(preferencesNotifierProvider.notifier).update(
                      prefs.copyWith(downloadLikedOffline: value),
                    );
                if (!value) return;
                // Turning it on catches up on songs liked before.
                final liked =
                    ref.read(likedSongsProvider).valueOrNull ?? const [];
                await downloadSongs(context, ref, liked);
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: const Text('Downloaded songs'),
              subtitle: Text(
                activeDownloadCount > 0
                    ? '$activeDownloadCount downloading now'
                    : 'Browse songs saved on this device',
              ),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DownloadedSongsScreen(),
                  ),
                );
              },
            ),
          ],
        ),
        const _SectionHeader('Connections'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.dns_rounded),
              title: const Text('Library server'),
              subtitle: Text(
                config == null
                    ? 'Not connected'
                    : '${config.username} • ${_displayServerUrl(config.serverUrl)}',
              ),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const _ServerSettingsScreen(),
                  ),
                );
              },
            ),
            const _DeezerOverviewTile(),
            const _CompanionOverviewTile(),
          ],
        ),
        const _SectionHeader('Discovery'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('Recommendations'),
              subtitle: const Text('Discovery level, hidden songs and artists'),
              trailing: const _TileTrailing(),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const RecommendationsSettingsScreen()),
              ),
            ),
          ],
        ),
        const _SectionHeader('Advanced'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.bug_report_rounded),
              title: const Text('Debug'),
              subtitle: const Text('Export data for troubleshooting'),
              trailing: const _TileTrailing(),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DebugScreen()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ServerSettingsScreen extends ConsumerWidget {
  const _ServerSettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(serverConfigProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;

    return _SettingsPageScaffold(
      title: 'Library server',
      children: [
        if (config != null) ...[
          const _SectionHeader('Current connection'),
          GroupedSection(
            children: [
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Server URL'),
                subtitle: Text(config.serverUrl),
              ),
              ListTile(
                leading: const Icon(Icons.person_rounded),
                title: const Text('Username'),
                subtitle: Text(config.username),
              ),
            ],
          ),
        ],
        const _SectionHeader('Actions'),
        GroupedSection(
          children: [
            if (config != null)
              ListTile(
                leading: const Icon(Icons.cleaning_services_rounded),
                title: const Text('Remove missing files'),
                subtitle: const Text(
                    'Clears songs Navidrome lists as missing after they were deleted'),
                onTap: () => _removeMissingFiles(context, ref, config),
              ),
            ListTile(
              leading: Icon(Icons.swap_horiz_rounded, color: scheme.error),
              title: Text(
                'Connect a different server',
                style: TextStyle(color: scheme.error),
              ),
              subtitle: const Text('Clears cache and downloads on this device'),
              onTap: () => _changeServer(context, ref),
            ),
          ],
        ),
      ],
    );
  }
}

class _DeezerSettingsScreen extends ConsumerWidget {
  const _DeezerSettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesNotifierProvider);
    final statusAsync =
        prefs.hasDeezerArl ? ref.watch(deezerArlStatusProvider) : null;
    final accountAsync =
        prefs.hasDeezerArl ? ref.watch(deezerAccountStatusProvider) : null;
    final scheme = Theme.of(context).colorScheme;

    return _SettingsPageScaffold(
      title: 'Deezer',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Connect a Deezer session if you want the companion to fetch full FLAC releases. Without it, Melodize stays in preview-only mode.',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        // --- Subscription status banner ---
        if (prefs.hasDeezerArl && accountAsync != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: accountAsync.when(
              data: (account) {
                if (!account.arlValid) return const SizedBox.shrink();
                if (account.canDownload || !account.subscriptionStatusKnown) {
                  return _DeezerInfoCard(
                    icon: account.canDownload
                        ? Icons.verified_rounded
                        : Icons.info_outline_rounded,
                    iconColor: scheme.primary,
                    backgroundColor: scheme.primaryContainer,
                    textColor: scheme.onPrimaryContainer,
                    title: account.offerLabel,
                    subtitle: account.canDownload
                        ? 'Downloads are available'
                        : 'ARL verified — subscription details unavailable',
                  );
                }
                return _DeezerInfoCard(
                  icon: Icons.warning_amber_rounded,
                  iconColor: scheme.error,
                  backgroundColor: scheme.errorContainer,
                  textColor: scheme.onErrorContainer,
                  title: 'Subscription required',
                  subtitle: account.offerLabel == 'Free / No subscription'
                      ? 'Your Deezer account has no active subscription. Renew your Deezer plan to enable FLAC downloads.'
                      : '${account.offerLabel} — cannot download. Renew your Deezer plan to enable FLAC downloads.',
                );
              },
              loading: () => const SizedBox.shrink(),
              error: (e, _) => _DeezerInfoCard(
                icon: Icons.error_outline_rounded,
                iconColor: scheme.error,
                backgroundColor: scheme.errorContainer,
                textColor: scheme.onErrorContainer,
                title: "Couldn't check your Deezer subscription",
                subtitle: describeError(e),
              ),
            ),
          ),
        const _SectionHeader('Account'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.account_circle_rounded),
              title: const Text('ARL cookie'),
              subtitle: Text(
                _deezerSubtitle(
                  prefs.hasDeezerArl,
                  statusAsync?.valueOrNull,
                  statusAsync?.isLoading ?? false,
                  statusAsync?.hasError ?? false,
                ),
              ),
              trailing: _TileTrailing(
                status: _deezerStatusIcon(
                  context,
                  prefs.hasDeezerArl,
                  statusAsync?.valueOrNull,
                  statusAsync?.isLoading ?? false,
                  statusAsync?.hasError ?? false,
                ),
              ),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _TextSettingScreen(
                      title: 'ARL cookie',
                      initialValue: prefs.deezerArl,
                      hintText: 'Paste your Deezer ARL cookie',
                      helperText: 'Used only for companion downloads',
                      obscureText: true,
                      description:
                          'The ARL is a Deezer session cookie. Melodize stores it locally on this device and sends it only to your own companion server when starting a Deezer download.',
                      clearActionLabel:
                          prefs.hasDeezerArl ? 'Disconnect' : null,
                      onClear: prefs.hasDeezerArl
                          ? () {
                              ref
                                  .read(preferencesNotifierProvider.notifier)
                                  .update(prefs.copyWith(deezerArl: ''));
                            }
                          : null,
                      onSaved: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(deezerArl: value.trim()),
                            );
                      },
                      footer: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const _DeezerHelpScreen(),
                              ),
                            );
                          },
                          icon:
                              const Icon(Icons.help_outline_rounded, size: 18),
                          label: const Text('How to find the ARL'),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.help_outline_rounded),
              title: const Text('ARL help'),
              subtitle: const Text('Step-by-step browser instructions'),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const _DeezerHelpScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _CompanionSettingsScreen extends ConsumerWidget {
  const _CompanionSettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesNotifierProvider);
    final serverUrl =
        ref.watch(serverConfigProvider).valueOrNull?.serverUrl ?? '';
    final statusAsync =
        prefs.hasCompanion ? ref.watch(companionAvailableProvider) : null;

    return _SettingsPageScaffold(
      title: 'Melodize Companion',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'The companion unlocks server-side downloads and delete-from-server actions. Point it at the same host as Navidrome unless you run it elsewhere.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const _SectionHeader('Connection'),
        GroupedSection(
          children: [
            ListTile(
              leading: const Icon(Icons.hub_rounded),
              title: const Text('Companion URL'),
              subtitle: Text(
                prefs.companionUrl.isEmpty
                    ? 'Not configured'
                    : prefs.companionUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const _TileTrailing(),
              onTap: () {
                final initialValue = prefs.companionUrl.isNotEmpty
                    ? prefs.companionUrl
                    : serverUrl;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _TextSettingScreen(
                      title: 'Companion URL',
                      initialValue: initialValue,
                      hintText: 'https://music.example.com/companion',
                      helperText:
                          'Include the sub-path if your proxy uses one',
                      keyboardType: TextInputType.url,
                      // Empty clears the companion URL.
                      validator: (value) =>
                          value.isEmpty ? null : serverUrlError(value),
                      description:
                          'Where your reverse proxy serves the companion: a '
                          'sub-path such as https://music.example.com/companion, '
                          'its own subdomain, or the Navidrome URL itself when '
                          'the proxy routes the companion\'s /health and /api '
                          'paths there.',
                      onSaved: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(companionUrl: value.trim()),
                            );
                        ref.invalidate(companionAvailableProvider);
                      },
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: const Text('API key'),
              subtitle: Text(_maskApiKey(prefs.companionApiKey)),
              trailing: const _TileTrailing(),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _TextSettingScreen(
                      title: 'API key',
                      initialValue: prefs.companionApiKey,
                      hintText: 'Paste the key from config.json',
                      obscureText: true,
                      description:
                          'This key is sent with companion requests so your server can verify that Melodize is allowed to start downloads or delete files.',
                      onSaved: (value) {
                        ref.read(preferencesNotifierProvider.notifier).update(
                              prefs.copyWith(companionApiKey: value.trim()),
                            );
                        ref.invalidate(companionAvailableProvider);
                      },
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const _SectionHeader('Status'),
        GroupedSection(
          children: [
            ListTile(
              leading: _companionStatusIcon(context, prefs, statusAsync),
              title: Text(_companionStatusTitle(prefs, statusAsync)),
              subtitle: Text(_companionStatusSubtitle(prefs, statusAsync)),
              trailing: prefs.hasCompanion
                  ? IconButton(
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () =>
                          ref.invalidate(companionAvailableProvider),
                    )
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _ChoiceSettingScreen<T> extends StatelessWidget {
  final String title;
  final T currentValue;
  final List<_ChoiceOption<T>> options;
  final ValueChanged<T> onSelected;

  const _ChoiceSettingScreen({
    required this.title,
    required this.currentValue,
    required this.options,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return _SettingsPageScaffold(
      title: title,
      children: [
        RadioGroup<T>(
          groupValue: currentValue,
          onChanged: (value) {
            if (value == null) return;
            onSelected(value);
            Navigator.pop(context);
          },
          child: GroupedSection(
            children: [
              for (final option in options)
                RadioListTile<T>(
                  value: option.value,
                  title: Text(option.title),
                  subtitle: Text(option.subtitle),
                  selected: option.value == currentValue,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TextSettingScreen extends StatefulWidget {
  final String title;
  final String initialValue;
  final String hintText;
  final String? helperText;
  final String? description;
  final bool obscureText;
  final TextInputType? keyboardType;
  final ValueChanged<String> onSaved;
  // Returns an error message for an unacceptable value, or null.
  final String? Function(String value)? validator;
  final String? clearActionLabel;
  final VoidCallback? onClear;
  final Widget? footer;

  const _TextSettingScreen({
    required this.title,
    required this.initialValue,
    required this.hintText,
    required this.onSaved,
    this.helperText,
    this.description,
    this.obscureText = false,
    this.keyboardType,
    this.validator,
    this.clearActionLabel,
    this.onClear,
    this.footer,
  });

  @override
  State<_TextSettingScreen> createState() => _TextSettingScreenState();
}

class _TextSettingScreenState extends State<_TextSettingScreen> {
  late final TextEditingController _controller;
  late bool _obscure;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.addListener(() => setState(() {}));
    _obscure = widget.obscureText;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? get _error => widget.validator?.call(_controller.text.trim());

  bool get _canSave =>
      _controller.text.trim() != widget.initialValue.trim() && _error == null;

  void _save() {
    widget.onSaved(_controller.text);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return _SettingsPageScaffold(
      title: widget.title,
      actions: [
        TextButton(
          onPressed: _canSave ? _save : null,
          child: const Text('Save'),
        ),
      ],
      children: [
        if (widget.description != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              widget.description!,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: TextField(
            controller: _controller,
            decoration: InputDecoration(
              hintText: widget.hintText,
              helperText: widget.helperText,
              helperMaxLines: 2,
              errorText: _error,
              errorMaxLines: 2,
              border: const OutlineInputBorder(),
              filled: true,
              fillColor: scheme.surfaceContainerLow,
              suffixIcon: widget.obscureText
                  ? IconButton(
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                      ),
                      onPressed: () {
                        setState(() {
                          _obscure = !_obscure;
                        });
                      },
                    )
                  : null,
            ),
            keyboardType: widget.keyboardType,
            autocorrect: false,
            enableSuggestions: !widget.obscureText,
            obscureText: _obscure,
            maxLines: 1,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (_canSave) _save();
            },
          ),
        ),
        if (widget.footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: widget.footer!,
          ),
        if (widget.clearActionLabel != null && widget.onClear != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  widget.onClear!();
                  Navigator.pop(context);
                },
                style: TextButton.styleFrom(
                  foregroundColor: scheme.error,
                ),
                child: Text(widget.clearActionLabel!),
              ),
            ),
          ),
      ],
    );
  }
}

class _DeezerHelpScreen extends StatelessWidget {
  const _DeezerHelpScreen();

  @override
  Widget build(BuildContext context) {
    return const _SettingsPageScaffold(
      title: 'ARL help',
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'The ARL is a Deezer session cookie that lets the companion download lossless releases using your existing Deezer subscription.',
          ),
        ),
        _SectionHeader('Steps'),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              _Step(
                n: 1,
                text: 'Open deezer.com in a desktop browser and sign in.',
              ),
              _Step(
                n: 2,
                text: 'Open Developer Tools with F12.',
              ),
              _Step(
                n: 3,
                text: 'Go to Application in Chrome/Edge or Storage in Firefox.',
              ),
              _Step(
                n: 4,
                text: 'Open Cookies and select https://www.deezer.com.',
              ),
              _Step(
                n: 5,
                text: 'Find the cookie named arl and copy its value.',
              ),
              _Step(
                n: 6,
                text: 'Paste that value into the ARL cookie field in Melodize.',
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'The cookie usually stays valid for a long time, but if Deezer logs you out you may need to paste a fresh one.',
          ),
        ),
      ],
    );
  }
}

class _DeezerOverviewTile extends ConsumerWidget {
  const _DeezerOverviewTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesNotifierProvider);
    final statusAsync =
        prefs.hasDeezerArl ? ref.watch(deezerArlStatusProvider) : null;

    return ListTile(
      leading: const Icon(Icons.graphic_eq_rounded),
      title: const Text('Deezer'),
      subtitle: Text(
        _deezerSubtitle(
          prefs.hasDeezerArl,
          statusAsync?.valueOrNull,
          statusAsync?.isLoading ?? false,
          statusAsync?.hasError ?? false,
        ),
      ),
      trailing: _TileTrailing(
        status: _deezerStatusIcon(
          context,
          prefs.hasDeezerArl,
          statusAsync?.valueOrNull,
          statusAsync?.isLoading ?? false,
          statusAsync?.hasError ?? false,
        ),
      ),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const _DeezerSettingsScreen(),
          ),
        );
      },
    );
  }
}

class _CompanionOverviewTile extends ConsumerWidget {
  const _CompanionOverviewTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesNotifierProvider);
    final statusAsync =
        prefs.hasCompanion ? ref.watch(companionAvailableProvider) : null;

    return ListTile(
      leading: const Icon(Icons.hub_rounded),
      title: const Text('Melodize Companion'),
      subtitle: Text(_companionStatusSubtitle(prefs, statusAsync)),
      trailing: _TileTrailing(
        status: _companionStatusIcon(context, prefs, statusAsync),
      ),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const _CompanionSettingsScreen(),
          ),
        );
      },
    );
  }
}

class _DeezerInfoCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final Color textColor;
  final String title;
  final String subtitle;

  const _DeezerInfoCard({
    required this.icon,
    required this.iconColor,
    required this.backgroundColor,
    required this.textColor,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: backgroundColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: iconColor, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: textColor.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.refresh_rounded, color: iconColor, size: 20),
              tooltip: 'Re-check subscription',
              onPressed: () {
                final ref = ProviderScope.containerOf(context);
                ref.invalidate(deezerAccountStatusProvider);
                ref.invalidate(deezerArlStatusProvider);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsPageScaffold extends StatelessWidget {
  final String title;
  final bool automaticallyImplyLeading;
  final List<Widget> children;
  final List<Widget>? actions;

  const _SettingsPageScaffold({
    required this.title,
    required this.children,
    this.actions,
    this.automaticallyImplyLeading = true,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Top-level Settings tab: the same bold page title as Home and Library.
    // Sub-pages: an M3 medium app bar that collapses on scroll.
    final appBar = automaticallyImplyLeading
        ? SliverAppBar.medium(
            title: Text(title),
            pinned: true,
            backgroundColor: scheme.surface,
            surfaceTintColor: Colors.transparent,
            actions: actions,
          )
        : SliverAppBar(
            title: Text(title, style: AppTheme.pageTitleStyle(context)),
            titleSpacing: 16,
            toolbarHeight: AppTheme.pageTitleBarHeight,
            pinned: true,
            automaticallyImplyLeading: false,
            backgroundColor: scheme.surface,
            surfaceTintColor: Colors.transparent,
            actions: actions,
          );

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          appBar,
          SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...children,
                    SizedBox(height: MediaQuery.paddingOf(context).bottom + 16),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Explains how transitions are picked, with the companion's status, since
/// the behavior has no setting of its own.
void _showSmartTransitionsSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    builder: (context) => const _SmartTransitionsSheet(),
  );
}

class _SmartTransitionsSheet extends ConsumerWidget {
  const _SmartTransitionsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final scheme = theme.colorScheme;
    final configured = ref.watch(preferencesNotifierProvider).hasCompanion;
    final available = ref.watch(companionAvailableProvider);
    final analysis = ref.watch(companionAnalysisProvider);

    final String status;
    if (!configured) {
      status = 'Companion not set up. Transitions use tempo and energy '
          'estimates from genres.';
    } else {
      status = available.when(
        loading: () => 'Checking the companion…',
        error: (e, _) => "Couldn't reach the companion: $e",
        data: (up) {
          if (!up) return "Companion isn't reachable right now.";
          return analysis.when(
            loading: () => 'Companion connected. Loading analysis…',
            error: (e, _) => "Couldn't load the companion's analysis: $e",
            data: (cache) {
              final n = cache?.bpm.length ?? 0;
              return n == 0
                  ? 'Companion connected. No songs analysed yet.'
                  : 'Companion connected · $n songs analysed';
            },
          );
        },
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Smart transitions',
                style: AppTheme.emphasized(context).headlineSmall),
            const SizedBox(height: 12),
            Text(
              'Melodize picks a crossfade for each pair of songs from their '
              'tempo, energy and how quietly the first one ends.',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Text(
              'With the companion connected, songs with matching tempo and key '
              'get a beat-matched DJ blend, and fades start at phrase '
              'boundaries instead of mid-vocal.',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Text(status,
                style: text.bodyMedium?.copyWith(
                    color: scheme.primary, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _TileTrailing extends StatelessWidget {
  final Widget? status;

  const _TileTrailing({this.status});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (status != null) ...[
          status!,
          const SizedBox(width: 4),
        ],
        const Icon(Icons.chevron_right_rounded),
      ],
    );
  }
}

class _ChoiceOption<T> {
  final T value;
  final String title;
  final String subtitle;

  const _ChoiceOption({
    required this.value,
    required this.title,
    required this.subtitle,
  });
}

class _Step extends StatelessWidget {
  final int n;
  final String text;

  const _Step({
    required this.n,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.only(right: 10, top: 1),
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                '$n',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

Future<void> _removeMissingFiles(
    BuildContext context, WidgetRef ref, SubsonicConfig config) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog.adaptive(
      title: const Text('Remove missing files?'),
      content: const Text(
        'Navidrome keeps songs whose files are gone from disk in its "Missing files" list. This removes all of them from Navidrome, along with their play counts and playlist entries. Your admin account is needed.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    final removed =
        await NavidromeNativeClient(config).removeAllMissingFiles();
    messenger.showSnackBar(SnackBar(
      content: Text(removed == 0
          ? 'Navidrome has no missing files'
          : 'Removed $removed missing ${removed == 1 ? 'file' : 'files'}'),
    ));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
      content: Text('Could not remove missing files: $e'),
    ));
  }
}

Future<void> _changeServer(BuildContext context, WidgetRef ref) async {
  final scheme = Theme.of(context).colorScheme;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog.adaptive(
      title: const Text('Connect a different server?'),
      content: const Text(
        'This stops playback and permanently clears cached songs, downloaded files, and lyrics on this device. Play history is kept so recommendations still work.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          child: const Text('Continue'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final navigator = Navigator.of(context, rootNavigator: true);

  // Empty the queue, not only stop it: its songs stream from the old server
  // or play downloads deleted below, and the mini player would offer them.
  final handler = ref.read(audioHandlerNotifierProvider);
  await handler?.clearQueue();
  await handler?.resetPlaybackModes();

  try {
    final dir = await getAppStorageDirectory();
    final downloadsDir = Directory('${dir.path}/melodize_downloads');
    if (await downloadsDir.exists()) {
      await downloadsDir.delete(recursive: true);
    }
  } catch (e) {
    // Signing out still proceeds, but the user must know the downloaded
    // files are still taking up space.
    AppErrors.report("Couldn't delete downloaded files", e);
  }

  await ref.read(databaseProvider).clearAllData();

  ref.invalidate(serverConfigProvider);
  ref.invalidate(downloadedSongsProvider);
  ref.invalidate(downloadNotifierProvider);
  ref.invalidate(allSongsProvider);

  // The startup router puts the setup screen at the root; close the settings
  // pages pushed above it, or they stay on screen with no server.
  navigator.popUntil((route) => route.isFirst);
}

String _qualityLabel(String quality) {
  switch (quality) {
    case 'lossless':
      return 'Lossless (FLAC/ALAC)';
    case '320':
      return '320 kbps';
    case '192':
      return '192 kbps';
    case '128':
      return '128 kbps';
    default:
      return quality;
  }
}

String _autoDownloadLabel(String mode) {
  switch (mode) {
    case 'never':
      return 'Never';
    case 'on_play':
      return 'When played';
    case 'all':
      return 'All songs';
    default:
      return mode;
  }
}

String _themeLabel(String theme) {
  switch (theme) {
    case 'dark':
      return 'Dark';
    case 'light':
      return 'Light';
    case 'system':
      return 'System default';
    default:
      return theme;
  }
}

String _maskApiKey(String apiKey) {
  if (apiKey.isEmpty) return 'Not set';
  if (apiKey.length <= 8) return '••••••••';
  return '••••••••${apiKey.substring(apiKey.length - 8)}';
}

String _displayServerUrl(String url) {
  final trimmed = url.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) {
    return trimmed.replaceFirst(RegExp(r'^https?://'), '');
  }
  final host = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  final path = (uri.path.isEmpty || uri.path == '/') ? '' : uri.path;
  return '$host$path';
}

String _deezerSubtitle(
  bool hasArl,
  DeezerArlStatus? status,
  bool isLoading,
  bool hasError,
) {
  if (!hasArl) return 'Not connected • 30s previews only';
  if (isLoading) return 'Checking session…';
  if (hasError) return 'Could not verify — check your connection';
  switch (status) {
    case DeezerArlStatus.valid:
      return 'Connected • FLAC downloads enabled';
    case DeezerArlStatus.invalid:
      return 'Session expired • update required';
    case DeezerArlStatus.unreachable:
      return 'Can\'t reach Deezer • ARL unverified';
    case DeezerArlStatus.notSet:
    case null:
      return 'Not connected • 30s previews only';
  }
}

Widget? _deezerStatusIcon(
  BuildContext context,
  bool hasArl,
  DeezerArlStatus? status,
  bool isLoading,
  bool hasError,
) {
  final scheme = Theme.of(context).colorScheme;
  if (!hasArl) return null;
  if (isLoading) {
    return const SizedBox(
      width: 18,
      height: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
  if (hasError) {
    return Icon(Icons.wifi_off_rounded, color: scheme.onSurfaceVariant);
  }
  switch (status) {
    case DeezerArlStatus.valid:
      return Icon(Icons.check_circle_rounded, color: scheme.primary);
    case DeezerArlStatus.invalid:
      return Icon(Icons.error_rounded, color: scheme.error);
    case DeezerArlStatus.unreachable:
      return Icon(Icons.wifi_off_rounded, color: scheme.onSurfaceVariant);
    case DeezerArlStatus.notSet:
    case null:
      return null;
  }
}

String _companionStatusTitle(
  AppPreferences prefs,
  AsyncValue<bool>? statusAsync,
) {
  if (!prefs.hasCompanion) return 'Not configured';
  return statusAsync?.when(
        data: (ok) => ok ? 'Connected' : 'Cannot reach companion',
        loading: () => 'Checking connection…',
        error: (_, __) => 'Connection error',
      ) ??
      'Checking connection…';
}

String _companionStatusSubtitle(
  AppPreferences prefs,
  AsyncValue<bool>? statusAsync,
) {
  if (!prefs.hasCompanion) {
    return 'Add the URL and API key to enable server downloads';
  }
  return statusAsync?.maybeWhen(
        data: (ok) => ok
            ? 'Server downloads and delete-from-server are available'
            : 'Check the URL and API key',
        orElse: () => 'Waiting for companion status',
      ) ??
      'Waiting for companion status';
}

Widget? _companionStatusIcon(
  BuildContext context,
  AppPreferences prefs,
  AsyncValue<bool>? statusAsync,
) {
  final scheme = Theme.of(context).colorScheme;
  if (!prefs.hasCompanion) return null;
  return statusAsync?.when(
        data: (ok) => Icon(
          ok ? Icons.check_circle_rounded : Icons.error_rounded,
          color: ok ? scheme.primary : scheme.error,
        ),
        loading: () => const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        error: (_, __) => Icon(Icons.error_rounded, color: scheme.error),
      ) ??
      const SizedBox.shrink();
}
