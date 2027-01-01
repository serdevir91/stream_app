import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/subtitles/video_name.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:audio_session/audio_session.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as windows_webview;

import '../../../../core/app_baseline.dart';
import '../../../../core/backend/addon_service_provider.dart';
import '../../../../core/subtitles/online_subtitle_repository.dart';
import '../../../../core/subtitles/subtitle_engine.dart';
import '../../../../core/subtitles/subtitle_prefs.dart';
import '../../../../core/player/stream_headers.dart';
import '../../../../core/i18n/app_text.dart';
import '../../../../core/player/local_media_server.dart';
import '../../../../core/player/external_player_service.dart';

import '../providers/player_provider.dart';
import '../../../../core/backend/mirrors.dart';
import '../../domain/watch_progress.dart';
import '../../../../core/settings/app_settings.dart';
import '../../data/repositories/watch_history_repository.dart';
import '../widgets/playback_bridge.dart';
import '../widgets/player_controls.dart';
import '../widgets/webview_playback_bridge.dart';
import '../subtitles/subtitle_panel.dart';
import '../subtitles/subtitle_session.dart';
import '../../../../core/player/player_device.dart';
import '../../../search/presentation/providers/search_provider.dart';
import '../../domain/entities/watch_history.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/theme/app_theme.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  /// Id for a file or link opened by hand. It keeps its place in the film,
  /// but stays out of "continue watching" and the sync server.
  static String openedId(String source) =>
      'open:${sha1.convert(utf8.encode(source))}';
  static bool isOpened(String mediaId) => mediaId.startsWith('open:');

  final String mediaId;
  final String title;
  final String type; // 'movie' or 'tv'
  final int season;
  final int episode;
  final String? posterUrl;
  final String? backdropUrl;
  final String? sourceId;
  final String? initialStreamUrl;
  final String? initialProvider;
  final bool initialIsDirectLink;
  final List<Map<String, dynamic>>? initialStreams;
  final String subtitleLanguage;
  final int? runtimeMinutes;
  final int? nextSeasonNumber;
  final int? nextEpisodeNumber;
  final String? nextEpisodeTitle;
  final int? totalEpisodesInSeason;
  final bool preferAnimeSources;
  /// File name of a video opened by hand, when the address does not show it.
  final String? sourceName;

  /// A path, or a content:// address from Android's file picker.
  final String? localVideoPath;
  final String? localSubtitlePath;
  final String? preferredPlayer;

  const PlayerScreen({
    super.key,
    required this.mediaId,
    required this.title,
    required this.type,
    this.season = 1,
    this.episode = 1,
    this.posterUrl,
    this.backdropUrl,
    this.sourceId,
    this.initialStreamUrl,
    this.initialProvider,
    this.initialIsDirectLink = true,
    this.initialStreams,
    this.subtitleLanguage = 'tr',
    this.runtimeMinutes,
    this.nextSeasonNumber,
    this.nextEpisodeNumber,
    this.nextEpisodeTitle,
    this.totalEpisodesInSeason,
    this.preferAnimeSources = false,
    this.sourceName,
    this.localVideoPath,
    this.localSubtitlePath,
    this.preferredPlayer,
  });

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _androidWebViewChannel = MethodChannel(
    'stream_app/android_webview',
  );
  static final Map<int, void Function(String payload)> _androidBridgeListeners =
      {};
  static bool _androidChannelHooked = false;
  static String? _embedBridgeScriptTemplate;

  Player? _player;
  VideoController? _videoController;
  WebViewController? _embedWebViewController;
  windows_webview.WebviewController? _windowsEmbedController;
  WebViewPlaybackBridge? _webBridge;
  int? _androidWebViewId;
  bool _useSitePlayer = false;
  SubtitleDocument? _webReferenceSubtitles;
  bool _isDirectLink = true;
  bool _isDisposed = false;
  bool _isLoading = true;
  String? _errorMessageKey;
  String? _errorMessageParam;
  String _loadingStatusKey = 'searching_video_source';
  bool _initialized = false;
  String? _embedUrl;
  int _embedLoadAttempt = 0;
  int _directFallbackAttempt = 0;
  int _directAutoplayAttempt = 0;
  Timer? _progressAutosaveTimer;
  final Stopwatch _embedWatchStopwatch = Stopwatch();
  int _embedPositionOffsetMs = 0;
  int? _lastEmbedPositionMs;
  int? _lastEmbedDurationMs;
  String? _currentStreamUrl;
  int _savedPositionMs = 0;
  // External player: last result shown on the return panel, and a flag that
  // keeps playback in-app after the user picks "Play here".
  ExternalPlaybackResult? _externalResult;
  bool _forceInApp = false;
  String? _externalOverride;
  vp.VideoPlayerController? _nativeController;
  VlcPlayerController? _vlcViewController;
  int _selectedSubtitleTrackIndex = -1;
  late final SubtitleSession _subs;
  bool _canPip = false;
  bool _panelOpen = false;
  OnlineSubtitleResult? _activeOnlineSubtitle;
  bool _nativeSubtitlesEnabled = true;
  bool _embedSubtitlesEnabled = true;
  SubtitleDocument _parsedCaptions = SubtitleDocument.empty;
  // Captions live in notifiers so a cue change repaints only the caption,
  // not the whole player (video surface included).
  final ValueNotifier<String> _directCaption = ValueNotifier('');
  set _directCaptionText(String v) => _directCaption.value = v;
  Timer? _directSubtitleTimer;
  SubtitleDocument _embedCaptions = SubtitleDocument.empty;
  final ValueNotifier<String> _embedCaption = ValueNotifier('');
  set _embedCaptionText(String v) => _embedCaption.value = v;
  Timer? _embedSubtitleTimer;
  bool _embedSubtitleTickRunning = false;
  double _subtitleDelaySeconds = 0.0;
  double _subtitleScale = 1.0;
  // null = automatic frame-rate correction, otherwise a fixed scale.
  double? _subtitleScaleOverride;
  bool _subtitleScaleChecked = false;
  int _lastRawPositionMs = -1;
  final Stopwatch _positionSampleClock = Stopwatch();
  SubtitleTiming get _subtitleTiming => SubtitleTiming(
    offsetSeconds: _subtitleDelaySeconds,
    scale: _subtitleScaleOverride ?? _subtitleScale,
  );
  List<Map<String, dynamic>> _availableStreams = const [];
  // Bumped when a native init is superseded, so a late initialize() result
  // is dropped instead of replacing the current source.
  int _nativeInitGen = 0;

  // One control surface over whichever direct engine is active.
  PlaybackBridge? _bridge;
  Object? _bridgeEngine;
  BoxFit _videoFit = BoxFit.contain;

  /// Bridge for the active direct engine, rebuilt when the engine changes.
  PlaybackBridge? _currentBridge() {
    Object? engine;
    if (_player != null) {
      engine = _player;
    } else if (_nativeController != null &&
        _nativeController!.value.isInitialized) {
      engine = _nativeController;
    } else if (_vlcViewController != null) {
      engine = _vlcViewController;
    }
    if (identical(engine, _bridgeEngine)) return _bridge;
    final old = _bridge;
    _bridgeEngine = engine;
    _bridge = switch (engine) {
      Player p => PlaybackBridge.mediaKit(p),
      vp.VideoPlayerController c => PlaybackBridge.native(c),
      VlcPlayerController c => PlaybackBridge.vlc(c),
      _ => null,
    };
    final bridge = _bridge;
    if (bridge != null) {
      final height = _settings.preferredHeight;
      if (height != null) unawaited(_applyPreferredQuality(bridge, height));
      // Save the moment playback pauses, not only on the 15 s timer.
      var wasPlaying = bridge.state.value.playing;
      bridge.state.addListener(() {
        final playing = bridge.state.value.playing;
        if (wasPlaying && !playing && !_isDisposed) unawaited(_saveProgress());
        wasPlaying = playing;
      });
    }
    if (old != null) {
      // The old bridge's listeners may still be attached in this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          old.dispose();
        } catch (_) {}
      });
    }
    return _bridge;
  }
  /// Opens adaptive streams in the quality chosen in Settings.
  Future<void> _applyPreferredQuality(PlaybackBridge bridge, int height) async {
    for (var i = 0;
        i < 20 &&
            (identical(bridge, _bridge) || identical(bridge, _webBridge)) &&
            !_isDisposed;
        i++) {
      if (bridge.state.value.duration > Duration.zero) {
        try {
          await bridge.preferHeight(height);
        } catch (e) {
          debugPrint('Preferred quality: $e');
        }
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  String? _currentMirrorName;

  String get _selectedVideoPlayer {
    final pref = widget.preferredPlayer;
    if (pref != null && pref.isNotEmpty && !pref.startsWith('ext:')) {
      return pref;
    }
    try {
      return ref.read(appSettingsProvider).videoPlayer;
    } catch (_) {
      return 'native';
    }
  }

  bool get _useNativePlayer => _selectedVideoPlayer == 'native';
  bool get _useVlcPlayer => _selectedVideoPlayer == 'vlc';
  bool get _forceWebView => _selectedVideoPlayer == 'webview';

  static bool _looksLikeHls(String url) {
    final lower = url.toLowerCase();
    return lower.contains('m3u8') || lower.contains('/hls');
  }

  /// Package of the external player to use, [ExternalPlayerService.askValue]
  /// for the system chooser, or null to play in-app. `preferredPlayer`
  /// `ext:<package>` forces an external app for this screen.
  String? get _externalTarget {
    if (_forceInApp || !ExternalPlayerService.isSupported) return null;
    if (_externalOverride != null) return _externalOverride;
    final pref = widget.preferredPlayer;
    if (pref != null && pref.startsWith('ext:')) {
      final pkg = pref.substring(4);
      return pkg.isEmpty ? ExternalPlayerService.askValue : pkg;
    }
    if (pref != null && pref.isNotEmpty) return null;
    try {
      final value = ref.read(appSettingsProvider).externalPlayer;
      return value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  Set<String> _trustedEmbedHosts = const {};
  bool _showOverlayControls = true;
  Timer? _overlayControlsTimer;
  bool _showNextEpisodeOverlay = false;
  bool _nextEpisodeDismissed = false;
  int? _resolvedNextSeasonNumber;
  int? _resolvedNextEpisodeNumber;
  String? _resolvedNextEpisodeTitle;

  int? get _effectiveNextSeasonNumber => widget.nextSeasonNumber ?? _resolvedNextSeasonNumber;
  int? get _effectiveNextEpisodeNumber => widget.nextEpisodeNumber ?? _resolvedNextEpisodeNumber;
  String? get _effectiveNextEpisodeTitle => widget.nextEpisodeTitle ?? _resolvedNextEpisodeTitle;

  bool _isSeriesType(String value) {
    final type = value.trim().toLowerCase();
    return type == 'tv' || type == 'series' || type == 'show';
  }

  String get _normalizedMediaType =>
      _isSeriesType(widget.type) ? 'tv' : 'movie';

  String get _backendMediaType =>
      _isSeriesType(widget.type) ? 'series' : 'movie';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Kept in fields: Riverpod forbids `ref` in dispose(), where the final
    // progress save runs.
    _historyRepo = ref.read(watchHistoryRepositoryProvider);
    ref.listenManual<AppSettings>(
      appSettingsProvider,
      (_, next) => _settings = next,
      fireImmediately: true,
    );
    if (widget.initialStreams != null && widget.initialStreams!.isNotEmpty) {
      _availableStreams = widget.initialStreams!;
    }
    _subtitleDelaySeconds =
        SubtitlePrefs.offsetFor(widget.mediaId) ??
        ref.read(appSettingsProvider).defaultSubtitleOffset;
    _subs = SubtitleSession(search: _searchSubtitles)..addListener(_onSubtitles);
    unawaited(PlayerDevice.canPip().then((ok) {
      if (mounted && ok) setState(() => _canPip = true);
    }));
    _chosenOrientation = _onTop?._chosenOrientation;
    _onTop = this;
    _enterFullscreenMode();
    _armControlsAutoHide();
    _configureAudioSession();
    WakelockPlus.enable();
    if (_isTvPlayback) {
      unawaited(_resolveNextTargetIfNeeded());
    }
  }

  Future<void> _resolveNextTargetIfNeeded() async {
    if (!_isTvPlayback) return;
    if (widget.nextEpisodeNumber != null) {
      _resolvedNextSeasonNumber = widget.nextSeasonNumber ?? widget.season;
      _resolvedNextEpisodeNumber = widget.nextEpisodeNumber;
      _resolvedNextEpisodeTitle = widget.nextEpisodeTitle;
      return;
    }
    try {
      final seasons = await ref.read(seriesSeasonsProvider(widget.mediaId).future);
      if (seasons.isEmpty) return;
      final ordered = [...seasons]..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
      final currentSeasonIdx = ordered.indexWhere((s) => s.seasonNumber == widget.season);
      if (currentSeasonIdx == -1) return;
      final currentSeason = ordered[currentSeasonIdx];
      if (widget.episode < currentSeason.episodeCount) {
        if (mounted) {
          setState(() {
            _resolvedNextSeasonNumber = widget.season;
            _resolvedNextEpisodeNumber = widget.episode + 1;
            _resolvedNextEpisodeTitle = _episodeLine(currentSeason.name, currentSeason.seasonNumber, widget.episode + 1);
          });
        }
      } else if (currentSeasonIdx + 1 < ordered.length) {
        final nextSeason = ordered[currentSeasonIdx + 1];
        if (mounted) {
          setState(() {
            _resolvedNextSeasonNumber = nextSeason.seasonNumber;
            _resolvedNextEpisodeNumber = 1;
            _resolvedNextEpisodeTitle = _episodeLine(nextSeason.name, nextSeason.seasonNumber, 1);
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(
        const AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionMode: AVAudioSessionMode.moviePlayback,
          androidAudioAttributes: AndroidAudioAttributes(
            contentType: AndroidAudioContentType.movie,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          androidWillPauseWhenDucked: true,
        ),
      );
    } catch (e) {
      debugPrint('Audio session config failed: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      _stopAllPlayback();
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Persist now: the OS may kill the app while it is in the background.
      unawaited(_saveProgress());
      if (_isDirectLink) {
        if (_nativeController != null) {
          try {
            _nativeController?.pause();
          } catch (_) {}
        } else if (_vlcViewController != null) {
          try {
            _vlcViewController?.pause();
          } catch (_) {}
        } else if (_player != null) {
          try {
            _savedPositionMs = _player!.state.position.inMilliseconds;
          } catch (_) {}
          _progressAutosaveTimer?.cancel();
          try {
            _player?.stop();
          } catch (_) {}
          try {
            _player?.dispose();
          } catch (_) {}
          setState(() {
            _player = null;
            _videoController = null;
          });
        }
      } else {
        // Embed: just pause the video via JS, don't destroy the WebView.
        _pauseEmbedPlayback();
      }
    }
    if (state == AppLifecycleState.resumed) {
      _enterFullscreenMode();
      if (_isDirectLink) {
        if (_nativeController != null) {
          try {
            _nativeController?.play();
          } catch (_) {}
        } else if (_vlcViewController != null) {
          try {
            _vlcViewController?.play();
          } catch (_) {}
        } else if (_player == null && _currentStreamUrl != null) {
          _reinitializeDirectPlayer();
        }
      } else {
        // Embed: resume the video via JS.
        _resumeEmbedPlayback();
      }
    }
  }

  /// Pauses embed video without destroying the WebView content.
  void _pauseEmbedPlayback() {
    const js =
        'document.querySelectorAll("video,audio").forEach(e=>e.pause());';
    try {
      _embedWebViewController?.runJavaScript(js);
    } catch (_) {}
    try {
      _windowsEmbedController?.executeScript(js);
    } catch (_) {}
  }

  /// Resumes embed video playback after returning from background.
  void _resumeEmbedPlayback() {
    const js =
        'document.querySelectorAll("video").forEach(e=>{if(e.paused)e.play().catch(()=>{})});';
    try {
      _embedWebViewController?.runJavaScript(js);
    } catch (_) {}
    try {
      _windowsEmbedController?.executeScript(js);
    } catch (_) {}
  }

  String _episodeLine(String season, int number, int episode) {
    final text = ref.read(appTextProvider);
    final name = season.isNotEmpty ? season : '${text.t('season')} $number';
    return '$name • ${text.t('episode')} $episode';
  }

  void _reinitializeDirectPlayer() {
    final url = _currentStreamUrl;
    if (url == null || url.isEmpty || _isDisposed) return;

    if (_useNativePlayer) {
      unawaited(
        _initNativePlayer(
          url,
          seekMs: _savedPositionMs,
          headers: _headersForStream(url),
        ).then((_) => _startSubtitles(url, headers: _headersForStream(url))),
      );
    } else {
      final player = Player();
      final controller = VideoController(player);
      setState(() {
        _player = player;
        _videoController = controller;
        _isLoading = false;
      });
      player.open(
        Media(
          url,
          httpHeaders: _headersForStream(url),
          start: _savedPositionMs > 0
              ? Duration(milliseconds: _savedPositionMs)
              : null,
        ),
        play: true,
      );
      _ensureDirectPlaybackStarts(player);
      _startProgressAutosave();
      unawaited(_startSubtitles(url, headers: _headersForStream(url)));
    }
  }

  /// Position of the last healthy frame: the engine forgets it on an error.
  int _lastGoodMs = 0;
  bool _connectionLost = false;

  void _watchNativePlayer(vp.VideoPlayerController ctrl) {
    void listen() {
      final v = ctrl.value;
      if (!v.hasError) {
        final ms = v.position.inMilliseconds;
        if (ms > 0) _lastGoodMs = ms;
        return;
      }
      ctrl.removeListener(listen);
      if (_isDisposed || !identical(ctrl, _nativeController)) return;
      debugPrint('Playback stopped: ${v.errorDescription}');
      unawaited(_reconnect());
    }

    ctrl.addListener(listen);
  }

  /// Picks the film up where it stopped after the network dropped.
  Future<void> _reconnect() async {
    final url = _currentStreamUrl;
    if (_isDisposed || !mounted || url == null || url.isEmpty) return;
    final resumeAt = _lastGoodMs;
    var gen = _nativeInitGen;
    final lost = _nativeController;
    setState(() {
      _connectionLost = true;
      _nativeController = null;
      _errorMessageKey = null;
      _isLoading = true;
      _loadingStatusKey = 'reconnecting';
    });
    unawaited(lost?.dispose().catchError((_) {}));
    for (final wait in const [1, 3, 6, 10]) {
      await Future<void>.delayed(Duration(seconds: wait));
      if (_isDisposed || !mounted || gen != _nativeInitGen || !_isDirectLink) return;
      final back = await _initNativePlayer(
        url,
        seekMs: resumeAt,
        headers: _headersForStream(url),
        reconnecting: true,
      );
      if (back) {
        _connectionLost = false;
        return;
      }
      gen = _nativeInitGen;
    }
    if (_isDisposed || !mounted) return;
    setState(() {
      _isLoading = false;
      _errorMessageKey = 'connection_lost';
    });
  }

  /// True when the native engine is playing. With [reconnecting] a failure is
  /// reported to the caller instead of handing the link to the other engine.
  Future<bool> _initNativePlayer(
    String url, {
    int seekMs = 0,
    Map<String, String>? headers,
    bool reconnecting = false,
  }) async {
    final gen = ++_nativeInitGen;
    final prevNative = _nativeController;
    _nativeController = null;
    if (prevNative != null) {
      // Not awaited: releasing the old decoder should not delay the new one.
      unawaited(prevNative.dispose().catchError((_) {}));
    }

    final uri = Uri.parse(url);
    final ctrl = vp.VideoPlayerController.networkUrl(
      uri,
      httpHeaders: headers ?? const {},
      // Proxy and resolver URLs often hide the .m3u8 extension; without the
      // hint ExoPlayer probes the stream as progressive and stalls.
      formatHint: _looksLikeHls(url) ? vp.VideoFormat.hls : null,
    );
    try {
      // A dead source used to hang here forever; time out and fall back.
      await ctrl.initialize().timeout(const Duration(seconds: 12));
      if (_isDisposed || gen != _nativeInitGen) {
        // Superseded by another source while initializing.
        ctrl.dispose();
        return false;
      }
      // Seek first, then play, so the stream buffers once at the resume
      // point instead of at 0 and again after the seek.
      if (seekMs > 0) {
        await ctrl.seekTo(Duration(milliseconds: seekMs));
      }
      await ctrl.play();
      if (_isDisposed || gen != _nativeInitGen) {
        ctrl.dispose();
        return false;
      }
      setState(() {
        _nativeController = ctrl;
        _isLoading = false;
      });
      _watchNativePlayer(ctrl);
      _startProgressAutosave();
      return true;
    } catch (e) {
      debugPrint('Native player init failed: $e');
      ctrl.dispose();
      if (_isDisposed || gen != _nativeInitGen || reconnecting) return false;
      // Fallback to media_kit
      final player = Player();
      final controller = VideoController(player);
      setState(() {
        _player = player;
        _videoController = controller;
        _isLoading = false;
      });
      player.open(Media(url, httpHeaders: headers), play: true);
      _ensureDirectPlaybackStarts(player);
      _startProgressAutosave();
      return false;
    }
  }

  /// Subtitles for direct playback: what came with the stream first, then a
  /// search, then the timing check against the sound.
  Future<void> _startSubtitles(
    String url, {
    Map<String, String>? headers,
    bool isLocal = false,
    bool sync = true,
  }) async {
    if (_isDisposed || !_isDirectLink) return;
    final matched = _availableStreams.firstWhere(
      (s) => s['url'] == url,
      orElse: () => const {},
    );
    final attached = matched['subtitles'];
    if (attached is List) {
      _subs.addChoices([
        for (final s in attached.whereType<Map>())
          if ((s['url'] ?? '').toString().isNotEmpty)
            SubtitleChoice(
              OnlineSubtitleResult(
                url: s['url'].toString(),
                label: (s['label'] ?? s['language'] ?? '').toString(),
                languageCode: shortLanguage((s['language'] ?? s['lang'] ?? 'und').toString()),
                format: (s['format'] ?? '').toString(),
              ),
              SubtitleOrigin.stream,
            ),
      ]);
    }
    _playingVideo = (url: url, headers: headers, isLocal: isLocal);
    final settings = ref.read(appSettingsProvider);
    if (!settings.autoSelectSubtitle) return;
    await _subs.start(
      {widget.subtitleLanguage, 'en'}.toList(),
      autoSync: sync && settings.autoSyncSubtitles,
      video: () async {
        // On mobile data the check waits for the viewer's tap.
        if (!isLocal && await PlayerDevice.metered()) return null;
        return _videoForSync(settle: true);
      },
    );
  }

  ({String url, Map<String, String>? headers, bool isLocal})? _playingVideo;

  /// The playing video once its length is known. With [settle] it also lets
  /// playback buffer first, so the check never delays the picture.
  Future<PlayingVideo?> _videoForSync({bool settle = false}) async {
    final v = _playingVideo;
    if (v == null) return null;
    final since = Stopwatch()..start();
    while (!_isDisposed && v == _playingVideo) {
      final s = _currentBridge()?.state.value;
      if (s != null && s.duration > Duration.zero) {
        final ahead = s.buffered - s.position;
        final ready = !settle ||
            v.isLocal ||
            ahead > const Duration(seconds: 15) ||
            since.elapsed > const Duration(seconds: 12);
        if (ready) {
          return PlayingVideo(
            url: v.url,
            headers: v.headers,
            isLocal: v.isLocal,
            metered: !v.isLocal && await PlayerDevice.metered(),
            duration: s.duration,
          );
        }
      }
      if (since.elapsed > const Duration(seconds: 40)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return null;
  }

  Future<List<OnlineSubtitleResult>> _searchSubtitles(String language) async {
    final url = _currentStreamUrl;
    final repo = ref.read(onlineSubtitleRepositoryProvider);
    final imdbId = await repo.resolveImdbId(
      mediaId: widget.mediaId,
      mediaType: _normalizedMediaType,
      streamUrl: url,
    );
    if (imdbId == null) {
      final found = VideoName.parse(widget.sourceName ?? widget.localVideoPath ?? url ?? '');
      final tv = _isTvPlayback;
      return repo.findSubtitlesByName(
        // An opened file is named after itself; the catalogue knows better.
        PlayerScreen.isOpened(widget.mediaId)
            ? found
            : VideoName(
                title: widget.title,
                year: found.year,
                season: tv ? widget.season : null,
                episode: tv ? widget.episode : null,
              ),
        languageCode: language,
        releaseHint: url == null ? null : _currentReleaseHint(url),
      );
    }
    return repo.findSubtitles(
      imdbId: imdbId,
      mediaType: _normalizedMediaType,
      season: widget.season,
      episode: widget.episode,
      languageCode: language,
      releaseHint: url == null ? null : _currentReleaseHint(url),
    );
  }

  /// The session found, changed or timed a subtitle.
  void _onSubtitles() {
    if (_isDisposed || !mounted) return;
    final doc = _subs.document;
    if (!_isDirectLink) {
      if (identical(doc, _embedCaptions) &&
          _activeOnlineSubtitle == _subs.active?.subtitle) {
        return;
      }
      setState(() {
        _embedCaptions = doc;
        _activeOnlineSubtitle = _subs.active?.subtitle;
        _embedSubtitlesEnabled = doc.isNotEmpty;
        _embedCaptionText = '';
        _subtitleScale = 1.0;
        _subtitleScaleChecked = _subs.synced;
        _subtitleDelaySeconds = _subs.synced
            ? 0
            : SubtitlePrefs.offsetFor(widget.mediaId) ??
                  _settings.defaultSubtitleOffset;
      });
      if (doc.isNotEmpty) {
        unawaited(_webBridge?.disablePageSubtitles());
        unawaited(_disableEmbedProviderSubtitles());
      }
      _startEmbedSubtitleTimer();
      return;
    }
    if (identical(doc, _parsedCaptions)) return;
    setState(() {
      _parsedCaptions = doc;
      _activeOnlineSubtitle = _subs.active?.subtitle;
      _selectedSubtitleTrackIndex = doc.isEmpty ? -1 : -2;
      _directCaptionText = '';
      _subtitleScale = 1.0;
      // Times taken from the sound need no further guess or old correction.
      _subtitleScaleChecked = _subs.synced;
      _subtitleDelaySeconds =
          _subs.synced ? 0 : SubtitlePrefs.offsetFor(widget.mediaId) ?? _settings.defaultSubtitleOffset;
    });
    final player = _player;
    if (player != null && doc.isNotEmpty) {
      unawaited(player.setSubtitleTrack(SubtitleTrack.no()).catchError((_) {}));
    }
    _startDirectSubtitleListener();
  }

  SubtitleControls _subtitleControls() {
    if (!_isDirectLink) {
      final pageTracks = _webBridge?.subtitleTracks ?? const [];
      return SubtitleControls(
        session: _subs,
        language: widget.subtitleLanguage,
        canSearch: widget.mediaId.isNotEmpty,
        canAutoSync: _subs.hasExternalReference,
        offset: _subtitleDelaySeconds,
        onOffset: _updateSubtitleDelay,
        onOff: () {
          _subs.turnOff();
          unawaited(_webBridge?.disablePageSubtitles());
          setState(() {
            _embedSubtitlesEnabled = false;
            _embedCaptionText = '';
          });
        },
        onSelect: (c) => unawaited(_pickSubtitle(c)),
        onSync: ({required wholeFilm}) => unawaited(() async {
          final refDoc = _webReferenceSubtitles;
          if (refDoc != null) {
            await _subs.syncWithReference(refDoc);
          }
        }()),
        onFind: (language) => unawaited(_subs.find(language)),
        onAddFile: () => unawaited(_addSubtitleFile()),
        embedded: [
          for (final t in pageTracks)
            EmbeddedTrack(
              label: t.label,
              selected: t.selected && _subs.active == null,
              onSelect: () {
                _subs.turnOff();
                setState(() {
                  _embedSubtitlesEnabled = false;
                  _embedCaptionText = '';
                });
                unawaited(_webBridge?.selectSubtitleTrack(t.id));
              },
            ),
        ],
      );
    }
    final tracks = (_player?.state.tracks.subtitle ?? const <SubtitleTrack>[])
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    return SubtitleControls(
      session: _subs,
      language: widget.subtitleLanguage,
      canSearch: widget.mediaId.isNotEmpty,
      offset: _subtitleDelaySeconds,
      onOffset: _updateSubtitleDelay,
      onOff: () {
        unawaited(_player?.setSubtitleTrack(SubtitleTrack.no()));
        setState(() => _selectedSubtitleTrackIndex = -1);
        _subs.turnOff();
      },
      onSelect: (c) => unawaited(_pickSubtitle(c)),
      onSync: ({required wholeFilm}) => unawaited(() async {
        final v = await _videoForSync();
        if (v != null) await _subs.sync(v, wholeFilm: wholeFilm);
      }()),
      onFind: (language) => unawaited(_subs.find(language)),
      onAddFile: () => unawaited(_addSubtitleFile()),
      embedded: [
        for (var i = 0; i < tracks.length; i++)
          EmbeddedTrack(
            label: tracks[i].title ?? tracks[i].language ?? '${i + 1}',
            selected: _selectedSubtitleTrackIndex == i,
            onSelect: () {
              _subs.turnOff();
              unawaited(_player?.setSubtitleTrack(tracks[i]));
              setState(() => _selectedSubtitleTrackIndex = i);
            },
          ),
      ],
    );
  }

  Future<void> _pickSubtitle(SubtitleChoice choice) async {
    final ok = await _subs.select(choice);
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ref.read(appTextProvider).t('sub_file_failed'))),
        );
      }
      return;
    }
    if (!_isDirectLink) {
      final refDoc = _webReferenceSubtitles;
      if (choice.match == null &&
          _settings.autoSyncSubtitles &&
          refDoc != null &&
          identical(_subs.active, choice)) {
        await _subs.syncWithReference(refDoc, onlyActive: true);
      }
      return;
    }
    // A pick by hand is checked too, but never swapped for another file.
    if (choice.match == null &&
        _settings.autoSyncSubtitles &&
        !await PlayerDevice.metered()) {
      final v = await _videoForSync();
      if (v != null && identical(_subs.active, choice)) {
        await _subs.sync(v, onlyActive: true);
      }
    }
  }

  Future<void> _addSubtitleFile() async {
    final picked = await FilePicker.platform.pickFiles();
    final path = picked?.files.single.path;
    if (path == null || _isDisposed) return;
    final choice = SubtitleChoice(
      OnlineSubtitleResult(
        url: path,
        label: picked!.files.single.name,
        languageCode: widget.subtitleLanguage,
        format: path.split('.').last.toLowerCase(),
      ),
      SubtitleOrigin.file,
    );
    _subs.addChoices([choice]);
    await _pickSubtitle(
      _subs.choices.firstWhere((c) => c.subtitle.url == path, orElse: () => choice),
    );
  }

  /// HTTP headers a stream needs (Referer, Origin, User-Agent). Sources put
  /// them in `headers` or, for Stremio addons, `behaviorHints.proxyHeaders`.
  Map<String, String>? _headersForStream(String streamUrl) {
    final matched = _availableStreams.firstWhere(
      (s) => s['url'] == streamUrl,
      orElse: () => const {},
    );
    return streamHeadersOf(matched);
  }

  /// Release name of the playing stream (addon titles usually carry it),
  /// used to pick a subtitle cut for the same release.
  String? _currentReleaseHint(String streamUrl) {
    final matched = _availableStreams.firstWhere(
      (s) => s['url'] == streamUrl,
      orElse: () => const {},
    );
    final hints = matched['behaviorHints'];
    final parts = [
      matched['title'],
      matched['name'],
      matched['filename'],
      hints is Map ? hints['filename'] : null,
      Uri.tryParse(streamUrl)?.pathSegments.lastOrNull,
    ].whereType<Object>().map((e) => e.toString()).where((e) => e.isNotEmpty);
    final joined = parts.join(' ');
    return joined.isEmpty ? null : joined;
  }

  Future<void> _attachOnlineSubtitleToEmbed(
    String streamUrl,
    String expectedEmbedUrl,
  ) async {
    if (_isDisposed || _isDirectLink) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.autoSelectSubtitle) return;

    final repo = ref.read(onlineSubtitleRepositoryProvider);
    final imdbId = await repo.resolveImdbId(
      mediaId: widget.mediaId,
      mediaType: _normalizedMediaType,
      streamUrl: streamUrl,
    );
    if (imdbId == null || _isDisposed || _embedUrl != expectedEmbedUrl) {
      return;
    }

    final subtitle = await repo.findBestSubtitle(
      imdbId: imdbId,
      mediaType: _normalizedMediaType,
      season: widget.season,
      episode: widget.episode,
      languageCode: widget.subtitleLanguage,
    );
    if (subtitle == null || _isDisposed || _embedUrl != expectedEmbedUrl) {
      return;
    }

    try {
      final captionFile = await _loadSubtitleDocument(subtitle);
      if (_isDisposed || _embedUrl != expectedEmbedUrl) return;
      setState(() {
        _activeOnlineSubtitle = subtitle;
        _embedCaptions = captionFile;
        _subtitleScale = 1.0;
        _subtitleScaleChecked = false;
        _embedSubtitlesEnabled = true;
        _embedCaptionText = '';
      });
      await _disableEmbedProviderSubtitles();
      _startEmbedSubtitleTimer();
    } catch (e) {
      debugPrint('Embed subtitle attach failed: $e');
    }
  }

  Future<void> _disableEmbedProviderSubtitles() async {
    const script = '''
      (function() {
        function disableIn(root) {
          try {
            var doc = root.document;
            var tracks = doc.querySelectorAll('video track');
            for (var i = 0; i < tracks.length; i++) {
              try { tracks[i].track.mode = 'disabled'; } catch (e) {}
              try { tracks[i].mode = 'disabled'; } catch (e) {}
            }
          } catch (e) {}
        }
        disableIn(window);
        try {
          var frames = document.querySelectorAll('iframe');
          for (var j = 0; j < frames.length; j++) {
            try {
              if (frames[j].contentWindow) disableIn(frames[j].contentWindow);
            } catch (e) {}
          }
        } catch (e) {}
      })();
    ''';
    try {
      await _embedWebViewController?.runJavaScript(script);
    } catch (_) {}
    try {
      await _windowsEmbedController?.executeScript(script);
    } catch (_) {}
  }

  Future<SubtitleDocument> _loadSubtitleDocument(
    OnlineSubtitleResult subtitle,
  ) async {
    List<int> bytes = <int>[];
    if (subtitle.url.startsWith('http://') || subtitle.url.startsWith('https://')) {
      final response = await Dio().get<List<int>>(
        subtitle.url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      bytes = response.data ?? <int>[];
    } else {
      final path = subtitle.url.startsWith('file://')
          ? Uri.parse(subtitle.url).toFilePath()
          : subtitle.url;
      final file = File(path);
      if (await file.exists()) {
        bytes = await file.readAsBytes();
      }
    }
    return SubtitleEngine.parseBytes(bytes, format: subtitle.format);
  }

  void _startDirectSubtitleListener() {
    _directSubtitleTimer?.cancel();
    if (_parsedCaptions.isEmpty) return;
    _lastRawPositionMs = -1;
    _directSubtitleTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (_isDisposed) return;
      final sample = _directPlaybackSample();
      if (sample == null) return;
      _maybeDetectSubtitleScale(sample.duration);
      final nextText = _nativeSubtitlesEnabled
          ? _captionTextAt(sample.position)
          : '';
      if (mounted) _directCaptionText = nextText;
    });
  }

  /// Current playback position of the direct engine. Engines publish their
  /// position in steps (video_player every 500 ms), so the value is
  /// extrapolated between reports while playing.
  ({Duration position, Duration duration})? _directPlaybackSample() {
    Duration raw;
    Duration duration;
    bool playing;
    final player = _player;
    if (player != null) {
      raw = player.state.position;
      duration = player.state.duration;
      playing = player.state.playing;
      // mpv may auto-select an embedded track after load; keep it off while
      // the overlay shows the external subtitle.
      final sid = player.state.track.subtitle.id;
      if (_selectedSubtitleTrackIndex == -2 && sid != 'no' && sid != 'auto') {
        unawaited(player.setSubtitleTrack(SubtitleTrack.no()));
      }
    } else if (_vlcViewController != null &&
        _vlcViewController!.value.isInitialized) {
      final v = _vlcViewController!.value;
      raw = v.position;
      duration = v.duration;
      playing = v.isPlaying;
    } else if (_nativeController != null &&
        _nativeController!.value.isInitialized) {
      final v = _nativeController!.value;
      raw = v.position;
      duration = v.duration;
      playing = v.isPlaying;
    } else {
      return null;
    }
    final rawMs = raw.inMilliseconds;
    if (rawMs != _lastRawPositionMs || !playing) {
      _lastRawPositionMs = rawMs;
      _positionSampleClock
        ..reset()
        ..start();
    }
    var ms = rawMs;
    if (playing) {
      ms += _positionSampleClock.elapsedMilliseconds.clamp(0, 1000);
    }
    return (position: Duration(milliseconds: ms), duration: duration);
  }

  void _maybeDetectSubtitleScale(Duration duration) {
    if (_subtitleScaleChecked || duration <= Duration.zero) return;
    _subtitleScaleChecked = true;
    unawaited(_applyAutoSubtitleScale(duration));
  }

  /// Fixes subtitles made for another frame rate (e.g. 25 fps subtitle on a
  /// 23.976 fps video), which otherwise drift further apart over time.
  Future<void> _applyAutoSubtitleScale(Duration duration) async {
    var scale = 1.0;
    final subFps = _activeOnlineSubtitle?.fps;
    if (subFps != null) {
      scale = SubtitleEngine.scaleForFps(subFps, await _readVideoFps());
    }
    if (scale == 1.0) {
      final doc = _parsedCaptions.isNotEmpty ? _parsedCaptions : _embedCaptions;
      scale = SubtitleEngine.detectScaleFromDuration(doc.lastCueEnd, duration);
    }
    if (scale != 1.0 && mounted && !_isDisposed) {
      debugPrint('Subtitle frame-rate correction: x${scale.toStringAsFixed(4)}');
      setState(() => _subtitleScale = scale);
    }
  }

  Future<double?> _readVideoFps() async {
    final player = _player;
    if (player == null) return null;
    try {
      final platform = player.platform as dynamic;
      final value = await platform.getProperty('container-fps');
      return double.tryParse(value.toString());
    } catch (_) {
      return null;
    }
  }

  void _startEmbedSubtitleTimer() {
    _embedSubtitleTimer?.cancel();
    if (_embedCaptions.isEmpty) return;
    _embedSubtitleTimer = Timer.periodic(const Duration(milliseconds: 80), (
      _,
    ) {
      if (_embedSubtitleTickRunning || _isDisposed || _isDirectLink) {
        return;
      }
      _embedSubtitleTickRunning = true;
      unawaited(_updateEmbedSubtitleText());
    });
    unawaited(_updateEmbedSubtitleText());
  }

  Future<void> _updateEmbedSubtitleText() async {
    try {
      if (_embedCaptions.isEmpty || !_embedSubtitlesEnabled) {
        if (mounted) _embedCaptionText = '';
        return;
      }
      final webBridge = _webBridge;
      final Duration position;
      if (webBridge != null && webBridge.hasVideo.value) {
        position = webBridge.interpolatedPosition;
        final dur = webBridge.state.value.duration;
        if (dur > Duration.zero) _maybeDetectSubtitleScale(dur);
      } else {
        final positionMs = await _getEmbedVideoPositionMs();
        position = Duration(milliseconds: positionMs);
      }
      final nextText = _captionTextAt(position);
      if (mounted) _embedCaptionText = nextText;
    } catch (_) {
      // Position polling can fail during WebView navigations; the next tick retries.
    } finally {
      _embedSubtitleTickRunning = false;
    }
  }

  String _captionTextAt(Duration position) {
    final doc = _parsedCaptions.isNotEmpty ? _parsedCaptions : _embedCaptions;
    return doc.textAt(position, _subtitleTiming);
  }

  /// Positive [newDelay] shows subtitles later, negative earlier. Saved per
  /// title so the next episode starts with the same correction.
  void _updateSubtitleDelay(double newDelay) {
    _subtitleDelaySeconds = double.parse(
      newDelay.toStringAsFixed(2),
    ).clamp(-30.0, 30.0);
    // A nudge on top of a timed file says nothing about the next episode.
    if (!_subs.synced) {
      unawaited(SubtitlePrefs.setOffset(widget.mediaId, _subtitleDelaySeconds));
    }
    unawaited(_updateEmbedSubtitleText());
    setState(() {});
  }

  void _setSubtitleScaleOverride(double? scale) {
    setState(() {
      _subtitleScaleOverride = scale;
      if (scale == null) {
        _subtitleScaleChecked = false;
      }
    });
  }

  Widget _buildSubtitleSyncControl(StateSetter setModalState) {
    final text = ref.read(appTextProvider);
    final delayText = _subtitleDelaySeconds == 0.0
        ? (text.languageCode == 'tr' ? 'Varsayılan (0.0s)' : 'Default (0.0s)')
        : '${_subtitleDelaySeconds > 0 ? "+" : ""}${_subtitleDelaySeconds.toStringAsFixed(2)}s';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.sync_alt_rounded,
                      color: Colors.amberAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      text.languageCode == 'tr'
                          ? 'Altyazı Senkronizasyonu'
                          : 'Subtitle Sync / Offset',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _subtitleDelaySeconds == 0.0
                        ? Colors.white10
                        : Colors.amberAccent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    delayText,
                    style: TextStyle(
                      color: _subtitleDelaySeconds == 0.0
                          ? Colors.white70
                          : Colors.amberAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                _syncButton(
                  '-1.0s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds - 1.0),
                  ),
                ),
                _syncButton(
                  '-0.5s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds - 0.5),
                  ),
                ),
                _syncButton(
                  '-0.1s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds - 0.1),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(
                    Icons.restart_alt,
                    size: 14,
                    color: Colors.white70,
                  ),
                  label: Text(
                    text.t('reset'),
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  backgroundColor: Colors.white10,
                  side: BorderSide.none,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  onPressed: () =>
                      setModalState(() => _updateSubtitleDelay(0.0)),
                ),
                _syncButton(
                  '+0.1s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds + 0.1),
                  ),
                ),
                _syncButton(
                  '+0.5s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds + 0.5),
                  ),
                ),
                _syncButton(
                  '+1.0s',
                  () => setModalState(
                    () => _updateSubtitleDelay(_subtitleDelaySeconds + 1.0),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              text.languageCode == 'tr'
                  ? '− altyazıyı öne alır, + geciktirir. Bu dizi/film için kaydedilir.'
                  : '− shows subtitles earlier, + later. Saved for this title.',
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 10),
            Text(
              text.languageCode == 'tr'
                  ? 'Giderek kayıyorsa (FPS düzeltme)'
                  : 'Drifts more over time (frame rate fix)',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _scaleChip(
                  setModalState,
                  text.languageCode == 'tr'
                      ? 'Otomatik${_subtitleScale != 1.0 ? ' (x${_subtitleScale.toStringAsFixed(3)})' : ''}'
                      : 'Auto${_subtitleScale != 1.0 ? ' (x${_subtitleScale.toStringAsFixed(3)})' : ''}',
                  null,
                ),
                _scaleChip(
                  setModalState,
                  text.languageCode == 'tr' ? 'Kapalı' : 'Off',
                  1.0,
                ),
                _scaleChip(setModalState, '23.976 → 25', 23.976 / 25),
                _scaleChip(setModalState, '25 → 23.976', 25 / 23.976),
                _scaleChip(setModalState, '24 → 25', 24 / 25),
                _scaleChip(setModalState, '25 → 24', 25 / 24),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _scaleChip(StateSetter setModalState, String label, double? scale) {
    final selected = scale == null
        ? _subtitleScaleOverride == null
        : _subtitleScaleOverride != null &&
              (_subtitleScaleOverride! - scale).abs() < 0.0001;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: selected,
      onSelected: (_) => setModalState(() => _setSubtitleScaleOverride(scale)),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _syncButton(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Future<void> _seekAfterReady(Player player, int positionMs) async {
    try {
      await _seekAfterReadyInner(player, positionMs);
    } finally {
      if (_player == player) _resumePending = false;
    }
  }

  Future<void> _seekAfterReadyInner(Player player, int positionMs) async {
    for (int i = 0; i < 30; i++) {
      if (_isDisposed || _player != player) return;
      if (player.state.duration.inMilliseconds > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (_isDisposed || _player != player) return;
    try {
      await player.seek(Duration(milliseconds: positionMs));
      await player.play();
    } catch (_) {}
  }

  int _currentPlaybackPositionMs() {
    try {
      if (_player != null) return _player!.state.position.inMilliseconds;
      final native = _nativeController;
      if (native != null && native.value.isInitialized) {
        return native.value.position.inMilliseconds;
      }
      final vlc = _vlcViewController;
      if (vlc != null && vlc.value.isInitialized) {
        return vlc.value.position.inMilliseconds;
      }
    } catch (_) {}
    return 0;
  }

  /// Stops and releases the in-app engines before handing off playback.
  void _stopInAppEngines() {
    _stopAllPlayback();
    _progressAutosaveTimer?.cancel();
    final player = _player;
    final native = _nativeController;
    final vlc = _vlcViewController;
    setState(() {
      _player = null;
      _videoController = null;
      _nativeController = null;
      _vlcViewController = null;
      _directCaptionText = '';
    });
    if (player != null) unawaited(player.dispose());
    if (native != null) unawaited(native.dispose());
    if (vlc != null) unawaited(vlc.dispose());
  }

  void _stopAllPlayback() {
    _nativeInitGen++;
    _embedSubtitleTimer?.cancel();
    try {
      _player?.pause();
    } catch (_) {}
    try {
      _player?.stop();
    } catch (_) {}
    try {
      _nativeController?.pause();
    } catch (_) {}
    try {
      _vlcViewController?.pause();
      _vlcViewController?.stop();
    } catch (_) {}
    _directSubtitleTimer?.cancel();
    try {
      _webBridge?.pause();
    } catch (_) {}
    try {
      _embedWebViewController?.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
    try {
      _embedWebViewController?.runJavaScript(
        'document.querySelectorAll("video,audio").forEach(e=>{e.pause();e.src=""});',
      );
    } catch (_) {}
    try {
      _windowsEmbedController?.postWebMessage('{"action":"pause"}');
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      if (widget.localVideoPath != null &&
          widget.localVideoPath!.isNotEmpty) {
        _initializeLocalPlayback(
          widget.localVideoPath!,
          localSubtitlePath: widget.localSubtitlePath,
        );
      } else if (widget.initialStreamUrl != null &&
          widget.initialStreamUrl!.isNotEmpty) {
        _initializePlayer(
          widget.initialStreamUrl!,
          provider: widget.initialProvider,
          isDirectLink: widget.initialIsDirectLink,
        );
        if (_availableStreams.isEmpty) {
          unawaited(_backgroundFetchAvailableStreams());
        } else {
          // A dead first source used to spin forever on this path; move on
          // to the next ranked source like the in-player resolve does.
          final initial = _availableStreams
              .where((s) => s['url']?.toString() == widget.initialStreamUrl)
              .firstOrNull;
          _startDirectLinkFallbackIfNeeded(
            streams: _availableStreams,
            selectedStream: initial ??
                {
                  'url': widget.initialStreamUrl,
                  'is_direct_link': widget.initialIsDirectLink,
                },
          );
        }
      } else {
        _fetchStreamAndInitialize();
      }
    }
  }

  /// Where playback should start: the in-session position, else the saved
  /// history entry unless that episode is already watched.
  int _resumePositionMs() {
    int resumeMs = _savedPositionMs;
    if (resumeMs <= 0 && ref.read(appSettingsProvider).watchHistoryEnabled) {
      final repo = ref.read(watchHistoryRepositoryProvider);
      final history = repo.getProgress(
        widget.mediaId,
        mediaType: _normalizedMediaType,
        season: widget.season,
        episode: widget.episode,
      );
      if (history != null && history.lastPosition > 0 && !history.isWatched) {
        resumeMs = history.lastPosition;
      }
    }
    return resumeMs;
  }

  String get _externalTitle {
    if (_normalizedMediaType == 'tv') {
      final s = widget.season.toString().padLeft(2, '0');
      final e = widget.episode.toString().padLeft(2, '0');
      return '${widget.title} S${s}E$e';
    }
    return widget.title;
  }

  /// Plays [source] (stream URL or local file) in the external player. The
  /// subtitle is picked first so it opens already attached and in sync; the
  /// return panel then offers resume, next episode or in-app playback.
  Future<void> _playExternally(
    String source,
    int resumeMs, {
    String? localSubtitlePath,
  }) async {
    final target = _externalTarget;
    if (target == null || _isDisposed || !mounted) return;
    final isLocal = !source.startsWith('http://') && !source.startsWith('https://');
    setState(() {
      _isLoading = true;
      _externalResult = null;
      _loadingStatusKey = 'preparing_subtitle';
    });

    if (_parsedCaptions.isEmpty) {
      try {
        // No engine runs in the app here, so there is nothing to time against.
        if (isLocal) {
          await _startLocalSubtitles(source, localSubtitlePath, sync: false);
        } else {
          await _startSubtitles(
            source,
            headers: _headersForStream(source),
            sync: false,
          ).timeout(const Duration(seconds: 10));
        }
      } catch (e) {
        debugPrint('External subtitle prep: $e');
      }
    }
    // The overlay clock has no engine here; the SRT carries the timing.
    _directSubtitleTimer?.cancel();
    if (_isDisposed || !mounted) return;
    if (!isLocal && _currentStreamUrl != source) return;

    setState(() => _loadingStatusKey = 'opening_external_player');
    final result = await ExternalPlayerService.play(
      source: source,
      title: _externalTitle,
      packageName: target,
      headers: isLocal ? null : _headersForStream(source),
      positionMs: resumeMs,
      subtitle: _parsedCaptions.isEmpty ? null : _parsedCaptions,
      timing: _subtitleTiming,
      subtitleName: _activeOnlineSubtitle?.label ?? 'Subtitle',
    );
    if (_isDisposed || !mounted) return;

    if (!result.launched) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(ref.read(appTextProvider).t('external_player_failed')),
        ),
      );
      _forceInApp = true;
      if (isLocal) {
        await _initializeLocalPlayback(
          source,
          localSubtitlePath: localSubtitlePath,
        );
      } else {
        await _initializePlayer(
          source,
          provider: _currentMirrorName,
          isDirectLink: true,
        );
      }
      return;
    }

    await _saveExternalProgress(result);
    if (_isDisposed || !mounted) return;
    setState(() {
      _isLoading = false;
      _externalResult = result;
    });
  }

  Future<void> _saveExternalProgress(ExternalPlaybackResult result) async {
    final settings = ref.read(appSettingsProvider);
    final runtime = result.durationMs > 0
        ? result.durationMs
        : _episodeRuntimeMs();
    final position = result.completed ? runtime : result.positionMs;
    if (position <= 0 || runtime <= 0) return;
    final isWatched = result.completed ||
        position >= runtime * (settings.completionPercentage / 100.0);
    _noteCompletion(isWatched);
    _savedPositionMs = isWatched ? 0 : position;
    if (!settings.watchHistoryEnabled) return;
    try {
      await ref.read(watchHistoryRepositoryProvider).saveProgress(
        WatchHistory(
          mediaId: widget.mediaId,
          title: widget.title,
          mediaType: _normalizedMediaType,
          season: widget.season,
          episode: widget.episode,
          posterUrl: widget.posterUrl,
          backdropUrl: widget.backdropUrl,
          sourceId: widget.sourceId,
          lastPosition: position.clamp(0, runtime),
          duration: runtime,
          isWatched: isWatched,
        ),
      );
    } catch (e) {
      debugPrint('Error saving external progress: $e');
    }
  }

  bool get _externalFinished {
    final result = _externalResult;
    if (result == null) return false;
    if (result.completed) return true;
    final runtime = result.durationMs > 0 ? result.durationMs : _episodeRuntimeMs();
    if (runtime <= 0) return false;
    final threshold = ref.read(appSettingsProvider).completionPercentage / 100.0;
    return result.positionMs >= runtime * threshold;
  }

  /// Re-opens the current source after the user came back from the
  /// external player.
  Future<void> _resumeExternal() async {
    final local = widget.localVideoPath;
    if (local != null && local.isNotEmpty) {
      await _playExternally(
        local,
        _resumePositionMs(),
        localSubtitlePath: widget.localSubtitlePath,
      );
      return;
    }
    final url = _currentStreamUrl;
    if (url == null) return;
    await _playExternally(url, _resumePositionMs());
  }

  Future<void> _continueInApp() async {
    _forceInApp = true;
    setState(() => _externalResult = null);
    final local = widget.localVideoPath;
    if (local != null && local.isNotEmpty) {
      await _initializeLocalPlayback(
        local,
        localSubtitlePath: widget.localSubtitlePath,
      );
      return;
    }
    final url = _currentStreamUrl;
    if (url == null) return;
    await _initializePlayer(url, provider: _currentMirrorName, isDirectLink: true);
  }

  /// Hands the stream that is playing in-app to an external player.
  Future<void> _handOffToExternal({String? packageName}) async {
    final url = _currentStreamUrl;
    final local = widget.localVideoPath;
    final source = (local != null && local.isNotEmpty) ? local : url;
    if (source == null || !_isDirectLink) return;
    await _saveProgress();
    final position = _currentPlaybackPositionMs();
    if (position > 0) _savedPositionMs = position;
    _stopInAppEngines();
    _forceInApp = false;
    _externalOverride = packageName ?? ExternalPlayerService.askValue;
    await _playExternally(
      source,
      _resumePositionMs(),
      localSubtitlePath: widget.localSubtitlePath,
    );
  }

  Future<void> _initializeLocalPlayback(
    String filePath, {
    String? localSubtitlePath,
  }) async {
    if (_isDisposed) return;
    setState(() {
      _isDirectLink = true;
      _errorMessageKey = null;
      _errorMessageParam = null;
      _loadingStatusKey = 'loading_video';
      _isLoading = true;
      _activeOnlineSubtitle = null;
      _parsedCaptions = SubtitleDocument.empty;
      _directCaptionText = '';
    });

    final isContent = filePath.startsWith('content://');
    final file = File(filePath);
    if (!isContent && !await file.exists()) {
      setState(() {
        _errorMessageKey = 'source_not_found';
        _isLoading = false;
      });
      return;
    }

    if (_externalTarget != null && !isContent) {
      await _playExternally(
        filePath,
        _resumePositionMs(),
        localSubtitlePath: localSubtitlePath,
      );
      return;
    }

    final resumeMs = _resumePositionMs();
    final isHls = filePath.toLowerCase().endsWith('.m3u8');
    final effectiveUrl = isHls
        ? await LocalMediaServer.instance.getServedUrl(filePath)
        : filePath;

    try {
      if (_useVlcPlayer && !isContent) {
        final options = VlcPlayerOptions(
          advanced: VlcAdvancedOptions([
            VlcAdvancedOptions.networkCaching(2000),
          ]),
          subtitle: VlcSubtitleOptions([
            VlcSubtitleOptions.color(VlcSubtitleColor.white),
            VlcSubtitleOptions.fontSize(28),
          ]),
        );
        final vlcCtrl = isHls
            ? VlcPlayerController.network(
                effectiveUrl,
                autoPlay: true,
                options: options,
              )
            : VlcPlayerController.file(
                file,
                autoPlay: true,
                options: options,
              );
        setState(() {
          _vlcViewController = vlcCtrl;
          _isLoading = false;
        });
        _startProgressAutosave();
      } else if (_useNativePlayer) {
        final ctrl = isHls
            ? vp.VideoPlayerController.networkUrl(Uri.parse(effectiveUrl))
            : isContent
            ? vp.VideoPlayerController.contentUri(Uri.parse(filePath))
            : vp.VideoPlayerController.file(file);
        await ctrl.initialize();
        if (_isDisposed) {
          ctrl.dispose();
          return;
        }
        if (resumeMs > 0) await ctrl.seekTo(Duration(milliseconds: resumeMs));
        await ctrl.play();
        setState(() {
          _nativeController = ctrl;
          _isLoading = false;
        });
        _startProgressAutosave();
      } else {
        // media_kit
        final player = Player();
        _player = player;
        _videoController = VideoController(player);
        await player.open(Media(
            effectiveUrl,
            start: resumeMs > 0 ? Duration(milliseconds: resumeMs) : null,
          ), play: true);
        setState(() {
          _isLoading = false;
        });
        _startProgressAutosave();
      }

      unawaited(_startLocalSubtitles(effectiveUrl, localSubtitlePath));
    } catch (e) {
      debugPrint('Local playback init failed: $e');
      if (_useNativePlayer && _player == null) {
        debugPrint('Falling back to MediaKit for local playback...');
        try {
          final player = Player();
          _player = player;
          _videoController = VideoController(player);
          await player.open(Media(
            effectiveUrl,
            start: resumeMs > 0 ? Duration(milliseconds: resumeMs) : null,
          ), play: true);
          setState(() {
            _isLoading = false;
          });
          _startProgressAutosave();
          unawaited(_startLocalSubtitles(effectiveUrl, localSubtitlePath));
          return;
        } catch (_) {}
      }
      _reportPlayback(ok: false);
      setState(() {
        _errorMessageKey = 'video_playback_failed';
        _isLoading = false;
      });
    }
  }

  Future<void> _startLocalSubtitles(
    String url,
    String? path, {
    bool sync = true,
  }) async {
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      _subs.addChoices([
        SubtitleChoice(
          OnlineSubtitleResult(
            url: path,
            label: path.split('/').last,
            languageCode: widget.subtitleLanguage,
          ),
          SubtitleOrigin.file,
        ),
      ]);
    }
    await _startSubtitles(url, isLocal: true, sync: sync);
  }

  Future<void> _backgroundFetchAvailableStreams() async {
    try {
      final addonService = ref.read(addonServiceProvider);
      final data = await addonService.resolve(
        query: widget.title,
        tmdbId: widget.mediaId,
        contentType: _backendMediaType,
        season: widget.season,
        episode: widget.episode,
        addonId: widget.sourceId,
      );
      final streams = (data['streams'] as List<dynamic>? ?? <dynamic>[])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (!_isDisposed && mounted && streams.isNotEmpty) {
        setState(() {
          _availableStreams = streams;
        });
      }
    } catch (_) {}
  }

  /// The side the viewer asked for with the rotate button, or null while the
  /// phone decides. Turning the screen sends a "resumed" event, so the choice
  /// has to outlive [_enterFullscreenMode].
  Orientation? _chosenOrientation;

  /// The player on top. The next episode replaces the screen and starts before
  /// the old one is disposed, which must then leave the device state alone.
  static _PlayerScreenState? _onTop;

  void _enterFullscreenMode() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _applyOrientation();
  }

  void _applyOrientation() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    SystemChrome.setPreferredOrientations([
      if (_chosenOrientation != Orientation.landscape) ...const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ],
      if (_chosenOrientation != Orientation.portrait) ...const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    ]);
  }

  void _toggleOrientation() {
    _chosenOrientation =
        MediaQuery.of(context).orientation == Orientation.portrait
        ? Orientation.landscape
        : Orientation.portrait;
    _applyOrientation();
  }

  void _restoreSystemUiMode() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  void _armControlsAutoHide() {
    _overlayControlsTimer?.cancel();
    _overlayControlsTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) {
        return;
      }
      // Keep the controls up while paused or a panel is open.
      final b = _isDirectLink
          ? _bridge
          : (!_useSitePlayer && (_webBridge?.hasVideo.value ?? false)
              ? _webBridge
              : null);
      if (b != null && (_panelOpen || !b.state.value.playing)) {
        _armControlsAutoHide();
        return;
      }
      setState(() {
        _showOverlayControls = false;
      });
    });
  }

  void _toggleOverlayControls() {
    setState(() {
      _showOverlayControls = !_showOverlayControls;
    });
    if (_showOverlayControls) {
      _armControlsAutoHide();
    } else {
      _overlayControlsTimer?.cancel();
    }
  }

  int _episodeRuntimeMs() {
    final runtimeMinutes =
        widget.runtimeMinutes ?? (_normalizedMediaType == 'tv' ? 45 : 120);
    return runtimeMinutes * 60 * 1000;
  }

  /// True once the page has reported `timeupdate` for the current embed.
  bool _embedTimeupdateSeen = false;

  int get _currentEmbedPositionMs {
    if (_embedTimeupdateSeen) {
      // Last reported position plus the time played since that report.
      final sinceReport = _embedWatchStopwatch.isRunning
          ? _embedWatchStopwatch.elapsedMilliseconds.clamp(0, 3000)
          : 0;
      return _embedPositionOffsetMs + sinceReport;
    }
    if (_lastEmbedPositionMs != null && _lastEmbedPositionMs! > 0) {
      return _lastEmbedPositionMs!;
    }
    if (_embedWatchStopwatch.isRunning) {
      return _embedPositionOffsetMs + _embedWatchStopwatch.elapsedMilliseconds;
    }
    return _embedPositionOffsetMs;
  }

  Future<int> _getEmbedVideoPositionMs() async {
    if (_embedTimeupdateSeen) {
      return _currentEmbedPositionMs;
    }
    const js =
        '(function(){var v=document.querySelector("video");return v?v.currentTime:0;})()';
    try {
      final result = await _embedWebViewController
          ?.runJavaScriptReturningResult(js);
      final seconds = double.tryParse(result.toString()) ?? 0;
      if (seconds > 1) {
        final ms = (seconds * 1000).toInt();
        _lastEmbedPositionMs = ms;
        return ms;
      }
    } catch (_) {}
    try {
      if (_windowsEmbedController != null) {
        final result = await _windowsEmbedController?.executeScript(js);
        final seconds = double.tryParse(result.toString()) ?? 0;
        if (seconds > 1) {
          final ms = (seconds * 1000).toInt();
          _lastEmbedPositionMs = ms;
          return ms;
        }
      }
    } catch (_) {}
    // Cross-origin player: no position available. Use the wall clock that
    // started at the resume point instead of a frozen cached value.
    return _embedPositionOffsetMs +
        (_embedWatchStopwatch.isRunning
            ? _embedWatchStopwatch.elapsedMilliseconds
            : 0);
  }

  Future<int> _getEmbedVideoDurationMs() async {
    if (_lastEmbedDurationMs != null && _lastEmbedDurationMs! > 0) {
      return _lastEmbedDurationMs!;
    }
    const js =
        '(function(){var v=document.querySelector("video");return v?v.duration:0;})()';
    try {
      final result = await _embedWebViewController
          ?.runJavaScriptReturningResult(js);
      final seconds = double.tryParse(result.toString()) ?? 0;
      if (seconds > 1 && seconds.isFinite) {
        return _lastEmbedDurationMs = (seconds * 1000).toInt();
      }
    } catch (_) {}
    try {
      if (_windowsEmbedController != null) {
        final result = await _windowsEmbedController?.executeScript(js);
        final seconds = double.tryParse(result.toString()) ?? 0;
        if (seconds > 1 && seconds.isFinite) {
          return _lastEmbedDurationMs = (seconds * 1000).toInt();
        }
      }
    } catch (_) {}
    return _episodeRuntimeMs();
  }

  void _handleEmbedMessage(dynamic messageData) {
    try {
      final Map<dynamic, dynamic> data;
      if (messageData is String) {
        final decoded = jsonDecode(messageData);
        if (decoded is Map) {
          data = decoded;
        } else {
          return;
        }
      } else if (messageData is Map) {
        data = messageData;
      } else {
        return;
      }

      final currentTimeSec = double.tryParse(
        data['currentTime']?.toString() ?? '',
      );
      final durationSec = double.tryParse(data['duration']?.toString() ?? '');
      final paused = data['paused'] == true;

      if (currentTimeSec != null && currentTimeSec >= 0) {
        final positionMs = (currentTimeSec * 1000).toInt();
        _embedTimeupdateSeen = true;
        _lastEmbedPositionMs = positionMs;
        _embedPositionOffsetMs = positionMs;
        _embedWatchStopwatch.reset();
        if (!paused && !_isDisposed && mounted) {
          if (!_embedWatchStopwatch.isRunning) {
            _embedWatchStopwatch.start();
          }
        } else {
          if (_embedWatchStopwatch.isRunning) {
            _embedWatchStopwatch.stop();
          }
        }
      } else if (paused) {
        if (_embedWatchStopwatch.isRunning) {
          _embedWatchStopwatch.stop();
        }
      }

      if (durationSec != null && durationSec > 0) {
        _lastEmbedDurationMs = (durationSec * 1000).toInt();
      }
    } catch (e) {
      debugPrint("Error handling embed message: $e");
    }
  }

  void _skipSeconds(int seconds) {
    if (_nativeController != null && _nativeController!.value.isInitialized) {
      final pos = _nativeController!.value.position;
      final dur = _nativeController!.value.duration;
      final targetMs = (pos.inMilliseconds + (seconds * 1000)).clamp(
        0,
        dur.inMilliseconds,
      );
      _nativeController!.seekTo(Duration(milliseconds: targetMs));
    } else if (_vlcViewController != null && _vlcViewController!.value.isInitialized) {
      final pos = _vlcViewController!.value.position;
      final dur = _vlcViewController!.value.duration;
      final targetMs = (pos.inMilliseconds + (seconds * 1000)).clamp(
        0,
        dur.inMilliseconds,
      );
      _vlcViewController!.seekTo(Duration(milliseconds: targetMs));
    } else if (_player != null) {
      final pos = _player!.state.position;
      final dur = _player!.state.duration;
      final target = (pos + Duration(seconds: seconds));
      final clamped = Duration(
        milliseconds: target.inMilliseconds.clamp(0, dur.inMilliseconds),
      );
      _player!.seek(clamped);
    }
    _armControlsAutoHide();
  }

  Future<void> _initializePlayer(
    String streamUrl, {
    String? message,
    String? provider,
    bool isDirectLink = true,
  }) async {
    if (_isDisposed) return;

    // Force WebView if user explicitly selected it in settings
    if (_forceWebView) {
      isDirectLink = false;
    }

    _playingVideo = null;
    _subs.reset();
    _disposeWebBridge();
    _useSitePlayer = false;
    _connectionLost = false;
    _lastGoodMs = 0;
    final previousPlayer = _player;
    final previousWindowsController = _windowsEmbedController;
    final previousVlc = _vlcViewController;

    _currentStreamUrl = isDirectLink ? streamUrl : null;
    _currentMirrorName = provider;
    setState(() {
      _isDirectLink = isDirectLink;
      _errorMessageKey = null;
      _errorMessageParam = null;
      _embedUrl = null;
      _player = null;
      _videoController = null;
      _vlcViewController = null;
      _embedWebViewController = null;
      _windowsEmbedController = null;
      _showOverlayControls = true;
      _selectedSubtitleTrackIndex = -1;
      _activeOnlineSubtitle = null;
      _nativeSubtitlesEnabled = true;
      _embedSubtitlesEnabled = true;
      _embedCaptions = SubtitleDocument.empty;
      _embedCaptionText = '';
      _parsedCaptions = SubtitleDocument.empty;
      _directCaptionText = '';
      _subtitleScale = 1.0;
      _subtitleScaleChecked = false;
    });
    _embedSubtitleTimer?.cancel();
    _directSubtitleTimer?.cancel();
    _armControlsAutoHide();
    _directFallbackAttempt += 1;
    _progressAutosaveTimer?.cancel();
    _embedWatchStopwatch
      ..stop()
      ..reset();
    _embedPositionOffsetMs = 0;
    _directAutoplayAttempt += 1;
    final previousNative = _nativeController;
    _nativeController = null;
    _nativeInitGen++;
    if (previousNative != null) {
      unawaited(previousNative.dispose().catchError((_) {}));
    }
    if (previousVlc != null) {
      unawaited(() async {
        try {
          await previousVlc.stop();
          await previousVlc.dispose();
        } catch (_) {}
      }());
    }
    if (previousPlayer != null) {
      unawaited(previousPlayer.dispose());
    }
    if (previousWindowsController != null) {
      unawaited(previousWindowsController.dispose());
    }

    final int resumeMs = _resumePositionMs();
    _resumePending = false; // set again below by the engine that resumes

    if (isDirectLink && _externalTarget != null) {
      await _playExternally(streamUrl, resumeMs);
      return;
    }

    if (isDirectLink) {
      setState(() {
        _loadingStatusKey = 'loading_video';
      });
      if (_useVlcPlayer) {
        final vlcOptions = VlcPlayerOptions(
          advanced: VlcAdvancedOptions([
            VlcAdvancedOptions.networkCaching(2000),
          ]),
          subtitle: VlcSubtitleOptions([
            VlcSubtitleOptions.color(VlcSubtitleColor.white),
            VlcSubtitleOptions.fontSize(28),
          ]),
        );
        final vlc = VlcPlayerController.network(
          streamUrl,
          autoPlay: true,
          options: vlcOptions,
        );
        setState(() {
          _vlcViewController = vlc;
          _vlcViewKey = GlobalKey();
          _isLoading = false;
        });
        if (resumeMs > 0) {
          _resumePending = true;
          unawaited(_resumeVlcAt(vlc, resumeMs));
        }
        _startProgressAutosave();
        unawaited(_startSubtitles(streamUrl, headers: _headersForStream(streamUrl)));
      } else if (_useNativePlayer) {
        await _initNativePlayer(
          streamUrl,
          seekMs: resumeMs,
          headers: _headersForStream(streamUrl),
        );
        unawaited(_startSubtitles(streamUrl, headers: _headersForStream(streamUrl)));
      } else {
        final player = Player();
        _player = player;
        _videoController = VideoController(player);
        final headers = _headersForStream(streamUrl);
        // No Media(start:): mpv reports that start position for HLS but
        // plays from 0, so _seekAfterReady does the resume instead.
        player.open(Media(streamUrl, httpHeaders: headers), play: true);
        _ensureDirectPlaybackStarts(player);
        setState(() {
          _isLoading = false;
        });
        _startProgressAutosave();
        if (resumeMs > 0) {
          _resumePending = true;
          _seekAfterReady(player, resumeMs);
        }
        unawaited(_startSubtitles(streamUrl, headers: _headersForStream(streamUrl)));
      }
    } else {
      final localizedUrl = _applyEmbedSubtitleLanguage(streamUrl);
      final urlWithTime = _applyEmbedPlaybackParameters(localizedUrl, startAtMs: resumeMs);
      setState(() {
        _embedUrl = urlWithTime;
        _loadingStatusKey = 'preparing_in_app_player';
        _isLoading = true;
      });
      _initializeEmbedPlayer(urlWithTime, startAtMs: resumeMs);
      _startProgressAutosave();
      unawaited(_startEmbedSubtitles(urlWithTime));
    }

    if (provider != null && provider.isNotEmpty) {
      debugPrint('Playing stream from provider: $provider');
    }
    if (message != null && message.isNotEmpty) {
      debugPrint('Player message: $message');
    }
  }

  /// VLC has no start offset, so seek once it knows the duration.
  Future<void> _resumeVlcAt(VlcPlayerController vlc, int positionMs) async {
    try {
      await _resumeVlcAtInner(vlc, positionMs);
    } finally {
      if (_vlcViewController == vlc) _resumePending = false;
    }
  }

  Future<void> _resumeVlcAtInner(VlcPlayerController vlc, int positionMs) async {
    for (var i = 0; i < 40; i++) {
      if (_isDisposed || _vlcViewController != vlc) return;
      if (vlc.value.isInitialized && vlc.value.duration.inMilliseconds > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (_isDisposed || _vlcViewController != vlc) return;
    try {
      await vlc.seekTo(Duration(milliseconds: positionMs));
    } catch (_) {}
  }

  String _applyEmbedPlaybackParameters(String url, {int startAtMs = 0}) {
    if (startAtMs <= 5000) return url;

    try {
      final uri = Uri.parse(url);
      final startSeconds = (startAtMs / 1000).floor();
      final queryParams = Map<String, String>.from(uri.queryParameters);

      // Add common start time query params for popular embed players (vidsrc, videasy, cinesrc, etc.)
      queryParams['start'] = '$startSeconds';
      queryParams['time'] = '$startSeconds';
      queryParams['t'] = '$startSeconds';
      queryParams['progress'] = '$startSeconds';

      return uri.replace(
        queryParameters: queryParams,
        fragment: 't=$startSeconds',
      ).toString();
    } catch (_) {
      return url;
    }
  }

  String _applyEmbedSubtitleLanguage(String url) {
    try {
      var uri = Uri.parse(url);
      var host = uri.host.toLowerCase();
      if (!host.contains('vidsrc') && !_isStreamImdbEmbedHost(host)) {
        return url;
      }

      // streamimdb.ru/brightpathsignals are wrappers around the VidAPI/Vaplayer
      // player. Loading Vaplayer directly keeps our subtitle-language and
      // text-fix script in the same frame as the actual subtitle renderer.
      if (host.contains('streamimdb') || host.contains('brightpathsignals')) {
        uri = uri.replace(scheme: 'https', host: 'vaplayer.ru');
        host = uri.host.toLowerCase();
      }

      final lang = widget.subtitleLanguage.trim().isEmpty
          ? 'tr'
          : widget.subtitleLanguage.trim().toLowerCase();

      final updatedParams = Map<String, String>.from(uri.queryParameters);
      if (host.contains('vidsrc')) {
        updatedParams['ds_lang'] = lang;
      } else if (_isStreamImdbEmbedHost(host)) {
        final osLang = _streamImdbSubtitleLanguage;
        updatedParams['osLang'] = osLang;
        updatedParams['lang'] = osLang;
        updatedParams['ds_lang'] = osLang;
        updatedParams['langOrder'] = osLang == 'eng' ? 'eng' : '$osLang,eng';
      }
      return uri.replace(queryParameters: updatedParams).toString();
    } catch (_) {
      return url;
    }
  }

  String get _normalizedSubtitleLanguage {
    final raw = widget.subtitleLanguage.trim().toLowerCase();
    return raw.isEmpty ? 'tr' : raw;
  }

  bool _isStreamImdbEmbedHost(String host) {
    final normalized = host.toLowerCase();
    return normalized.contains('streamimdb') ||
        normalized.contains('vaplayer') ||
        normalized.contains('brightpathsignals');
  }

  String get _streamImdbSubtitleLanguage {
    const openSubtitlesLanguageCodes = <String, String>{
      'tr': 'tur',
      'en': 'eng',
      'es': 'spa',
      'de': 'ger',
      'fr': 'fre',
      'it': 'ita',
      'pt': 'por',
      'ru': 'rus',
      'ar': 'ara',
    };
    return openSubtitlesLanguageCodes[_normalizedSubtitleLanguage] ??
        _normalizedSubtitleLanguage;
  }

  String _buildStreamImdbSubtitleBootstrapScript([int startAtMs = 0]) {
    final osLang = jsonEncode(_streamImdbSubtitleLanguage);
    final lang2 = jsonEncode(_normalizedSubtitleLanguage);
    return '''
      (function() {
        var osLang = $osLang;
        var lang2 = $lang2;
        var startAtMs = $startAtMs;

        function applySubtitleLanguage() {
          try { localStorage.setItem('subtitleLang', osLang); } catch (e) {}
          try { localStorage.setItem('lastSubLang', lang2); } catch (e) {}
          try {
            var frame = document.getElementById('pf') || document.querySelector('iframe');
            if (frame && frame.contentWindow) {
              frame.contentWindow.postMessage({
                type: 'STORAGE_INIT',
                data: { subtitleLang: osLang, lastSubLang: lang2 }
              }, '*');
            }
          } catch (e) {}
        }
        applySubtitleLanguage();
        setTimeout(applySubtitleLanguage, 300);
        setTimeout(applySubtitleLanguage, 1200);

        function fixTurkishMojibake(text) {
          if (!text || typeof text !== 'string') return text;
          var map = {
            '\\u00d0': '\\u011e', '\\u00f0': '\\u011f',
            '\\u00dd': '\\u0130', '\\u00fd': '\\u0131',
            '\\u00de': '\\u015e', '\\u00fe': '\\u015f',
            '\\u00c3\\u00a7': '\\u00e7', '\\u00c3\\u0087': '\\u00c7',
            '\\u00c3\\u00b6': '\\u00f6', '\\u00c3\\u0096': '\\u00d6',
            '\\u00c3\\u00bc': '\\u00fc', '\\u00c3\\u009c': '\\u00dc',
            '\\u00c4\\u009f': '\\u011f', '\\u00c4\\u009e': '\\u011e',
            '\\u00c4\\u00b1': '\\u0131', '\\u00c4\\u00b0': '\\u0130',
            '\\u00c5\\u009f': '\\u015f', '\\u00c5\\u009e': '\\u015e'
          };
          return text.replace(/\\u00c3[\\u0080-\\u00bf]|\\u00c4[\\u0080-\\u00bf]|\\u00c5[\\u0080-\\u00bf]|[\\u00d0\\u00f0\\u00dd\\u00fd\\u00de\\u00fe]/g, function(match) {
            return map[match] || match;
          });
        }

        function fixTextTracks(win) {
          try {
            var doc = win.document;
            var videos = doc.querySelectorAll('video');
            videos.forEach(function(video) {
              try {
                var tracks = video.textTracks || [];
                for (var i = 0; i < tracks.length; i++) {
                  var track = tracks[i];
                  if (!track.__streamAppBound) {
                    track.__streamAppBound = true;
                    track.addEventListener('cuechange', function() {
                      var active = track.activeCues;
                      if (!active) return;
                      for (var k = 0; k < active.length; k++) {
                        var c = active[k];
                        if (c && c.text) {
                          var f = fixTurkishMojibake(c.text);
                          if (f !== c.text) c.text = f;
                        }
                      }
                    });
                  }
                  var cues = track.cues;
                  if (cues) {
                    for (var j = 0; j < cues.length; j++) {
                      var cue = cues[j];
                      if (cue && cue.text) {
                        var fixed = fixTurkishMojibake(cue.text);
                        if (fixed !== cue.text) cue.text = fixed;
                      }
                    }
                  }
                }
              } catch (e) {}
            });
          } catch (e) {}
        }

        function trackVideo(win) {
          try {
            var videos = win.document.querySelectorAll('video');
            videos.forEach(function(video) {
              if (video.__streamAppTracked) return;
              video.__streamAppTracked = true;

              if (startAtMs > 0 && !win.top.__streamAppSeeked) {
                win.top.__streamAppSeeked = true;
                if (video.readyState >= 1) {
                  video.currentTime = startAtMs / 1000.0;
                } else {
                  video.addEventListener('loadedmetadata', function() {
                    video.currentTime = startAtMs / 1000.0;
                  }, { once: true });
                }
              }

              function reportState() {
                var msg = {
                  currentTime: video.currentTime,
                  duration: video.duration,
                  paused: video.paused
                };
                if (win.top.StreamAppChannel && win.top.StreamAppChannel.postMessage) {
                  win.top.StreamAppChannel.postMessage(JSON.stringify(msg));
                }
                if (win.top.chrome && win.top.chrome.webview && win.top.chrome.webview.postMessage) {
                  win.top.chrome.webview.postMessage(msg);
                }
              }

              video.addEventListener('play', reportState);
              video.addEventListener('playing', reportState);
              video.addEventListener('pause', reportState);
              video.addEventListener('timeupdate', reportState);
              video.addEventListener('durationchange', reportState);
              video.addEventListener('ended', reportState);

              reportState();
            });
          } catch (e) {}
        }

        function runCycle() {
          trackVideo(window);
          fixTextTracks(window);
          try {
            document.querySelectorAll('iframe').forEach(function(frame) {
              try {
                if (frame.contentWindow) {
                  trackVideo(frame.contentWindow);
                  fixTextTracks(frame.contentWindow);
                }
              } catch (e) {}
            });
          } catch (e) {}
        }

        runCycle();
        setInterval(runCycle, 1500);
      })();
    ''';
  }

  Future<void> _syncEmbedSubtitleLanguage(
    Uri entryUri, {
    WebViewController? webController,
    windows_webview.WebviewController? windowsController,
  }) async {
    if (!_isStreamImdbEmbedHost(entryUri.host)) {
      return;
    }
    final script = _buildStreamImdbSubtitleBootstrapScript();
    try {
      await (webController ?? _embedWebViewController)?.runJavaScript(script);
    } catch (_) {}
    try {
      await (windowsController ?? _windowsEmbedController)?.executeScript(
        script,
      );
    } catch (_) {}
  }

  String _buildUniversalEmbedTrackingScript([int startAtMs = 0]) {
    final seekSec = startAtMs > 0 ? (startAtMs / 1000.0) : 0.0;
    return '''
      (function() {
        var seekTargetSec = $seekSec;
        var hasSeeked = false;

        function sendSeekToWindow(w) {
          if (seekTargetSec <= 0 || !w) return;
          try {
            var msgObj = { type: 'SEEK', time: seekTargetSec, currentTime: seekTargetSec, action: 'seek', seconds: seekTargetSec };
            w.postMessage(JSON.stringify(msgObj), '*');
            w.postMessage(msgObj, '*');
            w.postMessage({ event: 'command', func: 'seekTo', args: [seekTargetSec, true] }, '*');
            w.postMessage({ event: 'seek', value: seekTargetSec }, '*');
          } catch(e) {}
        }

        function trySeekVideo(v) {
          if (seekTargetSec <= 0 || hasSeeked) return;
          try {
            if (v.readyState >= 1) {
              if (Math.abs(v.currentTime - seekTargetSec) > 2) {
                v.currentTime = seekTargetSec;
                hasSeeked = true;
              }
            } else {
              v.addEventListener('loadedmetadata', function() {
                if (!hasSeeked) {
                  v.currentTime = seekTargetSec;
                  hasSeeked = true;
                }
              }, { once: true });
            }
          } catch(e) {}
        }

        function postState(v) {
          try {
            var payload = {
              currentTime: v.currentTime,
              duration: v.duration || 0,
              paused: v.paused
            };
            if (window.top.StreamAppChannel && window.top.StreamAppChannel.postMessage) {
              window.top.StreamAppChannel.postMessage(JSON.stringify(payload));
            }
            if (window.top.chrome && window.top.chrome.webview && window.top.chrome.webview.postMessage) {
              window.top.chrome.webview.postMessage(payload);
            }
          } catch(e) {}
        }

        function attach(v) {
          if (!v || v.__streamAppAttached) return;
          v.__streamAppAttached = true;
          trySeekVideo(v);

          v.addEventListener('play', function() { postState(v); });
          v.addEventListener('playing', function() { postState(v); });
          v.addEventListener('pause', function() { postState(v); });
          v.addEventListener('timeupdate', function() { postState(v); });
          v.addEventListener('durationchange', function() { postState(v); });
          v.addEventListener('seeked', function() { postState(v); });
          v.addEventListener('ended', function() { postState(v); });

          postState(v);
        }

        function scanVideos() {
          try {
            document.querySelectorAll('video').forEach(attach);
            document.querySelectorAll('iframe').forEach(function(f) {
              try {
                if (seekTargetSec > 0 && !hasSeeked && f.contentWindow) {
                  sendSeekToWindow(f.contentWindow);
                }
                if (f.contentWindow && f.contentWindow.document) {
                  f.contentWindow.document.querySelectorAll('video').forEach(attach);
                }
              } catch(e) {}
            });
          } catch(e) {}
        }

        scanVideos();
        var timer = setInterval(scanVideos, 1000);
        setTimeout(function() {
          clearInterval(timer);
          setInterval(scanVideos, 3000);
        }, 15000);
      })();
    ''';
  }

  Future<void> _injectUniversalEmbedTrackingScript(
    WebViewController controller,
    int startAtMs,
  ) async {
    try {
      await controller.runJavaScript(_buildUniversalEmbedTrackingScript(startAtMs));
    } catch (_) {}
  }

  Future<void> _startEmbedSubtitles(String expectedEmbedUrl) async {
    if (_isDisposed || _isDirectLink || _embedUrl != expectedEmbedUrl) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.autoSelectSubtitle) return;
    await _subs.start(
      {widget.subtitleLanguage, 'en'}.toList(),
      autoSync: settings.autoSyncSubtitles,
      video: () async => null,
    );
  }

  static void _ensureAndroidBridgeHandler() {
    if (_androidChannelHooked) return;
    _androidChannelHooked = true;
    _androidWebViewChannel.setMethodCallHandler((call) async {
      if (call.method != 'onPlayerMessage') return;
      final args = call.arguments;
      if (args is! Map) return;
      final id = (args['webViewIdentifier'] as num?)?.toInt();
      final payload = args['payload']?.toString();
      if (id == null || payload == null) return;
      _androidBridgeListeners[id]?.call(payload);
    });
  }

  Future<String> _loadEmbedBridgeScript(int startAtMs) async {
    _embedBridgeScriptTemplate ??= await rootBundle.loadString(
      'assets/player/embed_bridge.js',
    );
    final startSec = startAtMs > 0 ? (startAtMs / 1000.0).toStringAsFixed(2) : '0';
    return _embedBridgeScriptTemplate!.replaceAll('__START_AT_SEC__', startSec);
  }

  void _disposeWebBridge() {
    final oldId = _androidWebViewId;
    _androidWebViewId = null;
    if (oldId != null) {
      _androidBridgeListeners.remove(oldId);
      unawaited(
        _androidWebViewChannel
            .invokeMethod<bool>('detachWebViewPlayer', {'webViewIdentifier': oldId})
            .catchError((_) => false),
      );
    }
    final old = _webBridge;
    _webBridge = null;
    _webReferenceSubtitles = null;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          old.dispose();
        } catch (_) {}
      });
    }
  }

  WebViewPlaybackBridge _createWebBridge({
    WebViewController? webController,
    windows_webview.WebviewController? windowsController,
  }) {
    _disposeWebBridge();
    _useSitePlayer = false;
    var wasPlaying = false;
    late final WebViewPlaybackBridge bridge;
    bridge = WebViewPlaybackBridge(
      sendCommand: (cmd, {bool broadcast = false}) async {
        final encoded = jsonEncode(cmd);
        final id = _androidWebViewId;
        if (defaultTargetPlatform == TargetPlatform.android && id != null) {
          try {
            final ok = await _androidWebViewChannel.invokeMethod<bool>(
              'sendWebViewCommand',
              <String, Object?>{
                'webViewIdentifier': id,
                'command': encoded,
                'broadcast': broadcast,
              },
            );
            if (ok == true) return;
          } catch (_) {}
        }
        final js =
            'window.__streamAppHandleCommand && window.__streamAppHandleCommand(${jsonEncode(encoded)});';
        try {
          await (webController ?? _embedWebViewController)?.runJavaScript(js);
        } catch (_) {}
        try {
          await (windowsController ?? _windowsEmbedController)?.executeScript(js);
        } catch (_) {}
      },
      onReferenceSubtitles: (refDoc) {
        if (_isDisposed || !identical(_webBridge, bridge)) return;
        _webReferenceSubtitles = refDoc;
        if (_settings.autoSyncSubtitles) {
          unawaited(_subs.syncWithReference(refDoc));
        }
      },
      onStateReported: (pos, dur, playing) {
        if (_isDisposed || !identical(_webBridge, bridge)) return;
        _embedTimeupdateSeen = true;
        _lastEmbedPositionMs = pos.inMilliseconds;
        _embedPositionOffsetMs = pos.inMilliseconds;
        if (dur > Duration.zero) {
          _lastEmbedDurationMs = dur.inMilliseconds;
        }
        _embedWatchStopwatch.reset();
        if (playing) {
          _embedWatchStopwatch.start();
        } else {
          _embedWatchStopwatch.stop();
        }
        if (wasPlaying && !playing) {
          unawaited(_saveProgress());
        }
        wasPlaying = playing;
      },
    );
    bridge.hasVideo.addListener(() {
      if (_isDisposed || !mounted || !identical(_webBridge, bridge)) return;
      if (bridge.hasVideo.value) {
        unawaited(bridge.setFit(_videoFit));
        if (_embedCaptions.isNotEmpty && _embedSubtitlesEnabled) {
          unawaited(bridge.disablePageSubtitles());
        }
        final prefH = _settings.preferredHeight;
        if (prefH != null) {
          unawaited(_applyPreferredQuality(bridge, prefH));
        }
      }
      setState(() {});
    });
    bridge.tracksChanged.addListener(() {
      if (_isDisposed || !mounted || !identical(_webBridge, bridge)) return;
      setState(() {});
    });
    _webBridge = bridge;
    return bridge;
  }

  Future<void> _initializeEmbedPlayer(String url, {int startAtMs = 0}) async {
    const userAgent =
        'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

    try {
      final uri = Uri.parse(url);
      _trustedEmbedHosts = _buildTrustedEmbedHosts(uri);

      // Reset embed tracking variables
      _lastEmbedPositionMs = startAtMs > 0 ? startAtMs : null;
      _lastEmbedDurationMs = null;
      _embedTimeupdateSeen = false;

      if (startAtMs <= 0 && ref.read(appSettingsProvider).watchHistoryEnabled) {
        final repo = ref.read(watchHistoryRepositoryProvider);
        final history = repo.getProgress(
          widget.mediaId,
          mediaType: _normalizedMediaType,
          season: widget.season,
          episode: widget.episode,
        );
        if (history != null && history.lastPosition > 0 && !history.isWatched) {
          startAtMs = history.lastPosition;
        }
      }
      _embedPositionOffsetMs = startAtMs;
      _embedWatchStopwatch.reset();
      _embedWatchStopwatch.start();

      final bridgeScript = await _loadEmbedBridgeScript(startAtMs);

      if (defaultTargetPlatform == TargetPlatform.windows) {
        final controller = windows_webview.WebviewController();
        await controller.initialize();
        await controller.setPopupWindowPolicy(
          windows_webview.WebviewPopupWindowPolicy.deny,
        );
        final bridge = _createWebBridge(windowsController: controller);
        await _addWindowsDocumentStartScript(
          uri,
          controller,
          startAtMs,
          bridgeScript: bridgeScript,
        );

        controller.webMessage.listen((dynamic message) {
          if (!bridge.handleMessage(message)) {
            _handleEmbedMessage(message);
          }
        });

        await controller.loadUrl(uri.toString());
        await _syncEmbedSubtitleLanguage(uri, windowsController: controller);

        if (_isDisposed || !mounted) {
          await controller.dispose();
          return;
        }

        setState(() {
          _windowsEmbedController = controller;
          _isLoading = false;
        });
        if (!_embedWatchStopwatch.isRunning) {
          _embedWatchStopwatch.start();
        }
        return;
      }

      final attemptId = ++_embedLoadAttempt;
      final controller = WebViewController();
      final bridge = _createWebBridge(webController: controller);
      var androidDocStartActive = false;

      final platformController = controller.platform;
      if (platformController is AndroidWebViewController) {
        await platformController.setMediaPlaybackRequiresUserGesture(false);
      }

      controller
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.black)
        ..setUserAgent(userAgent)
        ..addJavaScriptChannel(
          'StreamAppChannel',
          onMessageReceived: (JavaScriptMessage message) {
            if (!bridge.handleMessage(message.message)) {
              _handleEmbedMessage(message.message);
            }
          },
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (_) {
              if (_isDisposed || !mounted || attemptId != _embedLoadAttempt) {
                return;
              }
              unawaited(
                _syncEmbedSubtitleLanguage(uri, webController: controller),
              );
              setState(() {
                _loadingStatusKey = 'loading_embed_source';
              });
            },
            onProgress: (progress) {
              // Show the page once it is mostly there instead of waiting
              // for every ad and tracker to finish.
              if (progress < 70 ||
                  _isDisposed ||
                  !mounted ||
                  attemptId != _embedLoadAttempt ||
                  !_isLoading) {
                return;
              }
              if (!_embedWatchStopwatch.isRunning) {
                _embedWatchStopwatch.start();
              }
              setState(() => _isLoading = false);
            },
            onPageFinished: (_) {
              if (_isDisposed || !mounted || attemptId != _embedLoadAttempt) {
                return;
              }
              unawaited(_injectEmbedAntiPopupScript(controller));
              if (!androidDocStartActive) {
                unawaited(controller.runJavaScript(bridgeScript).catchError((_) {}));
              }
              unawaited(_injectUniversalEmbedTrackingScript(controller, startAtMs));
              unawaited(
                _syncEmbedSubtitleLanguage(uri, webController: controller),
              );
              if (!_embedWatchStopwatch.isRunning) {
                _embedWatchStopwatch.start();
              }
              if (_isLoading) {
                setState(() {
                  _isLoading = false;
                });
              }
            },
            onNavigationRequest: (NavigationRequest request) {
              if (_isAllowedNavigation(request.url)) {
                return NavigationDecision.navigate;
              }
              return NavigationDecision.prevent;
            },
            onWebResourceError: (WebResourceError error) {
              final isMainFrame = error.isForMainFrame ?? true;
              if (_isDisposed ||
                  !mounted ||
                  attemptId != _embedLoadAttempt ||
                  !isMainFrame) {
                return;
              }
              setState(() {
                _errorMessageKey = 'page_load_failed_with';
                _errorMessageParam = error.description;
                _isLoading = false;
              });
            },
          ),
        );

      _startEmbedTimeoutGuard(attemptId);
      androidDocStartActive = await _attachAndroidWebViewBridge(
        controller,
        bridge,
        bridgeScript,
      );
      await _addAndroidDocumentStartScript(uri, controller, startAtMs);
      await controller.loadRequest(uri);

      if (_isDisposed || !mounted) {
        return;
      }

      setState(() {
        _embedWebViewController = controller;
      });
    } catch (e) {
      if (_isDisposed || !mounted) return;
      setState(() {
        _errorMessageKey = 'in_app_player_failed_with';
        _errorMessageParam = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<bool> _attachAndroidWebViewBridge(
    WebViewController controller,
    WebViewPlaybackBridge bridge,
    String bridgeScript,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final platformController = controller.platform;
    if (platformController is! AndroidWebViewController) return false;
    final id = platformController.webViewIdentifier;
    _androidWebViewId = id;
    _ensureAndroidBridgeHandler();
    _androidBridgeListeners[id] = (payload) {
      if (!_isDisposed && identical(_webBridge, bridge)) {
        bridge.handleMessage(payload);
      }
    };
    try {
      final res = await _androidWebViewChannel.invokeMethod<dynamic>(
        'attachWebViewPlayer',
        <String, Object?>{
          'webViewIdentifier': id,
          'script': bridgeScript,
        },
      );
      if (res is Map) {
        return res['docStart'] == true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _addWindowsDocumentStartScript(
    Uri entryUri,
    windows_webview.WebviewController controller,
    int startAtMs, {
    String? bridgeScript,
  }) async {
    try {
      // Inject anti-popup and overlay click bypass script for Windows WebViews
      await controller.addScriptToExecuteOnDocumentCreated(
        _getAntiPopupScript(),
      );
      if (bridgeScript != null) {
        await controller.addScriptToExecuteOnDocumentCreated(bridgeScript);
      }
      await controller.addScriptToExecuteOnDocumentCreated(
        _buildUniversalEmbedTrackingScript(startAtMs),
      );

      if (_isStreamImdbEmbedHost(entryUri.host)) {
        await controller.addScriptToExecuteOnDocumentCreated(
          _buildStreamImdbSubtitleBootstrapScript(startAtMs),
        );
      }
    } catch (_) {}
  }

  Future<void> _addAndroidDocumentStartScript(
    Uri entryUri,
    WebViewController controller,
    int startAtMs,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android ||
        !_isStreamImdbEmbedHost(entryUri.host)) {
      return;
    }

    try {
      final platformController = controller.platform;
      if (platformController is! AndroidWebViewController) {
        return;
      }

      await _androidWebViewChannel
          .invokeMethod<bool>('addDocumentStartScript', <String, Object?>{
            'webViewIdentifier': platformController.webViewIdentifier,
            'script': _buildStreamImdbSubtitleBootstrapScript(startAtMs),
          });
    } catch (_) {}
  }

  bool _isAllowedNavigation(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return false;
    }

    final scheme = uri.scheme.toLowerCase();
    if (!(scheme == 'http' ||
        scheme == 'https' ||
        scheme == 'about' ||
        scheme == 'data' ||
        scheme == 'blob')) {
      return false;
    }

    if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
      return true;
    }

    if (_hasBlockedAdPattern(url)) {
      return false;
    }

    // On mobile embed pages, keep ad domains blocked but allow plausible
    // playback hosts so player startup does not get stuck.
    if (defaultTargetPlatform != TargetPlatform.windows && !_isDirectLink) {
      if (_isTrustedEmbedHost(uri.host) || _looksLikePlaybackUri(uri)) {
        return true;
      }
      debugPrint('Blocked embed navigation: $url');
      return false;
    }

    return true;
  }

  Set<String> _buildTrustedEmbedHosts(Uri entryUri) {
    final host = entryUri.host.toLowerCase();
    final hosts = <String>{
      if (host.isNotEmpty) host,
      'vidsrc.net',
      'vidsrc.xyz',
      'vidsrc.me',
      'vidsrc.pm',
      'vidsrc.icu',
      'vidsrc.in',
      'vidsrc.ink',
      'vidsrc.to',
      'vidsrc.dev',
      'vaplayer.ru',
      'brightpathsignals.com',
      'streamimdb.ru',
      'vidplay.site',
      'vidplay.online',
      'mcloud.to',
      'rabbitstream.net',
      'megacloud.tv',
      'googlevideo.com',
      'gstatic.com',
      'cloudflare.com',
      'akamaized.net',
      'jwplayer.com',
      'cinesrc.st',
      'vidup.to',
      'vidnest.fun',
      'cinemaos.tech',
      'zxcstream.xyz',
      'peachify.top',
      'vidsync.xyz',
      'primesrc.me',
      'vidfast.pro',
      'airflix1.com',
      'vidking.net',
      'play.xpass.top',
      'moviesapi.to',
      'vidcore.net',
      'player.videasy.net',
      'videasy.net',
      'vidrock.ru',
      'vsembed.ru',
      'vidzen.fun',
      'vidbox.cx',
      'vidbox.to',
    };
    return hosts;
  }

  bool _isTrustedEmbedHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    for (final trusted in _trustedEmbedHosts) {
      if (normalized == trusted || normalized.endsWith('.$trusted')) {
        return true;
      }
    }
    return false;
  }

  bool _hasBlockedAdPattern(String url) {
    final lower = url.toLowerCase();
    const blockedFragments = <String>[
      'doubleclick',
      'googlesyndication',
      'googletagmanager',
      'popads',
      'popcash',
      'adservice',
      '/ads?',
      '&ads=',
      '?ads=',
      'utm_campaign=',
      'onclick=',
      'redirect=',
    ];
    for (final fragment in blockedFragments) {
      if (lower.contains(fragment)) {
        return true;
      }
    }
    return false;
  }

  bool _looksLikePlaybackUri(Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    const mediaExtensions = <String>[
      '.m3u8',
      '.mpd',
      '.ts',
      '.m4s',
      '.mp4',
      '.webm',
      '.vtt',
      '.srt',
    ];
    for (final ext in mediaExtensions) {
      if (path.endsWith(ext)) {
        return true;
      }
    }

    const mediaHostHints = <String>[
      'video',
      'stream',
      'cdn',
      'cloud',
      'hls',
      'embed',
      'player',
      'play',
      'vid',
    ];
    for (final hint in mediaHostHints) {
      if (host.contains(hint)) {
        return true;
      }
    }

    return false;
  }

  String _getAntiPopupScript() {
    return '''
      (function() {
        window.open = function() { return null; };
        
        var anchors = document.querySelectorAll('a[target="_blank"]');
        anchors.forEach(function(a) { a.removeAttribute('target'); });
        
        document.addEventListener('click', function(evt) {
          var node = evt.target;
          while (node && node.tagName !== 'A') {
            node = node.parentElement;
          }
          if (!node || !node.href) { return; }
          var href = node.href.toLowerCase();
          if (node.target === '_blank' || (href.indexOf('http') === 0 && href.indexOf(window.location.host) === -1)) {
            if (href.indexOf('cinesrc') === -1 &&
                href.indexOf('vidup') === -1 &&
                href.indexOf('vidnest') === -1 &&
                href.indexOf('videasy') === -1 &&
                href.indexOf('primesrc') === -1 &&
                href.indexOf('peachify') === -1 &&
                href.indexOf('vidfast') === -1 &&
                href.indexOf('vidsrc') === -1 &&
                href.indexOf('vidking') === -1 &&
                href.indexOf('zxcstream') === -1 &&
                href.indexOf('cinemaos') === -1) {
              evt.preventDefault();
              evt.stopPropagation();
              // Ad links are often invisible layers over the whole player.
              // Blocking the click alone left the layer in place, so no tap
              // ever reached the player. Hide it and pass the tap through.
              try {
                node.style.setProperty('pointer-events', 'none', 'important');
                node.style.setProperty('display', 'none', 'important');
                var under = document.elementFromPoint(evt.clientX, evt.clientY);
                if (under && under !== node) { under.click(); }
              } catch (e) {}
            }
          }
        }, true);

        // Remove only known pure ad elements
        setInterval(function() {
          var adClasses = ['banner', 'ads', 'popunder', 'clickforce', 'mgid', 'exoclick', 'ad-container', 'ad_container'];
          adClasses.forEach(function(cls) {
            var elements = document.querySelectorAll('.' + cls + ', [id*="' + cls + '"]');
            elements.forEach(function(el) {
              if (el && el.tagName !== 'VIDEO' && el.tagName !== 'IFRAME') {
                el.remove();
              }
            });
          });
        }, 1000);
      })();
    ''';
  }

  Future<void> _injectEmbedAntiPopupScript(WebViewController controller) async {
    try {
      await controller.runJavaScript(_getAntiPopupScript());
    } catch (_) {
      // Non-fatal; keep playback going.
    }
  }

  void _startEmbedTimeoutGuard(int attemptId) {
    Future<void>.delayed(const Duration(seconds: 20), () {
      if (_isDisposed || !mounted || attemptId != _embedLoadAttempt) {
        return;
      }
      if (_isLoading && _errorMessageKey == null) {
        setState(() {
          _errorMessageKey = 'embed_player_failed_to_open';
          _errorMessageParam = null;
          _isLoading = false;
        });
      }
    });
  }

  Map<String, dynamic>? _selectPreferredStream(
    List<Map<String, dynamic>> streams,
  ) {
    if (streams.isEmpty) {
      return null;
    }

    final settings = ref.read(appSettingsProvider);
    final preferredMirror = settings.preferredMirror.trim().toLowerCase();
    for (final stream in streams) {
      if (streamMatchesMirror(stream, preferredMirror)) return stream;
    }

    final preferredSourceId = settings.preferredSourceId.trim();
    if (preferredSourceId.isNotEmpty) {
      for (final stream in streams) {
        if (stream['addon_id']?.toString() == preferredSourceId) {
          return stream;
        }
      }
    }

    final sorted = List<Map<String, dynamic>>.from(streams)
      ..sort((a, b) {
        final directCompare = (b['is_direct_link'] == true ? 1 : 0).compareTo(
          a['is_direct_link'] == true ? 1 : 0,
        );
        if (directCompare != 0) return directCompare;
        return _streamProviderScore(a).compareTo(_streamProviderScore(b));
      });

    return sorted.firstWhere(
      (stream) => stream['url']?.toString().isNotEmpty ?? false,
      orElse: () => sorted.first,
    );
  }

  int _streamProviderScore(Map<String, dynamic> stream) {
    if (!widget.preferAnimeSources) {
      return 0;
    }
    final addonId = stream['addon_id']?.toString().toLowerCase() ?? '';
    final provider = stream['provider']?.toString().toLowerCase() ?? '';
    if (addonId.contains('openani') || provider.contains('openanime')) {
      return 0;
    }
    if (provider.contains('vidsrc anime') ||
        provider.contains('2embed anime') ||
        provider.contains('multiembed anime') ||
        provider.contains('smashystream anime')) {
      return 1;
    }
    if (addonId.contains('anime') || provider.contains('anime')) {
      return 2;
    }
    if (addonId.contains('autoembed') || provider.contains('autoembed')) {
      return 3;
    }
    if (addonId.contains('streamimdb') || provider.contains('streamimdb')) {
      return 4;
    }
    if (addonId.contains('vidsrccc') || provider.contains('vidsrc.cc')) {
      return 5;
    }
    if (addonId.contains('vidsrc') || provider.contains('vidsrc')) return 6;
    if (addonId.contains('videasy') || provider.contains('videasy')) return 7;
    if (addonId.contains('embedsu') || provider.contains('embedsu')) return 8;
    return 10;
  }

  void _startProgressAutosave() {
    _progressAutosaveTimer?.cancel();
    _progressAutosaveTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_saveProgress());
      _checkEpisodeCompletion();
      _trackPlaybackHealth();
    });
  }

  String? _currentAddonId;
  bool _completionCounted = false;

  /// Counts a finished title once per player session for the review prompt.
  void _noteCompletion(bool isWatched) {
    if (!isWatched || _completionCounted) return;
    _completionCounted = true;
    unawaited(AppBaseline.recordCompletion(ref));
  }
  String? _reportedStreamUrl;
  bool _nextEpisodePrefetched = false;

  /// Tells the source ranking whether the current addon's stream played.
  void _reportPlayback({required bool ok}) {
    final url = _currentStreamUrl;
    if (url == null || url == _reportedStreamUrl) return;
    _reportedStreamUrl = url;
    try {
      ref.read(addonServiceProvider).reportPlayback(
            _currentAddonId ?? widget.sourceId,
            ok: ok,
          );
    } catch (_) {}
  }

  int _currentDurationMs() {
    try {
      if (_player != null) return _player!.state.duration.inMilliseconds;
      final native = _nativeController;
      if (native != null && native.value.isInitialized) {
        return native.value.duration.inMilliseconds;
      }
      final vlc = _vlcViewController;
      if (vlc != null && vlc.value.isInitialized) {
        return vlc.value.duration.inMilliseconds;
      }
    } catch (_) {}
    return 0;
  }

  /// Marks the source as working after 10 s of playback, and past 80 %
  /// starts resolving the next episode so it opens without a wait.
  void _trackPlaybackHealth() {
    if (!_isDirectLink) return;
    final position = _currentPlaybackPositionMs();
    if (position > 10000) _reportPlayback(ok: true);

    if (_nextEpisodePrefetched || !_isTvPlayback) return;
    final duration = _currentDurationMs();
    if (duration <= 0 || position < duration * 0.8) return;
    final nextEpisode = _effectiveNextEpisodeNumber ?? widget.episode + 1;
    final nextSeason = _effectiveNextSeasonNumber ?? widget.season;
    _nextEpisodePrefetched = true;
    try {
      ref.read(addonServiceProvider).prefetch(
            query: widget.title,
            tmdbId: widget.mediaId,
            contentType: _backendMediaType,
            season: nextSeason,
            episode: nextEpisode,
            preferAnimeSources: widget.preferAnimeSources,
          );
    } catch (_) {}
  }

  Future<void> _checkEpisodeCompletion() async {
    if (!_isTvPlayback || _nextEpisodeDismissed || _showNextEpisodeOverlay) {
      return;
    }
    if (_effectiveNextEpisodeNumber == null) {
      await _resolveNextTargetIfNeeded();
    }
    if (_effectiveNextEpisodeNumber == null) return;

    bool isNearEnd = false;
    if (_isDirectLink) {
      final p = _directProgress();
      if (p.dur > 0) isNearEnd = (p.dur - p.pos) <= 45000;
    } else {
      final elapsed = _currentEmbedPositionMs;
      final runtimeMs = _episodeRuntimeMs();
      isNearEnd = elapsed >= (runtimeMs - 45000);
    }

    if (isNearEnd && mounted) {
      setState(() {
        _showNextEpisodeOverlay = true;
      });
    }
  }

  void _ensureDirectPlaybackStarts(Player player) {
    final attempt = ++_directAutoplayAttempt;

    Future<void> tryPlay(int retriesLeft) async {
      if (_isDisposed ||
          _player != player ||
          attempt != _directAutoplayAttempt) {
        return;
      }
      try {
        await player.play();
      } catch (_) {}
      if (player.state.playing || retriesLeft <= 0) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
      await tryPlay(retriesLeft - 1);
    }

    unawaited(tryPlay(5));
  }

  /// When a direct stream has not started after a few seconds, moves on to
  /// the next direct source in ranked order, and to an embed only when no
  /// direct source is left.
  void _startDirectLinkFallbackIfNeeded({
    required List<Map<String, dynamic>> streams,
    required Map<String, dynamic>? selectedStream,
    int hops = 0,
  }) {
    if (selectedStream == null || selectedStream['is_direct_link'] != true) {
      return;
    }
    final selectedUrl = selectedStream['url']?.toString();
    final remaining = streams
        .where((s) =>
            s['url']?.toString() != selectedUrl &&
            (s['url']?.toString().isNotEmpty ?? false))
        .toList();
    Map<String, dynamic>? next;
    if (hops < 2) {
      next = remaining.where((s) => s['is_direct_link'] == true).firstOrNull;
    }
    next ??= remaining.where((s) => s['is_direct_link'] != true).firstOrNull;
    if (next == null) {
      return;
    }
    final fallback = next;

    final attempt = ++_directFallbackAttempt;
    Future<void>.delayed(const Duration(seconds: 8), () async {
      if (_isDisposed || !mounted || attempt != _directFallbackAttempt) {
        return;
      }
      if (!_isDirectLink || _externalResult != null) {
        return;
      }

      // No engine yet means the native player is still initializing (or
      // failed): not started.
      bool hasStartedPlayback = false;
      if (_vlcViewController != null) {
        final val = _vlcViewController!.value;
        hasStartedPlayback = val.isPlaying || val.position.inMilliseconds > 0;
      } else if (_nativeController != null) {
        final val = _nativeController!.value;
        hasStartedPlayback = val.isPlaying || val.position.inMilliseconds > 0;
      } else if (_player != null) {
        final state = _player!.state;
        hasStartedPlayback = state.playing || state.position.inMilliseconds > 0;
      }

      if (hasStartedPlayback) {
        return;
      }

      final fallbackUrl = fallback['url']?.toString();
      if (fallbackUrl == null || fallbackUrl.isEmpty) {
        return;
      }

      _reportPlayback(ok: false);
      _stopAllPlayback();

      if (_isDisposed || !mounted || attempt != _directFallbackAttempt) {
        return;
      }

      final isDirect = fallback['is_direct_link'] == true;
      _currentAddonId = fallback['addon_id']?.toString() ?? _currentAddonId;
      _initializePlayer(
        fallbackUrl,
        provider: fallback['provider']?.toString(),
        isDirectLink: isDirect,
      );
      if (isDirect) {
        _startDirectLinkFallbackIfNeeded(
          streams: remaining,
          selectedStream: fallback,
          hops: hops + 1,
        );
      }
      final text = ref.read(appTextProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text.t('direct_source_failed')),
          duration: const Duration(seconds: 3),
        ),
      );
    });
  }

  Future<void> _fetchStreamAndInitialize() async {
    try {
      final addonService = ref.read(addonServiceProvider);

      setState(() {
        _loadingStatusKey = 'resolving_stream';
      });

      int targetSeason = widget.season;
      int targetEpisode = widget.episode;

      if (_isTvPlayback) {
        try {
          final seasonsAsync = ref.read(seriesSeasonsProvider(widget.mediaId));
          final seasons = seasonsAsync.value ?? [];
          if (seasons.isNotEmpty) {
            final orderedSeasons = [...seasons]
              ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
            final currentSeasonIndex = orderedSeasons.indexWhere((s) => s.seasonNumber == targetSeason);
            if (currentSeasonIndex != -1) {
              final currentSeasonCount = orderedSeasons[currentSeasonIndex].episodeCount;
              if (currentSeasonCount > 0 && targetEpisode > currentSeasonCount) {
                if (currentSeasonIndex + 1 < orderedSeasons.length) {
                  targetSeason = orderedSeasons[currentSeasonIndex + 1].seasonNumber;
                  targetEpisode = 1;
                } else {
                  targetEpisode = currentSeasonCount;
                }
              }
            }
          }
        } catch (e) {
          debugPrint('Player season boundary check error: $e');
        }
      }

      final data = await addonService.resolveFast(
        query: widget.title,
        tmdbId: widget.mediaId,
        contentType: _backendMediaType,
        season: targetSeason,
        episode: targetEpisode,
        addonId: widget.sourceId,
        preferAnimeSources: widget.preferAnimeSources,
      );

      final streams = (data['streams'] as List<dynamic>? ?? <dynamic>[])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

      setState(() {
        _availableStreams = streams;
      });

      if (streams.isNotEmpty) {
        final selectedStream = _selectPreferredStream(streams);
        final stream = selectedStream ?? streams.first;
        if (_isDisposed) return;
        _currentAddonId = stream['addon_id']?.toString();
        _initializePlayer(
          stream['url'].toString(),
          provider: stream['provider']?.toString(),
          isDirectLink: stream['is_direct_link'] ?? true,
        );
        _startDirectLinkFallbackIfNeeded(
          streams: streams,
          selectedStream: selectedStream,
        );
      } else {
        setState(() {
          _errorMessageKey = 'stream_source_not_found';
          _errorMessageParam = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Stream fetch failed: $e');
      setState(() {
        _errorMessageKey = 'stream_source_not_found';
        _errorMessageParam = null;
        _isLoading = false;
      });
    }
  }

  late final WatchHistoryRepository _historyRepo;
  GlobalKey _vlcViewKey = GlobalKey();
  AppSettings _settings = AppSettings.defaults;
  int _lastDirectPosMs = 0;
  int _lastDirectDurMs = 0;
  bool _sessionWatched = false;
  bool _resumePending = false;

  /// Position and duration of the active direct engine (ExoPlayer, media_kit
  /// or VLC). The last real values are kept, so saves made after the engine
  /// stopped (next episode, dispose) still have them.
  ({int pos, int dur}) _directProgress() {
    final pos = _currentPlaybackPositionMs();
    final dur = _currentDurationMs();
    if (pos > 0) _lastDirectPosMs = pos;
    if (dur > 0) _lastDirectDurMs = dur;
    return (pos: _lastDirectPosMs, dur: _lastDirectDurMs);
  }

  /// Position, duration and watched flag for the current playback, or null
  /// when there is nothing worth saving yet. [finishing] is set when the
  /// viewer leaves for the next episode: close to the end then counts as
  /// watched (end credits are usually skipped).
  ProgressSample? _progressSample({
    int? embedPositionMs,
    bool finishing = false,
  }) {
    // Until the resume seek lands, media_kit and VLC report 0 s; saving then
    // would overwrite the real position.
    if (_isDirectLink && _resumePending) return null;
    final direct = _isDirectLink ? _directProgress() : null;
    return progressSample(
      positionMs: direct?.pos ?? (embedPositionMs ?? _currentEmbedPositionMs),
      durationMs: direct?.dur ?? (_lastEmbedDurationMs ?? 0),
      runtimeMs: _episodeRuntimeMs(),
      threshold: _settings.completionPercentage / 100.0,
      isEmbed: !_isDirectLink,
      finishing: finishing,
    );
  }

  /// Writes one history row. A title marked watched stays watched for this
  /// session and in history (rewatching does not clear the checkmark; the
  /// details screen's checkmark is the way to unmark it). Everything that
  /// touches `ref` runs before the first await, so this also works from
  /// dispose().
  Future<void> _writeProgress(ProgressSample sample) async {
    if (!_settings.watchHistoryEnabled) return;
    final repo = _historyRepo;
    final existing = repo.getProgress(
      widget.mediaId,
      mediaType: _normalizedMediaType,
      season: widget.season,
      episode: widget.episode,
    );
    final watched = keepWatched(
      sampleWatched: sample.watched,
      sessionWatched: _sessionWatched,
      storedWatched: existing?.isWatched ?? false,
    );
    if (sample.watched) {
      _sessionWatched = true;
      if (!_isDisposed) _noteCompletion(true);
    }
    try {
      await repo.saveProgress(
        WatchHistory(
          mediaId: widget.mediaId,
          title: widget.title,
          mediaType: _normalizedMediaType,
          season: widget.season,
          episode: widget.episode,
          posterUrl: widget.posterUrl,
          backdropUrl: widget.backdropUrl,
          sourceId: _currentAddonId ?? widget.sourceId,
          lastPosition: sample.pos,
          duration: sample.dur,
          isWatched: watched,
        ),
      );
    } catch (e) {
      debugPrint('Error saving progress: $e');
    }
  }

  Future<void> _saveProgress({bool finishing = false}) async {
    if (!_settings.watchHistoryEnabled) return;
    int? embedPos;
    if (!_isDirectLink && !finishing) {
      try {
        embedPos = await _getEmbedVideoPositionMs();
        await _getEmbedVideoDurationMs(); // fills _lastEmbedDurationMs when known
      } catch (_) {}
      if (_isDisposed) return;
    }
    final sample = _progressSample(embedPositionMs: embedPos, finishing: finishing);
    if (sample == null) return;
    await _writeProgress(sample);
  }

  void _retryCurrentPlayback() {
    if (_isDisposed) {
      return;
    }

    if (_connectionLost) {
      unawaited(_reconnect());
      return;
    }

    setState(() {
      _errorMessageKey = null;
      _errorMessageParam = null;
      _isLoading = true;
      _loadingStatusKey = 'searching_video_source';
    });

    if (widget.localVideoPath != null &&
        widget.localVideoPath!.isNotEmpty) {
      _initializeLocalPlayback(
        widget.localVideoPath!,
        localSubtitlePath: widget.localSubtitlePath,
      );
      return;
    }

    if (widget.initialStreamUrl != null &&
        widget.initialStreamUrl!.isNotEmpty) {
      _initializePlayer(
        widget.initialStreamUrl!,
        provider: widget.initialProvider,
        isDirectLink: widget.initialIsDirectLink,
      );
      return;
    }

    _fetchStreamAndInitialize();
  }

  bool get _isTvPlayback => _normalizedMediaType == 'tv';

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _overlayControlsTimer?.cancel();
    _progressAutosaveTimer?.cancel();
    _embedSubtitleTimer?.cancel();
    _directSubtitleTimer?.cancel();
    _isDisposed = true;

    // Capture progress BEFORE stopping/nulling controllers.
    final player = _player;
    final win = _windowsEmbedController;
    final embedElapsedMs = _currentEmbedPositionMs;
    _embedWatchStopwatch.stop();

    // Capture progress BEFORE the engines stop and reset their position.
    final finalSample = _settings.watchHistoryEnabled
        ? _progressSample(embedPositionMs: embedElapsedMs > 0 ? embedElapsedMs : null)
        : null;

    // Stop all playback to prevent background audio.
    _stopAllPlayback();

    _player = null;
    _videoController = null;
    _embedWebViewController = null;
    _windowsEmbedController = null;
    final nativeCtrl = _nativeController;
    _nativeController = null;
    final vlcCtrl = _vlcViewController;
    _vlcViewController = null;

    // Dispose controllers.
    if (player != null) {
      unawaited(player.dispose());
    }
    if (win != null) {
      try {
        win.dispose();
      } catch (_) {}
    }
    if (nativeCtrl != null) {
      try {
        nativeCtrl.dispose();
      } catch (_) {}
    }
    if (vlcCtrl != null) {
      try {
        vlcCtrl.stopRendererScanning();
        vlcCtrl.dispose();
      } catch (_) {}
    }

    if (finalSample != null) unawaited(_writeProgress(finalSample));
    if (identical(_onTop, this)) {
      _onTop = null;
      WakelockPlus.disable();
      _restoreSystemUiMode();
      unawaited(PlayerDevice.resetBrightness());
    }
    _bridge?.dispose();
    _bridge = null;
    _disposeWebBridge();
    _subs
      ..removeListener(_onSubtitles)
      ..dispose();
    _directCaption.dispose();
    _embedCaption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final String? errorMessage = _errorMessageKey != null
        ? (_errorMessageParam != null
              ? text
                    .t(_errorMessageKey!)
                    .replaceAll('{param}', _errorMessageParam!)
              : text.t(_errorMessageKey!))
        : null;

    final content = _externalResult != null
        ? _buildExternalReturnPanel(text)
        : _isLoading
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                text.t(_loadingStatusKey),
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ],
          )
        : errorMessage != null
        ? Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline,
                  color: AppColors.ember,
                  size: 48,
                ),
                const SizedBox(height: 16),
                Text(
                  errorMessage,
                  style: const TextStyle(color: AppColors.ember, fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _retryCurrentPlayback,
                  icon: const Icon(Icons.refresh),
                  label: Text(text.t('try_again')),
                ),
              ],
            ),
          )
        : !_isDirectLink && _embedUrl != null
        ? _buildEmbedView()
        // VlcPlayer must be in the tree for the controller to initialize.
        : _vlcViewController != null
        ? AspectRatio(
            aspectRatio: 16 / 9,
            child: VlcPlayer(
              // Same key for the controller's lifetime: a rebuilt platform
              // view would initialize the controller twice and stay black.
              key: _vlcViewKey,
              controller: _vlcViewController!,
              aspectRatio: 16 / 9,
              placeholder: const Center(
                child: CircularProgressIndicator(color: AppColors.ember),
              ),
            ),
          )
        : _nativeController != null && _nativeController!.value.isInitialized
        ? _fittedNativeVideo(_nativeController!)
        : _videoController != null
        ? Video(
            controller: _videoController!,
            controls: NoVideoControls,
            fit: _videoFit,
            // The overlay draws captions; mpv's own stay off.
            subtitleViewConfiguration:
                const SubtitleViewConfiguration(visible: false),
          )
        : const SizedBox();
    final webControlsActive = !_isDirectLink &&
        !_useSitePlayer &&
        (_webBridge?.hasVideo.value ?? false);
    final shouldBlockPlaybackSurfacePointer =
        !_isLoading &&
        errorMessage == null &&
        ((_isDirectLink && _showOverlayControls) || webControlsActive);
    final renderedContent = shouldBlockPlaybackSurfacePointer
        ? AbsorbPointer(absorbing: true, child: content)
        : content;

    final directBridge = _isDirectLink ? _currentBridge() : null;
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _stopAllPlayback();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _isDirectLink && directBridge == null
            ? GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleOverlayControls,
                child: _buildPlayerStack(renderedContent),
              )
            : _buildPlayerStack(renderedContent),
      ),
    );
  }

  Widget _fittedNativeVideo(vp.VideoPlayerController c) {
    final size = c.value.size;
    if (size.width <= 0 || size.height <= 0) {
      return AspectRatio(
        aspectRatio: c.value.aspectRatio,
        child: vp.VideoPlayer(c),
      );
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: _videoFit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: vp.VideoPlayer(c),
        ),
      ),
    );
  }

  Widget _buildPlayerStack(Widget renderedContent) {
    final text = ref.watch(appTextProvider);
    final bridge = _isDirectLink
        ? _currentBridge()
        : (!_useSitePlayer && (_webBridge?.hasVideo.value ?? false)
            ? _webBridge
            : null);
    final useNewControls = bridge != null &&
        !_isLoading &&
        _errorMessageKey == null &&
        _externalResult == null;
    return Stack(
      children: [
        Positioned.fill(child: Center(child: renderedContent)),
        if ((_player != null ||
                _vlcViewController != null ||
                _nativeController != null) &&
            _nativeSubtitlesEnabled)
          _buildCaption(_directCaption),
        if (!_isDirectLink && _embedSubtitlesEnabled)
          _buildCaption(_embedCaption),
        if (useNewControls)
          Positioned.fill(
            child: PlayerControls(
              bridge: bridge,
              text: text,
              title: widget.title,
              subtitle: _isTvPlayback
                  ? 'S${widget.season} · E${widget.episode}'
                  : null,
              sourceLabel: _currentMirrorName?.replaceAll('VidBox - ', ''),
              visible: _showOverlayControls,
              onShow: () {
                setState(() => _showOverlayControls = true);
                _armControlsAutoHide();
              },
              onHide: () {
                _overlayControlsTimer?.cancel();
                setState(() => _showOverlayControls = false);
              },
              onPanelChanged: (open) {
                _panelOpen = open;
                _armControlsAutoHide();
              },
              onInteraction: _armControlsAutoHide,
              onBack: () {
                _stopAllPlayback();
                Navigator.of(context).maybePop();
              },
              fit: _videoFit,
              onFitChanged: (f) {
                setState(() => _videoFit = f);
                if (!_isDirectLink) {
                  unawaited(_webBridge?.setFit(f));
                }
              },
              subtitles: _subtitleControls(),
              onSources: _availableStreams.length > 1 ? _showMirrorSelectorSheet : null,
              onPip: _canPip
                  ? () {
                      setState(() => _showOverlayControls = false);
                      unawaited(PlayerDevice.enterPip(
                          bridge.videoSize ?? const Size(16, 9)));
                    }
                  : null,
              onExternal: _isDirectLink &&
                      ExternalPlayerService.isSupported &&
                      !(widget.localVideoPath ?? '').startsWith('content://')
                  ? () => unawaited(_pickExternalPlayer())
                  : null,
              onUseSitePlayer: !_isDirectLink
                  ? () {
                      setState(() {
                        _useSitePlayer = true;
                        _showOverlayControls = false;
                      });
                      unawaited(_webBridge?.useSitePlayer());
                    }
                  : null,
              onRotate: (defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS)
                  ? _toggleOrientation
                  : null,
              onNext: _isTvPlayback ? () => unawaited(_goNextEpisode()) : null,
            ),
          )
        else if (_showOverlayControls) ...[
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () {
                        _stopAllPlayback();
                        Navigator.of(context).maybePop();
                      },
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (_isTvPlayback)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black45,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'S${widget.season}:E${widget.episode}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    const SizedBox(width: 4),
                    _buildOrientationButton(),
                    _buildMirrorSelectorButton(),
                    if (ExternalPlayerService.isSupported && _isDirectLink)
                      _buildExternalPlayerButton(),
                    _buildSubtitleButton(),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildSeekBar(),
                    const SizedBox(height: 4),
                    _buildPlaybackControls(),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (!_showOverlayControls && !_isDirectLink) ...[
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 48,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                setState(() {
                  _showOverlayControls = true;
                });
                _armControlsAutoHide();
              },
            ),
          ),
          Positioned(
            top: 10,
            right: 12,
            child: SafeArea(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_useSitePlayer && (_webBridge?.hasVideo.value ?? false)) ...[
                    Material(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                      elevation: 3,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          setState(() {
                            _useSitePlayer = false;
                            _showOverlayControls = true;
                          });
                          unawaited(_webBridge?.useAppPlayer());
                          _armControlsAutoHide();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_circle_fill_rounded,
                                color: Theme.of(context).colorScheme.primary,
                                size: 16,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                text.t('use_app_player'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Material(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(20),
                    elevation: 3,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        setState(() {
                          _showOverlayControls = true;
                        });
                        _armControlsAutoHide();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.dns_rounded, color: Colors.blueAccent, size: 16),
                            const SizedBox(width: 5),
                            Text(
                              _currentMirrorName?.replaceAll('VidBox - ', '') ?? 'Mirror',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 16),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_showNextEpisodeOverlay)
          Positioned.fill(
            child: Container(
              color: Colors.black87,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.skip_next, color: Colors.white, size: 64),
                    const SizedBox(height: 16),
                    Text(
                      text.t('next_episode_overlay'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'S${_effectiveNextSeasonNumber ?? widget.season}:E${_effectiveNextEpisodeNumber ?? 1}${_effectiveNextEpisodeTitle != null ? ' - $_effectiveNextEpisodeTitle' : ''}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        OutlinedButton(
                          onPressed: () {
                            setState(() {
                              _showNextEpisodeOverlay = false;
                              _nextEpisodeDismissed = true;
                            });
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          child: Text(text.t('cancel')),
                        ),
                        const SizedBox(width: 16),
                        ElevatedButton.icon(
                          onPressed: _playNextEpisode,
                          icon: const Icon(Icons.play_arrow),
                          label: Text(text.t('watch')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCaption(ValueListenable<String> caption) {
    final size = MediaQuery.sizeOf(context);
    final base = (size.shortestSide / 20).clamp(15.0, 32.0);
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      left: 24,
      right: 24,
      bottom: _showOverlayControls ? 104 : size.height * 0.055,
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([caption, SubtitlePrefs.textScale, PlayerDevice.inPip]),
          builder: (context, _) {
            final value = caption.value;
            if (value.isEmpty) return const SizedBox.shrink();
            final fontSize =
                PlayerDevice.inPip.value ? 9.0 : base * SubtitlePrefs.textScale.value;
            final style = TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.28,
            );
            // An outline reads on any picture without covering it.
            return Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  value,
                  textAlign: TextAlign.center,
                  style: style.copyWith(
                    foreground: Paint()
                      ..style = PaintingStyle.stroke
                      ..strokeWidth = fontSize * 0.2
                      ..strokeJoin = StrokeJoin.round
                      ..color = const Color(0xE6000000),
                  ),
                ),
                Text(
                  value,
                  textAlign: TextAlign.center,
                  style: style.copyWith(
                    color: Colors.white,
                    shadows: const [Shadow(blurRadius: 6, color: Colors.black87)],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _goNextEpisode() async {
    if (_effectiveNextEpisodeNumber == null) {
      await _resolveNextTargetIfNeeded();
    }
    if (!mounted) return;
    if (_effectiveNextEpisodeNumber == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ref.read(appTextProvider).t('no_next_episode'))),
      );
      return;
    }
    _playNextEpisode();
  }

  void _playNextEpisode() {
    final nextEp = _effectiveNextEpisodeNumber;
    final nextSeason = _effectiveNextSeasonNumber ?? widget.season;
    if (nextEp == null) return;
    // Reads position synchronously, before the engines stop.
    unawaited(_saveProgress(finishing: true));
    _stopAllPlayback();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DarkScope(child: PlayerScreen(
          mediaId: widget.mediaId,
          title: widget.title,
          type: widget.type,
          season: nextSeason,
          episode: nextEp,
          posterUrl: widget.posterUrl,
          backdropUrl: widget.backdropUrl,
          subtitleLanguage: widget.subtitleLanguage,
          runtimeMinutes: widget.runtimeMinutes,
          preferAnimeSources: widget.preferAnimeSources,
          preferredPlayer: _externalResult != null
              ? 'ext:${_externalTarget == ExternalPlayerService.askValue ? '' : _externalTarget ?? ''}'
              : widget.preferredPlayer,
        )),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (h > 0) return '$h:$m:$s';
    return '$m:$s';
  }

  static const _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  double _currentSpeed = 1.0;

  Widget _buildSeekBar() {
    // VLC seekbar
    if (_vlcViewController != null) {
      return ValueListenableBuilder<VlcPlayerValue>(
        valueListenable: _vlcViewController!,
        builder: (context, value, child) {
          final position = value.position;
          final duration = value.duration;
          final max = duration.inMilliseconds > 0
              ? duration.inMilliseconds.toDouble()
              : 1.0;
          return Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(position),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
              Expanded(
                child: Slider(
                  value: position.inMilliseconds.toDouble().clamp(0, max),
                  min: 0,
                  max: max,
                  activeColor: Colors.red,
                  inactiveColor: Colors.white30,
                  onChanged: (v) {
                    _vlcViewController!.seekTo(
                      Duration(milliseconds: v.toInt()),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(duration),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          );
        },
      );
    }

    // Native player seekbar
    if (_nativeController != null && _nativeController!.value.isInitialized) {
      return ValueListenableBuilder<vp.VideoPlayerValue>(
        valueListenable: _nativeController!,
        builder: (context, value, child) {
          final position = value.position;
          final duration = value.duration;
          final max = duration.inMilliseconds > 0
              ? duration.inMilliseconds.toDouble()
              : 1.0;
          return Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(position),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
              Expanded(
                child: Slider(
                  value: position.inMilliseconds.toDouble().clamp(0, max),
                  min: 0,
                  max: max,
                  activeColor: Colors.red,
                  inactiveColor: Colors.white30,
                  onChanged: (v) {
                    _nativeController!.seekTo(
                      Duration(milliseconds: v.toInt()),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(duration),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          );
        },
      );
    }

    // media_kit seekbar
    if (_player != null) {
      return StreamBuilder<Duration>(
        stream: _player!.stream.position,
        builder: (context, snapshot) {
          final position = snapshot.data ?? Duration.zero;
          final duration = _player!.state.duration;
          final max = duration.inMilliseconds > 0
              ? duration.inMilliseconds.toDouble()
              : 1.0;
          return Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(position),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
              Expanded(
                child: Slider(
                  value: position.inMilliseconds.toDouble().clamp(0, max),
                  min: 0,
                  max: max,
                  activeColor: Colors.red,
                  inactiveColor: Colors.white30,
                  onChanged: (v) {
                    _player!.seek(Duration(milliseconds: v.toInt()));
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _formatDuration(duration),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          );
        },
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildPlaybackControls() {
    // VLC player controls
    if (_vlcViewController != null && _vlcViewController!.value.isInitialized) {
      return ValueListenableBuilder<VlcPlayerValue>(
        valueListenable: _vlcViewController!,
        builder: (context, value, child) {
          final isPlaying = value.isPlaying;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _skipSeconds(-10),
                icon: const Icon(
                  Icons.replay_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () {
                  if (isPlaying) {
                    _vlcViewController?.pause();
                  } else {
                    _vlcViewController?.play();
                  }
                  _armControlsAutoHide();
                },
                icon: Icon(
                  isPlaying
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_fill,
                  size: 48,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => _skipSeconds(10),
                icon: const Icon(
                  Icons.forward_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
            ],
          );
        },
      );
    }

    // Native player controls
    if (_nativeController != null && _nativeController!.value.isInitialized) {
      return ValueListenableBuilder<vp.VideoPlayerValue>(
        valueListenable: _nativeController!,
        builder: (context, value, child) {
          final isPlaying = value.isPlaying;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildSpeedButton(),
              const SizedBox(width: 16),
              IconButton(
                onPressed: () => _skipSeconds(-10),
                icon: const Icon(
                  Icons.replay_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () {
                  if (isPlaying) {
                    _nativeController?.pause();
                  } else {
                    _nativeController?.play();
                  }
                  _armControlsAutoHide();
                },
                icon: Icon(
                  isPlaying
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_fill,
                  size: 48,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => _skipSeconds(10),
                icon: const Icon(
                  Icons.forward_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
            ],
          );
        },
      );
    }

    // media_kit controls
    if (_player != null) {
      return StreamBuilder<bool>(
        stream: _player!.stream.playing,
        builder: (context, snapshot) {
          final isPlaying = snapshot.data ?? false;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildSpeedButton(),
              const SizedBox(width: 16),
              IconButton(
                onPressed: () => _skipSeconds(-10),
                icon: const Icon(
                  Icons.replay_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () async {
                  final p = _player;
                  if (p == null) return;
                  if (isPlaying) {
                    await p.pause();
                  } else {
                    await p.play();
                  }
                  _armControlsAutoHide();
                },
                icon: Icon(
                  isPlaying
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_fill,
                  size: 48,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => _skipSeconds(10),
                icon: const Icon(
                  Icons.forward_10,
                  size: 32,
                  color: Colors.white,
                ),
              ),
            ],
          );
        },
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildSpeedButton() {
    return GestureDetector(
      onTap: () {
        final currentIndex = _speedOptions.indexOf(_currentSpeed);
        final nextIndex = (currentIndex + 1) % _speedOptions.length;
        final newSpeed = _speedOptions[nextIndex];
        setState(() => _currentSpeed = newSpeed);
        if (_nativeController != null) {
          _nativeController!.setPlaybackSpeed(newSpeed);
        } else if (_player != null) {
          _player!.setRate(newSpeed);
        }
        _armControlsAutoHide();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          '${_currentSpeed}x',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildOrientationButton() {
    return IconButton(
      icon: const Icon(
        Icons.screen_rotation_rounded,
        color: Colors.white,
        size: 22,
      ),
      tooltip: ref.read(appTextProvider).t('rotate'),
      onPressed: () {
        _armControlsAutoHide();
        _toggleOrientation();
      },
    );
  }

  Widget _buildExternalPlayerButton() {
    final text = ref.read(appTextProvider);
    return IconButton(
      icon: const Icon(Icons.open_in_new_rounded, color: Colors.white, size: 22),
      tooltip: text.t('open_in_external_player'),
      onPressed: () {
        _armControlsAutoHide();
        unawaited(_pickExternalPlayer());
      },
    );
  }

  Future<void> _pickExternalPlayer() async {
    final text = ref.read(appTextProvider);
    final apps = await ExternalPlayerService.installedPlayers();
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.grey.shade900,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                text.t('open_in_external_player'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final app in apps)
                    ListTile(
                      leading: const Icon(
                        Icons.play_circle_outline_rounded,
                        color: Colors.white70,
                      ),
                      title: Text(
                        app.label,
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () => Navigator.pop(sheetContext, app.packageName),
                    ),
                  ListTile(
                    leading: const Icon(Icons.apps_rounded, color: Colors.white70),
                    title: Text(
                      text.t('external_player_ask'),
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () => Navigator.pop(
                      sheetContext,
                      ExternalPlayerService.askValue,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    await _handOffToExternal(packageName: choice);
  }

  Widget _buildExternalReturnPanel(AppText text) {
    final result = _externalResult!;
    final finished = _externalFinished;
    final hasNext = _effectiveNextEpisodeNumber != null;
    final runtime = result.durationMs > 0 ? result.durationMs : _episodeRuntimeMs();
    final position = finished ? runtime : result.positionMs;
    final progress = runtime > 0 ? (position / runtime).clamp(0.0, 1.0) : 0.0;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                finished ? Icons.check_circle_rounded : Icons.pause_circle_rounded,
                color: finished ? Colors.greenAccent : Colors.white70,
                size: 56,
              ),
              const SizedBox(height: 12),
              Text(
                _externalTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              if (runtime > 0) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: Colors.white12,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${_formatDuration(Duration(milliseconds: position))} / '
                  '${_formatDuration(Duration(milliseconds: runtime))}',
                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                ),
                const SizedBox(height: 20),
              ],
              if (finished && hasNext)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _playNextEpisode,
                    icon: const Icon(Icons.skip_next_rounded),
                    label: Text(text.t('next_episode')),
                  ),
                ),
              if (!finished)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => unawaited(_resumeExternal()),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(text.t('resume_external')),
                  ),
                ),
              const SizedBox(height: 8),
              if (!finished && hasNext)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _playNextEpisode,
                    icon: const Icon(Icons.skip_next_rounded),
                    label: Text(text.t('next_episode')),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: () => unawaited(_continueInApp()),
                  icon: const Icon(Icons.smart_display_outlined),
                  label: Text(text.t('play_in_app')),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(text.t('close')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMirrorSelectorButton() {
    return IconButton(
      icon: const Icon(
        Icons.dns_outlined,
        color: Colors.white,
        size: 22,
      ),
      tooltip: ref.read(appTextProvider).t('quality_other_sources'),
      onPressed: () {
        _armControlsAutoHide();
        _showMirrorSelectorSheet();
      },
    );
  }

  Future<void> _switchMirror(Map<String, dynamic> stream) async {
    final newUrl = stream['url']?.toString() ?? '';
    if (newUrl.isEmpty) return;

    // Capture current playback position before switching
    int currentPos = 0;
    if (_isDirectLink) {
      currentPos = _directProgress().pos;
    } else {
      currentPos = _currentEmbedPositionMs;
    }
    if (currentPos > 0) {
      _savedPositionMs = currentPos;
      unawaited(_saveProgress());
    }

    _currentAddonId = stream['addon_id']?.toString() ?? _currentAddonId;
    _initializePlayer(
      newUrl,
      provider: stream['provider']?.toString() ?? stream['title']?.toString(),
      isDirectLink: stream['is_direct_link'] == true,
    );
  }

  void _showMirrorSelectorSheet() {
    final text = ref.read(appTextProvider);
    final streams = _availableStreams;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.ink2,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.dns_rounded, color: Colors.blueAccent, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      text.languageCode == 'tr' ? 'VidBox Mirror / Kaynak Seçici' : 'Select VidBox Mirror / Source',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  text.languageCode == 'tr'
                      ? 'Çalışmayan veya altyazısı olmayan mirror yerine listeden başka bir mirror seçebilirsiniz.'
                      : 'Switch to another mirror server if current stream is buffering or missing subtitles.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 14),
                if (streams.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24.0),
                    child: Center(
                      child: Text(
                        text.t('stream_source_not_found'),
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.45,
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: streams.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: Colors.white10),
                      itemBuilder: (ctx, index) {
                        final stream = streams[index];
                        final title = stream['title']?.toString() ?? 'Mirror ${index + 1}';
                        final provider = stream['provider']?.toString() ?? '';
                        final quality = stream['quality']?.toString() ?? 'HD';
                        final isDirect = stream['is_direct_link'] == true;
                        final isCurrent = _currentMirrorName == provider || _currentStreamUrl == stream['url'];

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          leading: Icon(
                            isCurrent ? Icons.check_circle_rounded : (isDirect ? Icons.flash_on_rounded : Icons.stream_rounded),
                            color: isCurrent ? Colors.greenAccent : (isDirect ? Colors.amberAccent : Colors.blueAccent),
                          ),
                          title: Text(
                            title,
                            style: TextStyle(
                              color: isCurrent ? Colors.greenAccent : Colors.white,
                              fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            '$provider • $quality',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isDirect ? Colors.amber.withValues(alpha: 0.15) : Colors.blue.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              quality,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isDirect ? Colors.amberAccent : Colors.blueAccent,
                              ),
                            ),
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            _switchMirror(stream);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSubtitleButton() {
    final subtitlesActive = _player != null
        ? _selectedSubtitleTrackIndex != -1
        : _isDirectLink
        ? _activeOnlineSubtitle != null && _nativeSubtitlesEnabled
        : _embedCaptions.isNotEmpty && _embedSubtitlesEnabled;
    return IconButton(
      icon: Icon(
        subtitlesActive ? Icons.closed_caption : Icons.closed_caption_off,
        color: Colors.white,
        size: 24,
      ),
      onPressed: () {
        _armControlsAutoHide();
        _showSubtitleSelector();
      },
    );
  }

  void _showSubtitleSelector() {
    final text = ref.read(appTextProvider);
    if (!_isDirectLink) {
      final subtitle = _activeOnlineSubtitle;

      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.grey.shade900,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (sheetContext) {
          return StatefulBuilder(
            builder: (ctx, setModalState) {
              return SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        text.t('subtitle_selection'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    _buildSubtitleSyncControl(setModalState),
                    const Divider(color: Colors.white12),
                    if (subtitle != null && _embedCaptions.isNotEmpty) ...[
                      ListTile(
                        leading: Icon(
                          !_embedSubtitlesEnabled
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: Colors.white,
                        ),
                        title: Text(
                          text.t('off'),
                          style: const TextStyle(color: Colors.white),
                        ),
                        onTap: () {
                          setState(() {
                            _embedSubtitlesEnabled = false;
                            _embedCaptionText = '';
                          });
                          Navigator.pop(sheetContext);
                        },
                      ),
                      ListTile(
                        leading: Icon(
                          _embedSubtitlesEnabled
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: Colors.white,
                        ),
                        title: Text(
                          subtitle.label.isEmpty ? 'Wyzie Subs' : subtitle.label,
                          style: const TextStyle(color: Colors.white),
                        ),
                        onTap: () {
                          setState(() {
                            _embedSubtitlesEnabled = true;
                          });
                          unawaited(_disableEmbedProviderSubtitles());
                          _startEmbedSubtitleTimer();
                          Navigator.pop(sheetContext);
                        },
                      ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            Navigator.pop(sheetContext);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(ref.read(appTextProvider).t('sub_searching'))),
                            );
                            await _attachOnlineSubtitleToEmbed(
                              _currentStreamUrl ?? '',
                              _embedUrl ?? '',
                            );
                            if (mounted) {
                              _showSubtitleSelector();
                            }
                          },
                          icon: const Icon(Icons.search_rounded),
                          label: Text(ref.read(appTextProvider).t('sub_search_again')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      );
      return;
    }
  }

  Widget _buildEmbedView() {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      if (_windowsEmbedController == null) {
        return const Center(child: CircularProgressIndicator());
      }

      return windows_webview.Webview(_windowsEmbedController!);
    }

    if (_embedWebViewController == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // No clip around the platform view: a rounded clip forces extra
    // compositing on every video frame.
    return WebViewWidget(
      controller: _embedWebViewController!,
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(
          () => EagerGestureRecognizer(),
        ),
      },
    );
  }
}
