import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/app_baseline.dart';
import '../../../../core/backup/local_backup_service.dart';
import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/tmdb_instructions_dialog.dart';
import '../../../../core/sync/device_identity.dart';
import '../../../../core/sync/sync_provider.dart';
import '../../../../core/tutorial/onboarding_tutorial_dialog.dart';
import '../../../../core/updater/app_updater_service.dart';
import '../../../library/presentation/providers/library_provider.dart';
import '../../../library/presentation/providers/watched_provider.dart';
import '../../../addons/presentation/screens/addon_manager_screen.dart';
import '../../../anime/data/providers/anime_extensions_provider.dart';
import '../../../anime/presentation/screens/anime_extensions_screen.dart';
import '../../../sources/presentation/providers/sources_provider.dart';
import '../../../../core/player/external_player_service.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../../core/backend/mirrors.dart';
import 'home_categories_manager_screen.dart';
import '../../../../core/theme/app_theme.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late TextEditingController _tmdbTokenController;
  late TextEditingController _wyzieApiKeyController;
  late TextEditingController _backendUrlController;
  late TextEditingController _syncServerUrlController;

  String _appLanguage = 'en';
  String _subtitleLanguage = 'en';
  String _themeMode = 'dark';
  bool _autoSelectSource = true;
  String _preferredSourceId = '';
  String _preferredMirror = 'auto';
  String _videoPlayer = 'native';
  String _externalPlayer = '';
  List<ExternalPlayerApp> _externalApps = const [];
  bool _externalAppsRequested = false;
  bool _autoSelectSubtitle = false;
  bool _autoSyncSubtitles = true;
  double _defaultSubtitleOffset = 0.0;
  String _librarySort = 'recent';
  bool _watchHistoryEnabled = true;
  bool _newEpisodeNotificationsEnabled = true;
  int _completionPercentage = 90;
  String _preferredQuality = 'auto';
  // Last saved token, to tell whether a save needs the token snackbar.
  String _savedToken = '';

  bool _initialized = false;
  bool _isSaving = false;

  String _syncServerUrl = '';
  bool _isSyncRegistering = false;
  bool _isSyncing = false;
  bool _isExportingBackup = false;
  bool _isImportingBackup = false;

  final AppUpdaterService _updaterService = AppUpdaterService();
  AppUpdateInfo? _updateInfo;
  bool _isCheckingForUpdates = false;
  bool _isDownloadingUpdate = false;
  double _downloadProgress = 0.0;
  String _updateError = '';
  String _currentVersion = currentAppVersionFallback;

  @override
  void initState() {
    super.initState();
    _syncServerUrlController = TextEditingController(text: _syncServerUrl);
    _loadSavedSyncServerUrl();
    _loadCurrentVersion();
  }

  Future<void> _loadCurrentVersion() async {
    final version = await _updaterService.getCurrentVersion();
    if (!mounted) return;
    setState(() {
      _currentVersion = version;
    });
  }

  @override
  void dispose() {
    if (_initialized) {
      _tmdbTokenController.dispose();
      _wyzieApiKeyController.dispose();
      _backendUrlController.dispose();
    }
    _syncServerUrlController.dispose();
    super.dispose();
  }

  void _ensureInitialized(AppSettings settings) {
    if (_initialized) return;
    _appLanguage = settings.appLanguage;
    _subtitleLanguage = settings.subtitleLanguage;
    _themeMode = settings.themeMode;
    _autoSelectSource = settings.autoSelectSource;
    _preferredSourceId = settings.preferredSourceId;
    _preferredMirror = settings.preferredMirror;
    _videoPlayer = settings.videoPlayer;
    _externalPlayer = settings.externalPlayer;
    if (!_externalAppsRequested && ExternalPlayerService.isSupported) {
      _externalAppsRequested = true;
      ExternalPlayerService.installedPlayers().then((apps) {
        if (mounted) setState(() => _externalApps = apps);
      });
    }
    _autoSelectSubtitle = settings.autoSelectSubtitle;
    _autoSyncSubtitles = settings.autoSyncSubtitles;
    _defaultSubtitleOffset = settings.defaultSubtitleOffset;
    _librarySort = settings.librarySort;
    _watchHistoryEnabled = settings.watchHistoryEnabled;
    _newEpisodeNotificationsEnabled = settings.newEpisodeNotificationsEnabled;
    _completionPercentage = settings.completionPercentage;
    _preferredQuality = settings.preferredQuality;
    _savedToken = settings.tmdbAccessToken.trim();

    _tmdbTokenController = TextEditingController(text: settings.tmdbAccessToken);
    _wyzieApiKeyController = TextEditingController(text: settings.wyzieApiKey);
    _backendUrlController = TextEditingController(text: settings.backendUrl);
    _initialized = true;
  }

  Future<void> _saveSettings() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    final current = ref.read(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);

    final next = current.copyWith(
      appLanguage: _appLanguage,
      subtitleLanguage: _subtitleLanguage,
      themeMode: _themeMode,
      tmdbAccessToken: _tmdbTokenController.text.trim(),
      wyzieApiKey: _wyzieApiKeyController.text.trim(),
      backendUrl: _backendUrlController.text.trim(),
      autoSelectSource: _autoSelectSource,
      preferredSourceId: _preferredSourceId,
      preferredMirror: _preferredMirror,
      videoPlayer: _videoPlayer,
      externalPlayer: _externalPlayer,
      autoSelectSubtitle: _autoSelectSubtitle,
      autoSyncSubtitles: _autoSyncSubtitles,
      defaultSubtitleOffset: _defaultSubtitleOffset,
      librarySort: _librarySort,
      watchHistoryEnabled: _watchHistoryEnabled,
      newEpisodeNotificationsEnabled: _newEpisodeNotificationsEnabled,
      completionPercentage: _completionPercentage,
      preferredQuality: _preferredQuality,
    );

    // Settings apply as soon as they change. Only a token change talks to
    // the backend and deserves a message; other saves stay quiet.
    final tokenChanged = next.tmdbAccessToken.trim() != _savedToken;
    if (!tokenChanged) {
      await notifier.patch((_) => next);
      if (mounted) setState(() => _isSaving = false);
      return;
    }
    _savedToken = next.tmdbAccessToken.trim();
    final syncStatus = await notifier.saveSettings(next);
    if (!mounted) return;

    final text = ref.read(appTextProvider);
    late final String message;
    Color? backgroundColor;

    switch (syncStatus) {
      case TmdbSyncStatus.synced:
        message = text.t('settings_saved_backend');
        backgroundColor = Colors.green;
        break;
      case TmdbSyncStatus.skipped:
        message = text.t('settings_saved');
        break;
      case TmdbSyncStatus.failed:
        message = text.t('settings_saved_backend_fail');
        backgroundColor = Colors.orange;
        break;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontSize: 13)),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );

    setState(() {
      _isSaving = false;
    });
  }

  Future<void> _loadSavedSyncServerUrl() async {
    final savedUrl = await DeviceIdentity.getServerUrl();
    if (!mounted || savedUrl == null || savedUrl.isEmpty) return;
    setState(() {
      _syncServerUrl = savedUrl;
      _syncServerUrlController.text = savedUrl;
    });
  }

  Future<void> _registerSyncDevice() async {
    final text = ref.read(appTextProvider);
    setState(() => _isSyncRegistering = true);
    final syncService = ref.read(syncServiceProvider);
    if (syncService == null) {
      setState(() => _isSyncRegistering = false);
      return;
    }

    _syncServerUrl = _syncServerUrlController.text.trim();
    if (_syncServerUrl.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(text.t('please_enter_sync_address')),
            backgroundColor: Colors.red,
          ),
        );
      }
      setState(() => _isSyncRegistering = false);
      return;
    }

    final deviceName = 'Device_${DateTime.now().millisecondsSinceEpoch}';
    final success = await syncService.register(
      serverUrl: _syncServerUrl,
      deviceName: deviceName,
      tmdbAccessToken: _tmdbTokenController.text.trim(),
    );

    if (mounted) {
      if (success) {
        ref.invalidate(syncRegisteredProvider);
        ref.invalidate(syncStatusProvider);
      }
      final error = syncService.lastRegisterError;
      final failedMessage = error == null || error.isEmpty
          ? text.t('sync_register_failed')
          : text.t('sync_register_failed_with').replaceAll('{param}', text.t(error));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success ? text.t('device_registered_success') : failedMessage),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
    setState(() => _isSyncRegistering = false);
  }

  Future<void> _exportLocalBackup() async {
    final text = ref.read(appTextProvider);
    if (_isExportingBackup) return;
    setState(() => _isExportingBackup = true);

    try {
      final now = DateTime.now();
      final fileName =
          'stream_app_backup_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.json';
      final outputPath = await FilePicker.platform.saveFile(
        dialogTitle: text.t('saving_backup_title'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (outputPath == null || outputPath.trim().isEmpty) return;

      final savedPath = await LocalBackupService.exportToPath(outputPath);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${text.t('backup_exported')}: $savedPath'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${text.t('backup_export_failed')}: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isExportingBackup = false);
    }
  }

  Future<void> _importLocalBackup() async {
    final text = ref.read(appTextProvider);
    if (_isImportingBackup) return;
    setState(() => _isImportingBackup = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: text.t('loading_backup_title'),
        type: FileType.custom,
        allowedExtensions: const ['json'],
        allowMultiple: false,
      );
      final inputPath = picked?.files.single.path;
      if (inputPath == null || inputPath.trim().isEmpty) return;

      final result = await LocalBackupService.importFromPath(inputPath);
      ref.invalidate(appSettingsProvider);
      ref.invalidate(libraryProvider);
      ref.invalidate(watchedProvider);
      ref.invalidate(sourcesProvider);
      ref.invalidate(syncRegisteredProvider);
      ref.invalidate(syncStatusProvider);

      await _loadSavedSyncServerUrl();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${text.t('backup_restored')}. ${text.t('library_title')}: ${result.libraryCount}, ${text.t('watched')}: ${result.watchedCount}',
          ),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${text.t('backup_restore_failed')}: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isImportingBackup = false);
    }
  }

  Future<void> _manualSync() async {
    final text = ref.read(appTextProvider);
    setState(() => _isSyncing = true);
    final syncService = ref.read(syncServiceProvider);
    if (syncService != null) {
      await syncService.syncNow();
    }
    if (mounted) {
      ref.invalidate(syncStatusProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text.t('sync_completed')),
          backgroundColor: Colors.green,
        ),
      );
    }
    setState(() => _isSyncing = false);
  }

  Future<void> _checkUpdates() async {
    final text = ref.read(appTextProvider);
    setState(() {
      _isCheckingForUpdates = true;
      _updateError = '';
    });

    try {
      final info = await _updaterService.checkForUpdate();
      setState(() {
        _updateInfo = info;
      });
      if (!mounted) return;

      if (info == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(text.t('app_up_to_date')),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${text.t('new_update_found')}: ${info.latestVersion}'),
          ),
        );
      }
    } catch (e) {
      setState(() => _updateError = e.toString());
    } finally {
      if (mounted) setState(() => _isCheckingForUpdates = false);
    }
  }

  Future<void> _installUpdate() async {
    if (_updateInfo == null) return;
    setState(() {
      _isDownloadingUpdate = true;
      _downloadProgress = 0.0;
    });

    await _updaterService.performUpdate(
      _updateInfo!,
      onProgress: (progress) => setState(() => _downloadProgress = progress),
      onComplete: () => setState(() => _isDownloadingUpdate = false),
      onError: (err) {
        final text = ref.read(appTextProvider);
        setState(() {
          _isDownloadingUpdate = false;
          _updateError = err;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${text.t('error_prefix')}: $err'),
              backgroundColor: Colors.red,
            ),
          );
        }
      },
    );
  }

  /// Bottom sheet with one choice per row; returns the picked value.
  Future<T?> _pick<T>({
    required String title,
    required T current,
    required List<(T, String)> options,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (value, label) in options)
                      ListTile(
                        title: Text(label),
                        leading: Icon(
                          value == current
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          color: value == current ? context.cs.primary : context.fgFaint,
                        ),
                        onTap: () => Navigator.pop(c, value),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choiceTile<T>({
    required IconData icon,
    required String title,
    required T value,
    required List<(T, String)> options,
    required ValueChanged<T> onChanged,
    String? subtitle,
  }) {
    final label = options.where((o) => o.$1 == value).map((o) => o.$2).firstOrNull ?? '$value';
    return ListTile(
      leading: Icon(icon, color: context.fgMuted),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle, style: TextStyle(color: context.fgFaint, fontSize: 12)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.cs.primary, fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: context.fgFaint),
        ],
      ),
      onTap: () async {
        final picked = await _pick<T>(title: title, current: value, options: options);
        if (picked != null && picked != value) onChanged(picked);
      },
    );
  }

  Widget _switchTile({
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    String? subtitle,
  }) {
    return SwitchListTile(
      secondary: Icon(icon, color: context.fgMuted),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle, style: TextStyle(color: context.fgFaint, fontSize: 12)),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _navTile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    Color? iconColor,
    Color? subtitleColor,
  }) {
    return ListTile(
      leading: Icon(icon, color: iconColor ?? context.fgMuted),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: TextStyle(color: subtitleColor ?? context.fgFaint, fontSize: 12)),
      trailing: trailing ?? Icon(Icons.chevron_right_rounded, color: context.fgFaint),
      onTap: onTap,
    );
  }

  void _apply(VoidCallback change) {
    setState(change);
    _saveSettings();
  }

  Widget _busy() => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final text = ref.watch(appTextProvider);
    final animeExtensions = ref.watch(animeExtensionsProvider);
    final addons = ref.watch(addonsProvider);
    _ensureInitialized(settings);
    final hasToken = _tmdbTokenController.text.trim().isNotEmpty;

    String qualityLabel(String q) => q == 'auto' ? text.t('quality_auto') : (q == '2160' ? '4K (2160p)' : '${q}p');

    final externalOptions = <(String, String)>[
      ('', text.t('in_app_player')),
      (ExternalPlayerService.askValue, text.t('external_player_ask')),
      for (final app in _externalApps) (app.packageName, app.label),
      if (_externalPlayer.isNotEmpty &&
          _externalPlayer != ExternalPlayerService.askValue &&
          !_externalApps.any((a) => a.packageName == _externalPlayer))
        (_externalPlayer, _externalPlayer),
    ];

    final sections = <Widget>[
      // Playback first: it is what people come here to change.
      SettingsGroup(
        title: text.t('settings_playback'),
        children: [
          _choiceTile<String>(
            icon: Icons.hd_rounded,
            title: text.t('preferred_quality'),
            subtitle: text.t('preferred_quality_desc'),
            value: _preferredQuality,
            options: [for (final q in supportedQualities) (q, qualityLabel(q))],
            onChanged: (v) => _apply(() => _preferredQuality = v),
          ),
          _choiceTile<String>(
            icon: Icons.smart_display_rounded,
            title: text.t('video_player'),
            subtitle: text.t('video_player_desc'),
            value: _videoPlayer,
            options: [
              ('native', 'ExoPlayer (${text.t('recommended')})'),
              ('media_kit', 'MPV (media_kit)'),
              ('vlc', 'VLC'),
              ('webview', 'WebView'),
            ],
            onChanged: (v) => _apply(() => _videoPlayer = v),
          ),
          if (ExternalPlayerService.isSupported)
            _choiceTile<String>(
              icon: Icons.open_in_new_rounded,
              title: text.t('video_player_app'),
              subtitle: text.t('video_player_app_desc'),
              value: _externalPlayer,
              options: externalOptions,
              onChanged: (v) => _apply(() => _externalPlayer = v),
            ),
          _switchTile(
            icon: Icons.flash_auto_rounded,
            title: text.t('auto_select_source'),
            subtitle: text.t('auto_select_source_desc'),
            value: _autoSelectSource,
            onChanged: (v) => _apply(() => _autoSelectSource = v),
          ),
          _choiceTile<int>(
            icon: Icons.task_alt_rounded,
            title: text.t('completion_percentage'),
            subtitle: text.t('completion_percentage_desc'),
            value: _completionPercentage,
            options: [for (final p in const [80, 85, 90, 95]) (p, text.percent(p))],
            onChanged: (v) => _apply(() => _completionPercentage = v),
          ),
        ],
      ),
      SettingsGroup(
        title: text.t('subtitles'),
        children: [
          _choiceTile<String>(
            icon: Icons.translate_rounded,
            title: text.t('subtitle_language'),
            value: _subtitleLanguage,
            options: [for (final e in supportedSubtitleLanguages.entries) (e.key, e.value)],
            onChanged: (v) => _apply(() => _subtitleLanguage = v),
          ),
          _switchTile(
            icon: Icons.closed_caption_rounded,
            title: text.t('auto_select_subtitle'),
            value: _autoSelectSubtitle,
            onChanged: (v) => _apply(() => _autoSelectSubtitle = v),
          ),
          _switchTile(
            icon: Icons.graphic_eq_rounded,
            title: text.t('auto_sync'),
            subtitle: text.t('auto_sync_desc'),
            value: _autoSyncSubtitles,
            onChanged: (v) => _apply(() => _autoSyncSubtitles = v),
          ),
        ],
      ),
      SettingsGroup(
        title: text.t('settings_appearance'),
        children: [
          _choiceTile<String>(
            icon: Icons.contrast_rounded,
            title: text.t('theme_mode'),
            value: _themeMode,
            options: [
              ('system', text.t('theme_system')),
              ('dark', text.t('theme_dark')),
              ('amoled', text.t('theme_amoled')),
              ('light', text.t('theme_light')),
            ],
            onChanged: (v) => _apply(() => _themeMode = v),
          ),
          _choiceTile<String>(
            icon: Icons.language_rounded,
            title: text.t('app_language'),
            value: _appLanguage,
            options: [for (final e in supportedAppLanguages.entries) (e.key, e.value)],
            onChanged: (v) => _apply(() => _appLanguage = v),
          ),
          _navTile(
            icon: Icons.view_agenda_rounded,
            title: text.t('home_rows'),
            subtitle: text.t('home_rows_desc'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HomeCategoriesManagerScreen()),
            ),
          ),
          _choiceTile<String>(
            icon: Icons.sort_rounded,
            title: text.t('library_sort'),
            value: _librarySort,
            options: [
              for (final e in supportedLibrarySortOptions.entries)
                (e.key, text.t('sort_${e.key}')),
            ],
            onChanged: (v) => _apply(() => _librarySort = v),
          ),
        ],
      ),
      SettingsGroup(
        title: text.t('settings_sources'),
        children: [
          _navTile(
            icon: Icons.vpn_key_rounded,
            title: 'TMDB API',
            subtitle: hasToken ? text.t('connected') : text.t('not_configured_tap'),
            subtitleColor: hasToken ? AppColors.good : Colors.orange,
            trailing: Icon(Icons.edit_rounded, color: context.fgFaint, size: 18),
            onTap: () => _openTmdbModal(context, text),
          ),
          _navTile(
            icon: Icons.hub_rounded,
            title: text.t('movie_addons'),
            subtitle: text.t('movie_addons_desc'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AddonManagerScreen()),
            ),
          ),
          _choiceTile<String>(
            icon: Icons.push_pin_rounded,
            title: text.t('pinned_source'),
            subtitle: text.t('pinned_source_desc'),
            value: _preferredSourceId,
            options: [
              ('', text.t('pinned_source_auto')),
              for (final a in addons.where((a) => a.enabled)) (a.id, a.name),
              if (_preferredSourceId.isNotEmpty &&
                  !addons.any((a) => a.enabled && a.id == _preferredSourceId))
                (_preferredSourceId, _preferredSourceId),
            ],
            onChanged: (v) => _apply(() => _preferredSourceId = v),
          ),
          _navTile(
            icon: Icons.extension_rounded,
            title: text.t('anime_extensions'),
            subtitle:
                '${animeExtensions.where((e) => e.isEnabled).length}/${animeExtensions.length} ${text.t('active')}',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AnimeExtensionsScreen()),
            ),
          ),
          _choiceTile<String>(
            icon: Icons.dns_rounded,
            title: text.t('preferred_mirror'),
            subtitle: text.t('preferred_mirror_desc'),
            value: vidBoxMirrors.contains(_preferredMirror) ? _preferredMirror : 'auto',
            options: [
              ('auto', text.t('pinned_source_auto')),
              for (final m in vidBoxMirrors) (m, 'VidBox - ${mirrorLabel(m)}'),
            ],
            onChanged: (v) => _apply(() => _preferredMirror = v),
          ),
        ],
      ),
      SettingsGroup(
        title: text.t('settings_data'),
        children: [
          _switchTile(
            icon: Icons.history_rounded,
            title: text.t('save_watch_history'),
            value: _watchHistoryEnabled,
            onChanged: (v) => _apply(() => _watchHistoryEnabled = v),
          ),
          _switchTile(
            icon: Icons.notifications_active_outlined,
            title: text.t('new_episode_alerts'),
            subtitle: text.t('new_episode_alerts_desc'),
            value: _newEpisodeNotificationsEnabled,
            onChanged: (v) => _apply(() => _newEpisodeNotificationsEnabled = v),
          ),
          _navTile(
            icon: Icons.file_upload_outlined,
            title: text.t('export_backup'),
            trailing: _isExportingBackup ? _busy() : null,
            onTap: _isExportingBackup ? null : _exportLocalBackup,
          ),
          _navTile(
            icon: Icons.file_download_outlined,
            title: text.t('import_backup'),
            trailing: _isImportingBackup ? _busy() : null,
            onTap: _isImportingBackup ? null : _importLocalBackup,
          ),
          _navTile(
            icon: Icons.cloud_queue_rounded,
            title: text.t('cloud_sync_server'),
            subtitle: _syncServerUrl.isNotEmpty ? _syncServerUrl : text.t('not_configured'),
            onTap: () => _openSyncServerModal(context, text),
          ),
          _navTile(
            icon: Icons.cloud_sync_rounded,
            title: text.t('sync_now'),
            trailing: _isSyncing ? _busy() : Icon(Icons.sync_rounded, color: context.fgFaint),
            onTap: _isSyncing ? null : _manualSync,
          ),
        ],
      ),
      SettingsGroup(
        title: text.t('settings_about'),
        children: [
          ListTile(
            leading: Icon(Icons.info_outline_rounded, color: context.fgMuted),
            title: Text(text.t('app_name')),
            subtitle: Text('${text.t('version')} $_currentVersion',
                style: TextStyle(color: context.fgFaint, fontSize: 12)),
            trailing: FilledButton.tonal(
              onPressed: _isCheckingForUpdates ? null : _checkUpdates,
              child: _isCheckingForUpdates ? _busy() : Text(text.t('check_for_updates')),
            ),
          ),
          if (_updateInfo != null)
            ListTile(
              leading: Icon(Icons.system_update_rounded, color: context.cs.primary),
              title: Text('${text.t('new_update_found')}: ${_updateInfo!.latestVersion}'),
              subtitle: _isDownloadingUpdate
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: LinearProgressIndicator(value: _downloadProgress),
                    )
                  : null,
              trailing: FilledButton(
                onPressed: _isDownloadingUpdate ? null : _installUpdate,
                child: Text(text.t('install_update')),
              ),
            ),
          if (_updateError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Text(_updateError, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
            ),
          _navTile(
            icon: Icons.star_rate_rounded,
            iconColor: Colors.amber,
            title: text.t('rate_app'),
            subtitle: text.t('rate_app_desc'),
            trailing: Icon(Icons.open_in_new_rounded, color: context.fgFaint, size: 18),
            onTap: AppBaseline.openRepo,
          ),
          if (AppBaseline.donationUrl.isNotEmpty)
            _navTile(
              icon: Icons.favorite_rounded,
              iconColor: Colors.pinkAccent,
              title: text.t('support_app'),
              subtitle: text.t('support_app_desc'),
              trailing: Icon(Icons.open_in_new_rounded, color: context.fgFaint, size: 18),
              onTap: AppBaseline.openDonation,
            ),
          _navTile(
            icon: Icons.help_outline_rounded,
            title: text.t('tutorial_title'),
            onTap: () => OnboardingTutorialDialog.show(context),
          ),
        ],
      ),
    ];

    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return Scaffold(
      appBar: AppBar(title: Text(text.t('settings'))),
      body: wide
          // Two columns on wide screens so nothing needs a long scroll.
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 32),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: [sections[0], sections[1], sections[2]])),
                  Expanded(child: Column(children: [sections[3], sections[4], sections[5]])),
                ],
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(0, 4, 0, 24 + MediaQuery.paddingOf(context).bottom),
              children: sections,
            ),
    );
  }

  void _openTmdbModal(BuildContext context, AppText text) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.cs.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'TMDB Access Token',
                style: TextStyle(color: context.fg, fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 8),
              Text(
                text.languageCode == 'tr'
                    ? 'Film ve dizi afişleri ve metaverileri için TMDB Read Access Token (v4) gereklidir.'
                    : 'Required for movies and TV series posters, metadata and discovery.',
                style: TextStyle(color: context.fgMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _tmdbTokenController,
                maxLines: 2,
                style: TextStyle(color: context.fg, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...',
                  hintStyle: TextStyle(color: context.cs.outline),
                  filled: true,
                  fillColor: context.cardHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: context.line),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.help_outline, size: 16),
                    label: Text(text.t('how_to_get_token')),
                    onPressed: () => showTmdbTokenInstructions(context, text),
                  ),
                  FilledButton(
                                        onPressed: () {
                      Navigator.pop(ctx);
                      _saveSettings();
                    },
                    child: Text(text.t('save')),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _openSyncServerModal(BuildContext context, AppText text) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx2, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx2).viewInsets.bottom + 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: context.cs.outline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    text.t('sync_title'),
                    style: TextStyle(color: context.fg, fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    text.t('sync_desc'),
                    style: TextStyle(color: context.fgMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _syncServerUrlController,
                    style: TextStyle(color: context.fg, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'https://sync.example.com',
                      hintStyle: TextStyle(color: context.cs.outline),
                      filled: true,
                      fillColor: context.cardHigh,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: context.line),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                                            onPressed: _isSyncRegistering
                          ? null
                          : () async {
                              setModalState(() => _isSyncRegistering = true);
                              await _registerSyncDevice();
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                      icon: _isSyncRegistering
                          ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: context.fg))
                          : const Icon(Icons.app_registration_rounded),
                      label: Text(text.t('register_device')),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
