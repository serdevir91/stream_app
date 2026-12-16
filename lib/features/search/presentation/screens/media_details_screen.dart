import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/backend/addon_service_provider.dart';
import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../library/presentation/providers/library_provider.dart';
import '../../../library/presentation/providers/watched_provider.dart';
import '../../domain/entities/media_item.dart';
import '../providers/search_provider.dart';
import '../../../player/data/repositories/watch_history_repository.dart';
import '../../../player/domain/entities/watch_history.dart';
import '../../../player/presentation/providers/player_provider.dart';
import '../../../player/presentation/screens/player_screen.dart';
import '../../../home/presentation/screens/category_media_screen.dart';
import '../../../downloads/domain/entities/download_item.dart';
import '../../../downloads/presentation/providers/download_provider.dart';
import '../../../anime/data/providers/anime_extensions_provider.dart';
import '../../../anime/domain/models/anime_item.dart';
import '../../../anime/presentation/providers/anime_providers.dart';
import '../../../../core/player/external_player_service.dart';
import '../../../downloads/domain/stream_download_extras.dart';
import '../../../../core/widgets/app_network_image.dart';

typedef EpisodeTarget = ({int season, int episode});

class MediaDetailsScreen extends ConsumerStatefulWidget {
  final MediaItem mediaItem;

  const MediaDetailsScreen({super.key, required this.mediaItem});

  @override
  ConsumerState<MediaDetailsScreen> createState() => _MediaDetailsScreenState();
}

class _MediaDetailsScreenState extends ConsumerState<MediaDetailsScreen> {
  int? _selectedSeason;
  bool _isResolving = false;
  String? _resolveProgress;
  int? _highlightedEpisodeNumber;
  // Episodes are drawn in pages: a long season used to build every tile and
  // still image up front.
  static const int _episodePage = 30;
  int _episodeLimit = _episodePage;
  int _selectedTabIndex = 0;
  final Map<int, GlobalKey> _episodeKeys = {};
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    if (widget.mediaItem.type != 'tv') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _prefetchSources(1, 1));
    }
  }

  String? _prefetchedTarget;

  /// Starts resolving the title the play button will open, so the tap finds
  /// the sources ready in the cache.
  void _prefetchSources(int season, int episode) {
    final isTv = widget.mediaItem.type == 'tv';
    final target = isTv ? '$season:$episode' : 'movie';
    if (_prefetchedTarget == target) return;
    _prefetchedTarget = target;
    try {
      ref.read(addonServiceProvider).prefetch(
            query: widget.mediaItem.title,
            tmdbId: widget.mediaItem.id,
            contentType: isTv ? 'series' : 'movie',
            season: season,
            episode: episode,
          );
    } catch (_) {}
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _toggleEpisodeWatched({
    required int season,
    required int episodeNumber,
    required bool isCurrentlyWatched,
    required Map<String, WatchHistory> tvEpisodeHistory,
  }) async {
    final repo = ref.read(watchHistoryRepositoryProvider);
    final key = _episodeHistoryKey(season, episodeNumber);
    if (isCurrentlyWatched) {
      final historyEntry = tvEpisodeHistory[key];
      if (historyEntry != null) {
        await repo.deleteByHistoryId(historyEntry.historyId);
      } else {
        await repo.deleteByHistoryId('tv_${widget.mediaItem.id}_s${season}_e$episodeNumber');
      }
      return;
    }

    await _markEpisodesWatched([(season: season, episode: episodeNumber)], tvEpisodeHistory);

    // Offer to fill in the earlier episodes the viewer skipped marking.
    final seasons = ref.read(seriesSeasonsProvider(widget.mediaItem.id)).value ?? const <Season>[];
    final earlier = _episodesBefore(seasons, season, episodeNumber)
        .where((t) => !(tvEpisodeHistory[_episodeHistoryKey(t.season, t.episode)]?.isWatched ?? false))
        .toList();
    if (earlier.isEmpty || !mounted) return;
    final text = ref.read(appTextProvider);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text.t('mark_earlier_question')),
          action: SnackBarAction(
            label: text.t('mark_earlier_action'),
            onPressed: () => _markEpisodesWatched(
              earlier,
              tvEpisodeHistory,
              furthestAtLeast: (season: season, episode: episodeNumber),
            ),
          ),
        ),
      );
  }

  /// Episodes that come before S[season]E[episode], oldest first. Specials
  /// (season 0) are left out.
  List<({int season, int episode})> _episodesBefore(
    List<Season> seasons,
    int season,
    int episode,
  ) {
    final result = <({int season, int episode})>[];
    final ordered = seasons.where((s) => s.seasonNumber > 0).toList()
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    for (final s in ordered) {
      if (s.seasonNumber > season) break;
      final last = s.seasonNumber == season ? episode - 1 : s.episodeCount;
      for (var e = 1; e <= last; e++) {
        result.add((season: s.seasonNumber, episode: e));
      }
    }
    return result;
  }

  /// Marks episodes watched by hand. Rows keep their measured duration, and
  /// an episode older than the one the viewer is on keeps an old timestamp,
  /// so Continue Watching stays on the furthest episode.
  Future<void> _markEpisodesWatched(
    List<({int season, int episode})> targets,
    Map<String, WatchHistory> tvEpisodeHistory, {
    ({int season, int episode})? furthestAtLeast,
  }) async {
    final repo = ref.read(watchHistoryRepositoryProvider);
    ({int season, int episode})? furthest = furthestAtLeast;
    for (final h in tvEpisodeHistory.values) {
      if (furthest == null ||
          h.season > furthest.season ||
          (h.season == furthest.season && h.episode > furthest.episode)) {
        furthest = (season: h.season, episode: h.episode);
      }
    }
    final oldest = tvEpisodeHistory.values.fold<int>(
      DateTime.now().millisecondsSinceEpoch,
      (m, h) => h.updatedAtMs < m ? h.updatedAtMs : m,
    );
    for (final t in targets) {
      final existing = tvEpisodeHistory[_episodeHistoryKey(t.season, t.episode)];
      final behind = furthest != null &&
          (t.season < furthest.season ||
              (t.season == furthest.season && t.episode < furthest.episode));
      final duration = (existing?.duration ?? 0) > 1 ? existing!.duration : 1;
      await repo.saveProgress(
        WatchHistory(
          mediaId: widget.mediaItem.id,
          title: widget.mediaItem.title,
          mediaType: 'tv',
          season: t.season,
          episode: t.episode,
          posterUrl: widget.mediaItem.posterUrl,
          backdropUrl: widget.mediaItem.backdropUrl,
          sourceId: existing?.sourceId,
          lastPosition: duration,
          duration: duration,
          isWatched: true,
          updatedAtMs: behind ? (existing?.updatedAtMs ?? oldest - 1) : null,
        ),
        useProvidedUpdatedAt: behind,
      );
    }
  }

  /// Quality label for a download: the stream's own label, capped at the
  /// preferred quality from settings (HLS downloads then pick that variant).
  String _downloadQuality(Map<String, dynamic> stream) {
    final label = (stream['quality'] ?? stream['resolution'] ?? '1080p').toString();
    final preferred = ref.read(appSettingsProvider).preferredHeight;
    if (preferred == null) return label;
    final height = int.tryParse(RegExp(r'(\d{3,4})').firstMatch(label)?.group(1) ?? '');
    if (height == null || height > preferred) return '${preferred}p';
    return label;
  }

  void _scrollToEpisode(int seasonNumber, int episodeNumber) {
    setState(() {
      if (episodeNumber + 5 > _episodeLimit) _episodeLimit = episodeNumber + 5;
      _selectedSeason = seasonNumber;
      _selectedTabIndex = 0; // Switch to Episodes tab
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 150), () {
        final key = _episodeKeys[episodeNumber];
        if (key != null && key.currentContext != null) {
          Scrollable.ensureVisible(
            key.currentContext!,
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeInOut,
            alignment: 0.5,
          );
          
          setState(() {
            _highlightedEpisodeNumber = episodeNumber;
          });
          
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted) {
              setState(() {
                _highlightedEpisodeNumber = null;
              });
            }
          });
        }
      });
    });
  }

  String _episodeHistoryKey(int season, int episode) => '${season}_$episode';

  String _normalizeType(String value) {
    final t = value.trim().toLowerCase();
    if (t == 'tv' || t == 'series' || t == 'show') return 'tv';
    return 'movie';
  }

  String _formatDuration(int ms) {
    if (ms <= 0) return '00:00';
    final duration = Duration(milliseconds: ms);
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  ({int season, int episode})? _latestEpisodeProgress(
    List<WatchHistory> items,
  ) {
    WatchHistory? latest;
    for (final item in items) {
      if (_normalizeType(item.mediaType) != 'tv' ||
          item.mediaId.trim() != widget.mediaItem.id.trim()) {
        continue;
      }
      if (latest == null || item.updatedAtMs > latest.updatedAtMs) {
        latest = item;
      }
    }
    if (latest == null) {
      return null;
    }
    return (season: latest.season, episode: latest.episode);
  }

  WatchHistory? _latestMediaProgress(
    List<WatchHistory> items,
    String mediaType,
  ) {
    WatchHistory? latest;
    for (final item in items) {
      if (_normalizeType(item.mediaType) != _normalizeType(mediaType) ||
          item.mediaId.trim() != widget.mediaItem.id.trim()) {
        continue;
      }
      if (latest == null || item.updatedAtMs > latest.updatedAtMs) {
        latest = item;
      }
    }
    return latest;
  }

  Map<String, WatchHistory> _tvEpisodeProgressByKey(List<WatchHistory> items) {
    final byKey = <String, WatchHistory>{};
    for (final item in items) {
      if (_normalizeType(item.mediaType) != 'tv' ||
          item.mediaId.trim() != widget.mediaItem.id.trim()) {
        continue;
      }
      final key = _episodeHistoryKey(item.season, item.episode);
      final existing = byKey[key];
      if (existing == null || item.updatedAtMs > existing.updatedAtMs) {
        byKey[key] = item;
      }
    }
    return byKey;
  }

  ContinueWatchItem? _continueItemForMedia(List<ContinueWatchItem> items) {
    for (final item in items) {
      if (_normalizeType(item.baseHistory.mediaType) == 'tv' &&
          item.baseHistory.mediaId.trim() == widget.mediaItem.id.trim()) {
        return item;
      }
    }
    return null;
  }

  int _episodeCountForSeason(List<Season> seasons, int seasonNumber) {
    for (final season in seasons) {
      if (season.seasonNumber == seasonNumber) {
        return season.episodeCount;
      }
    }
    return 0;
  }

  EpisodeTarget _resolveContinueTarget(
    List<Season> seasons, {
    ContinueWatchItem? continueItem,
    ({int season, int episode})? latestEpisodeProgress,
  }) {
    if (seasons.isEmpty) {
      return (season: 1, episode: 1);
    }

    final orderedSeasons = [...seasons]
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    final fallbackSeason = orderedSeasons.first.seasonNumber;
    const fallbackEpisode = 1;

    var season =
        continueItem?.targetSeason ??
        latestEpisodeProgress?.season ??
        fallbackSeason;
    var episode =
        continueItem?.targetEpisode ??
        latestEpisodeProgress?.episode ??
        fallbackEpisode;

    var seasonIndex = orderedSeasons.indexWhere((item) => item.seasonNumber == season);
    if (seasonIndex == -1) {
      season = fallbackSeason;
      episode = fallbackEpisode;
      seasonIndex = 0;
    }

    final count = _episodeCountForSeason(orderedSeasons, season);
    if (count > 0 && episode > count) {
      if (seasonIndex + 1 < orderedSeasons.length) {
        season = orderedSeasons[seasonIndex + 1].seasonNumber;
        episode = 1;
      } else {
        episode = count;
      }
    } else if (count > 0) {
      episode = episode.clamp(1, count);
    } else if (episode < 1) {
      episode = 1;
    }

    return (season: season, episode: episode);
  }

  EpisodeTarget? _previousEpisodeTarget(
    List<Season> seasons,
    EpisodeTarget current,
  ) {
    final orderedSeasons = [...seasons]
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    final currentIndex = orderedSeasons.indexWhere(
      (season) => season.seasonNumber == current.season,
    );
    if (currentIndex == -1) {
      return current.episode > 1
          ? (season: current.season, episode: current.episode - 1)
          : null;
    }

    if (current.episode > 1) {
      return (season: current.season, episode: current.episode - 1);
    }

    if (currentIndex == 0) {
      return null;
    }

    final previousSeason = orderedSeasons[currentIndex - 1];
    final previousEpisode = previousSeason.episodeCount > 0
        ? previousSeason.episodeCount
        : 1;
    return (season: previousSeason.seasonNumber, episode: previousEpisode);
  }

  EpisodeTarget? _nextEpisodeTarget(
    List<Season> seasons,
    EpisodeTarget current,
  ) {
    final orderedSeasons = [...seasons]
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    final currentIndex = orderedSeasons.indexWhere(
      (season) => season.seasonNumber == current.season,
    );
    if (currentIndex == -1) {
      return (season: current.season, episode: current.episode + 1);
    }

    final currentCount = _episodeCountForSeason(orderedSeasons, current.season);
    if (currentCount == 0 || current.episode < currentCount) {
      return (season: current.season, episode: current.episode + 1);
    }

    if (currentIndex + 1 >= orderedSeasons.length) {
      return null;
    }

    final nextSeason = orderedSeasons[currentIndex + 1];
    return (season: nextSeason.seasonNumber, episode: 1);
  }

  List<Map<String, dynamic>> _prioritizeDirectStreams(
    List<Map<String, dynamic>> streams,
    bool preferAnimeSources,
  ) {
    // Addon results arrive already ranked (quality, reliability, speed), so
    // only move direct links ahead and otherwise keep that order.
    return [
      ...streams.where((s) => s['is_direct_link'] == true),
      ...streams.where((s) => s['is_direct_link'] != true),
    ];
  }

  bool _preferAnimeSources() {
    final isAnimeItem = widget.mediaItem.id.startsWith('anime_');
    if (isAnimeItem) return true;
    final details = ref
        .read(
          mediaDetailsProvider(
            '${widget.mediaItem.type}:${widget.mediaItem.id}',
          ),
        )
        .maybeWhen(data: (value) => value, orElse: () => null);
    final hasAnimeGenre = details?.genres.any(
          (genre) {
            final g = genre.toLowerCase();
            return g.contains('anim') || g.contains('anime') || g.contains('çizgi');
          },
        ) ??
        false;
    return hasAnimeGenre;
  }

  Future<bool> _resolvePreferAnimeSources() async {
    if (widget.mediaItem.id.startsWith('anime_')) return true;
    try {
      final detailsAsync = ref.read(
        mediaDetailsProvider(
          '${widget.mediaItem.type}:${widget.mediaItem.id}',
        ),
      );
      final details = detailsAsync.value ??
          await ref
              .read(
                mediaDetailsProvider(
                  '${widget.mediaItem.type}:${widget.mediaItem.id}',
                ).future,
              )
              .timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (details != null &&
          details.genres.any((genre) {
            final g = genre.toLowerCase();
            return g.contains('anim') || g.contains('anime') || g.contains('çizgi');
          })) {
        return true;
      }
    } catch (_) {}
    return _preferAnimeSources();
  }

  /// Player choice for the next PlayerScreen this screen opens: null uses
  /// the settings, `ext:<package>` an external app (`ext:` = chooser).
  String? _playerOverride;

  /// "Open with" sheet (long press on play or an episode): in-app or one of
  /// the installed video player apps for this one playback.
  Future<void> _openWith(void Function(String player) run) async {
    final text = ref.read(appTextProvider);
    final apps = ExternalPlayerService.isSupported
        ? await ExternalPlayerService.installedPlayers()
        : const <ExternalPlayerApp>[];
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF16161E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                text.t('open_with'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.smart_display_rounded, color: Colors.white70),
              title: Text(
                text.t('in_app_player'),
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () => Navigator.pop(sheetContext, 'in_app'),
            ),
            for (final app in apps)
              ListTile(
                leading: const Icon(
                  Icons.play_circle_outline_rounded,
                  color: Colors.white70,
                ),
                title: Text(app.label, style: const TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(sheetContext, 'ext:${app.packageName}'),
              ),
            if (ExternalPlayerService.isSupported)
              ListTile(
                leading: const Icon(Icons.apps_rounded, color: Colors.white70),
                title: Text(
                  text.t('external_player_ask'),
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.pop(sheetContext, 'ext:'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    // 'in_app' keeps the settings' in-app engine but skips the external app.
    run(choice == 'in_app' ? ref.read(appSettingsProvider).videoPlayer : choice);
  }

  String _resolvingLabel(AppText text) {
    final progress = _resolveProgress;
    return progress == null
        ? text.t('resolving')
        : '${text.t('resolving')} $progress';
  }

  Future<void> _resolveAndPickSource({
    int season = 1,
    int episode = 1,
    String? preferredSourceId,
    int? runtimeMinutes,
    String? preferredPlayer,
  }) async {
    _playerOverride = preferredPlayer;
    final text = ref.read(appTextProvider);
    final settings = ref.read(appSettingsProvider);

    // If this media or episode is already downloaded, play the local file directly!
    final downloadService = ref.read(downloadServiceProvider);
    final isTv = widget.mediaItem.type == 'tv';
    final itemId = isTv
        ? 'tv_${widget.mediaItem.id}_s${season}_e$episode'
        : 'movie_${widget.mediaItem.id}';
    final downloaded = downloadService.getItem(itemId);
    if (downloaded != null &&
        downloaded.status == 'completed' &&
        downloaded.localVideoPath.isNotEmpty &&
        File(downloaded.localVideoPath).existsSync()) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DarkScope(child: PlayerScreen(
            mediaId: widget.mediaItem.id,
            title: downloaded.title,
            type: widget.mediaItem.type,
            season: season,
            episode: episode,
            posterUrl: widget.mediaItem.posterUrl,
            backdropUrl: widget.mediaItem.backdropUrl,
            localVideoPath: downloaded.localVideoPath,
            localSubtitlePath: downloaded.localSubtitlePath,
            preferredPlayer: _playerOverride,
          )),
        ),
      );
      return;
    }

    final addonService = ref.read(addonServiceProvider);
    final preferAnimeSources = await _resolvePreferAnimeSources();
    if (!mounted) return;

    var addons = addonService.enabledAddons;
    if (addons.isEmpty && !preferAnimeSources) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(text.t('no_active_addon'))));
      return;
    }

    setState(() {
      _isResolving = true;
    });

    // A source pinned in Settings wins over the one saved in watch history.
    final pinnedId = settings.preferredSourceId.trim();
    final preferredId =
        pinnedId.isNotEmpty ? pinnedId : (preferredSourceId?.trim() ?? '');
    final usePreferred = preferredId.isNotEmpty &&
        (settings.autoSelectSource || pinnedId.isNotEmpty);

    try {
      final streams = <Map<String, dynamic>>[];
      Future<List<Map<String, dynamic>>> resolveAnime() async {
        try {
          final animeResolver = ref.read(animeStreamResolverProvider);
          final animeExts = ref.read(animeExtensionsProvider);
          final jikanService = ref.read(jikanApiServiceProvider);

          AnimeItem? animeItem;
          int? parsedMalId;

          if (widget.mediaItem.id.startsWith('anime_')) {
            parsedMalId = int.tryParse(widget.mediaItem.id.replaceFirst('anime_', ''));
            if (parsedMalId != null && parsedMalId > 0) {
              animeItem = await jikanService.getAnimeDetails(parsedMalId);
            }
          }

          if (animeItem == null) {
            try {
              final searchResults = await jikanService.searchAnime(
                query: widget.mediaItem.title,
                limit: 5,
              );
              if (searchResults.isNotEmpty) {
                animeItem = searchResults.first;
              }
            } catch (_) {}
          }

          final rawTmdbId = widget.mediaItem.id.startsWith('anime_')
              ? null
              : int.tryParse(widget.mediaItem.id);

          animeItem ??= AnimeItem(
            malId: parsedMalId ?? 0,
            title: widget.mediaItem.title,
            englishTitle: widget.mediaItem.title,
            type: widget.mediaItem.type == 'movie' ? 'Movie' : 'TV',
          );

          final animeStreams = await animeResolver.resolveEpisodeStreams(
            anime: animeItem,
            episodeNumber: episode,
            seasonNumber: season,
            tmdbId: rawTmdbId,
            extensions: animeExts,
          );
          return animeStreams;
        } catch (e) {
          debugPrint('Anime resolver in MediaDetailsScreen error: $e');
          return const [];
        }
      }

      final animeFuture = preferAnimeSources ? resolveAnime() : null;
      if (addons.isNotEmpty) {
        try {
          final contentType = widget.mediaItem.type == 'tv' ? 'series' : 'movie';
          if (settings.autoSelectSource && preferredId.isEmpty && !preferAnimeSources) {
            // Auto play: start on the first good source instead of waiting
            // for every addon.
            final data = await addonService.resolveFast(
              query: widget.mediaItem.title,
              tmdbId: widget.mediaItem.id,
              contentType: contentType,
              season: season,
              episode: episode,
            );
            streams.addAll(
              (data['streams'] as List<dynamic>? ?? <dynamic>[])
                  .whereType<Map>()
                  .map((entry) => Map<String, dynamic>.from(entry)),
            );
          } else {
            await for (final progress in addonService.resolveStream(
              query: widget.mediaItem.title,
              tmdbId: widget.mediaItem.id,
              contentType: contentType,
              season: season,
              episode: episode,
              preferAnimeSources: preferAnimeSources,
            )) {
              if (mounted && progress.total > 1) {
                setState(() {
                  _resolveProgress = '${progress.finished}/${progress.total}';
                });
              }
              if (progress.done) {
                streams.addAll(progress.streams);
                break;
              }
              // Auto-play with a preferred source: go as soon as that
              // source answers instead of waiting for the slowest add-on.
              if (usePreferred &&
                  progress.streams.any((s) => s['addon_id']?.toString() == preferredId)) {
                streams.addAll(progress.streams);
                break;
              }
            }
          }
        } catch (e) {
          debugPrint('AddonService resolve error: $e');
        }
      }

      // Anime lookups (Jikan + extensions) run alongside the add-on resolve
      // instead of after it.
      if (animeFuture != null) {
        final animeStreams = await animeFuture;
        for (final s in animeStreams.reversed) {
          final url = s['url']?.toString() ?? '';
          if (url.isNotEmpty && !streams.any((existing) => existing['url'] == url)) {
            streams.insert(0, s);
          }
        }
      }

      final prioritizedStreams = _prioritizeDirectStreams(
        streams,
        preferAnimeSources,
      );

      if (!mounted) return;

      if (prioritizedStreams.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(text.t('no_stream_found'))));
        return;
      }

      final pinnedHit = pinnedId.isNotEmpty &&
          prioritizedStreams.any((s) => s['addon_id']?.toString() == pinnedId);
      if (settings.autoSelectSource || pinnedHit) {
        final preferredMirror = settings.preferredMirror.trim().toLowerCase();
        Map<String, dynamic>? selected;

        // 1. Check user preferred source first
        if (usePreferred) {
          final matchingStreams = prioritizedStreams
              .where((s) => s['addon_id']?.toString() == preferredId)
              .toList();
          if (matchingStreams.isNotEmpty) {
            if (preferredMirror.isNotEmpty && preferredMirror != 'auto') {
              for (final stream in matchingStreams) {
                final title = (stream['title'] ?? '').toString().toLowerCase();
                final provider = (stream['provider'] ?? '').toString().toLowerCase();
                final url = (stream['url'] ?? '').toString().toLowerCase();
                if (title.contains(preferredMirror) ||
                    provider.contains(preferredMirror) ||
                    url.contains(preferredMirror)) {
                  selected = stream;
                  break;
                }
              }
            }
            selected ??= matchingStreams.first;
          }
        }

        // 2. Check mirror preferences if auto source
        if (selected == null && preferredMirror.isNotEmpty && preferredMirror != 'auto') {
          for (final stream in prioritizedStreams) {
            final title = (stream['title'] ?? '').toString().toLowerCase();
            final provider = (stream['provider'] ?? '').toString().toLowerCase();
            final url = (stream['url'] ?? '').toString().toLowerCase();
            if (title.contains(preferredMirror) ||
                provider.contains(preferredMirror) ||
                url.contains(preferredMirror)) {
              selected = stream;
              break;
            }
          }
        }

        selected ??= prioritizedStreams.first;
        _playSelectedStream(
          selected,
          allStreams: prioritizedStreams,
          season: season,
          episode: episode,
          runtimeMinutes: runtimeMinutes,
        );
      } else {
        final seasonsAsync = ref.read(
          seriesSeasonsProvider(widget.mediaItem.id),
        );
        final seasons = seasonsAsync.value ?? [];
        final currentTarget = (season: season, episode: episode);
        final nextTarget = seasons.isNotEmpty
            ? _nextEpisodeTarget(seasons, currentTarget)
            : null;
        final episodeCount = seasons.isNotEmpty
            ? _episodeCountForSeason(seasons, season)
            : null;

        _showResolvedStreamsSheet(
          context,
          prioritizedStreams,
          season: season,
          episode: episode,
          runtimeMinutes: runtimeMinutes,
          nextSeasonNumber: nextTarget?.season,
          nextEpisodeNumber: nextTarget?.episode,
          totalEpisodesInSeason: episodeCount,
        );
      }
    } catch (e) {
      debugPrint('Resolve error: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(text.t('no_stream_found'))));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isResolving = false;
          _resolveProgress = null;
        });
      }
    }
  }

  void _playSelectedStream(
    Map<String, dynamic> stream, {
    List<Map<String, dynamic>>? allStreams,
    required int season,
    required int episode,
    int? runtimeMinutes,
  }) {
    final settings = ref.read(appSettingsProvider);
    final streamUrl = (stream['url'] ?? '').toString();
    final provider = (stream['provider'] ?? '').toString();
    final addonId = stream['addon_id']?.toString();
    final isDirectLink = stream['is_direct_link'] == true;

    if (streamUrl.isEmpty || !mounted) {
      return;
    }

    final seasonsAsync = ref.read(seriesSeasonsProvider(widget.mediaItem.id));
    final seasons = seasonsAsync.value ?? [];
    final currentTarget = (season: season, episode: episode);
    final nextTarget = seasons.isNotEmpty
        ? _nextEpisodeTarget(seasons, currentTarget)
        : null;
    final episodeCount = seasons.isNotEmpty
        ? _episodeCountForSeason(seasons, season)
        : null;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DarkScope(child: PlayerScreen(
          mediaId: widget.mediaItem.id,
          title: widget.mediaItem.title,
          type: widget.mediaItem.type,
          season: season,
          episode: episode,
          posterUrl: widget.mediaItem.posterUrl,
          backdropUrl: widget.mediaItem.backdropUrl,
          sourceId: addonId,
          initialStreamUrl: streamUrl,
          initialProvider: provider,
          initialIsDirectLink: isDirectLink,
          initialStreams: allStreams,
          subtitleLanguage: settings.subtitleLanguage,
          runtimeMinutes: runtimeMinutes,
          nextSeasonNumber: nextTarget?.season,
          nextEpisodeNumber: nextTarget?.episode,
          totalEpisodesInSeason: episodeCount,
          preferAnimeSources: _preferAnimeSources(),
          preferredPlayer: _playerOverride,
        )),
      ),
    );
  }

  void _showResolvedStreamsSheet(
    BuildContext context,
    List<Map<String, dynamic>> streams, {
    required int season,
    required int episode,
    int? runtimeMinutes,
    int? nextSeasonNumber,
    int? nextEpisodeNumber,
    int? totalEpisodesInSeason,
  }) {
    final text = ref.read(appTextProvider);
    final settings = ref.read(appSettingsProvider);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161822),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * 0.75,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Row(
                    children: [
                      const Icon(Icons.hub_rounded, color: Colors.redAccent, size: 24),
                      const SizedBox(width: 10),
                      Text(
                        text.t('resolved_sources'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white12),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: streams.length,
                    separatorBuilder: (buildContext, separatorIndex) =>
                        const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (itemContext, index) {
                      final stream = streams[index];
                      final provider = (stream['provider'] ?? 'Unknown').toString();
                      final quality = (stream['quality'] ?? 'Auto').toString();
                      final title = (stream['title'] ?? widget.mediaItem.title).toString();
                      final addonId = stream['addon_id']?.toString();
                      final streamUrl = (stream['url'] ?? '').toString();
                      final isDirectLink = stream['is_direct_link'] ?? true;

                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.redAccent.withValues(alpha: 0.2),
                          child: Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '$provider • $quality',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.grey.shade400, fontSize: 13),
                        ),
                        trailing: const Icon(
                          Icons.play_circle_fill,
                          color: Colors.redAccent,
                          size: 32,
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DarkScope(child: PlayerScreen(
                                mediaId: widget.mediaItem.id,
                                title: widget.mediaItem.title,
                                type: widget.mediaItem.type,
                                season: season,
                                episode: episode,
                                posterUrl: widget.mediaItem.posterUrl,
                                backdropUrl: widget.mediaItem.backdropUrl,
                                sourceId: addonId,
                                initialStreamUrl: streamUrl,
                                initialProvider: provider,
                                initialIsDirectLink: isDirectLink as bool,
                                initialStreams: streams,
                                subtitleLanguage: settings.subtitleLanguage,
                                runtimeMinutes: runtimeMinutes,
                                nextSeasonNumber: nextSeasonNumber,
                                nextEpisodeNumber: nextEpisodeNumber,
                                totalEpisodesInSeason: totalEpisodesInSeason,
                                preferAnimeSources: _preferAnimeSources(),
                                preferredPlayer: _playerOverride,
                              )),
                            ),
                          );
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

  Future<void> _showDownloadQualityPicker({
    required String title,
    required String mediaType,
    int? season,
    int? episode,
    String? episodeTitle,
  }) async {
    final text = ref.read(appTextProvider);
    final addonService = ref.read(addonServiceProvider);
    final downloadService = ref.read(downloadServiceProvider);
    final isTr = text.languageCode == 'tr';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Center(
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF1B1B26),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.cyanAccent),
              const SizedBox(height: 16),
              Text(
                isTr ? 'İndirme kaynakları taranıyor...' : 'Scanning download sources...',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );

    List<Map<String, dynamic>> streams = [];
    try {
      final data = await addonService.resolve(
        query: widget.mediaItem.title,
        tmdbId: widget.mediaItem.id,
        contentType: mediaType == 'tv' ? 'series' : 'movie',
        season: season ?? 1,
        episode: episode ?? 1,
      );
      streams = (data['streams'] as List<dynamic>? ?? <dynamic>[])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {}

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    if (streams.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isTr ? 'İndirilebilir kaynak bulunamadı.' : 'No downloadable streams found.'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.download_for_offline_rounded, color: Colors.cyanAccent, size: 22),
                        const SizedBox(width: 8),
                        Text(
                          isTr ? 'İndirme Kalitesi Seçin (IDM)' : 'Select Download Quality',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: Colors.white12),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: streams.length,
                    itemBuilder: (context, idx) {
                      final s = streams[idx];
                      final streamUrl = (s['url'] ?? '').toString();
                      final provider = (s['provider'] ?? s['name'] ?? 'Kaynak ${idx + 1}').toString();
                      final quality = _downloadQuality(s);
                      final isDirect = s['is_direct_link'] == true;

                      return Card(
                        color: Colors.white.withValues(alpha: 0.05),
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.cyanAccent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.video_file_outlined, color: Colors.cyanAccent),
                          ),
                          title: Text(
                            provider,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          ),
                          subtitle: Text(
                            'Kalite: $quality • ${isDirect ? "Doğrudan Akış" : "Harici Kaynak"}',
                            style: const TextStyle(color: Colors.white60, fontSize: 12),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.cyanAccent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              isTr ? 'İndir' : 'Download',
                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                          onTap: () async {
                            Navigator.of(ctx).pop();
                            final itemId = mediaType == 'tv'
                                ? 'tv_${widget.mediaItem.id}_s${season}_e$episode'
                                : 'movie_${widget.mediaItem.id}';
                            final downloadItem = DownloadItem(
                              id: itemId,
                              mediaId: widget.mediaItem.id,
                              title: mediaType == 'tv'
                                  ? '${widget.mediaItem.title} S0$season' 'E0$episode'
                                  : widget.mediaItem.title,
                              mediaType: mediaType,
                              season: season,
                              episode: episode,
                              episodeTitle: episodeTitle,
                              posterUrl: widget.mediaItem.posterUrl,
                              backdropUrl: widget.mediaItem.backdropUrl,
                              quality: quality,
                              streamUrl: streamUrl,
                              localVideoPath: '',
                              status: 'queued',
                              createdAt: DateTime.now(),
                              subtitleLanguage: ref.read(appSettingsProvider).subtitleLanguage,
                              headers: streamDownloadExtras(s).headers,
                              streamSubtitles: streamDownloadExtras(s).subtitles,
                            );
                            await downloadService.startDownload(downloadItem);
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(isTr
                                    ? '$title indirilmeye başlandı. Kütüphane > İndirilenler bölümünden takip edebilirsiniz.'
                                    : 'Download started for $title. Check Library > Downloads.'),
                                backgroundColor: Colors.teal,
                              ),
                            );
                          },
                        ),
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

  Future<void> _downloadEntireSeason({
    required int season,
    required List<Episode> episodes,
  }) async {
    final text = ref.read(appTextProvider);
    final isTr = text.languageCode == 'tr';
    final downloadService = ref.read(downloadServiceProvider);
    final addonService = ref.read(addonServiceProvider);

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isTr ? 'Tüm Sezonu İndir' : 'Download Entire Season'),
        content: Text(
          isTr
              ? '${widget.mediaItem.title} - Sezon $season içindeki toplam ${episodes.length} bölüm indirme sırasına eklenecek ve altyazıları otomatik indirilecek. Devam edilsin mi?'
              : 'All ${episodes.length} episodes of Season $season will be queued for download with matching subtitles. Proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isTr ? 'Vazgeç' : 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.cyanAccent,
              foregroundColor: Colors.black,
            ),
            child: Text(isTr ? 'Hepsini İndir' : 'Download All'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isTr
              ? 'Sezon $season indirme sırasına alındı. Bölümler sırayla indiriliyor.'
              : 'Season $season added to download queue.',
        ),
        backgroundColor: Colors.teal,
      ),
    );

    for (final ep in episodes) {
      if (!mounted) break;
      try {
        final data = await addonService.resolve(
          query: widget.mediaItem.title,
          tmdbId: widget.mediaItem.id,
          contentType: 'series',
          season: season,
          episode: ep.episodeNumber,
        );
        final streams = (data['streams'] as List<dynamic>? ?? <dynamic>[])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (streams.isNotEmpty) {
          final s = streams.first;
          final streamUrl = (s['url'] ?? '').toString();
          final quality = _downloadQuality(s);
          final itemId = 'tv_${widget.mediaItem.id}_s${season}_e${ep.episodeNumber}';
          final downloadItem = DownloadItem(
            id: itemId,
            mediaId: widget.mediaItem.id,
            title: '${widget.mediaItem.title} S${season}E${ep.episodeNumber}',
            mediaType: 'tv',
            season: season,
            episode: ep.episodeNumber,
            episodeTitle: ep.name,
            posterUrl: ep.stillPath ?? widget.mediaItem.posterUrl,
            backdropUrl: widget.mediaItem.backdropUrl,
            quality: quality,
            streamUrl: streamUrl,
            localVideoPath: '',
            status: 'queued',
            createdAt: DateTime.now(),
            subtitleLanguage: ref.read(appSettingsProvider).subtitleLanguage,
            headers: streamDownloadExtras(s).headers,
            streamSubtitles: streamDownloadExtras(s).subtitles,
          );
          await downloadService.startDownload(downloadItem);
        }
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final item = widget.mediaItem;
    final mediaDetailsAsync = ref.watch(
      mediaDetailsProvider('${item.type}:${item.id}'),
    );
    final mediaDetails = mediaDetailsAsync.maybeWhen(
      data: (value) => value,
      orElse: () => null,
    );
    final directorsList = mediaDetails?.directorName?.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList() ?? const <String>[];
    final creatorsList = mediaDetails?.creatorName?.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList() ?? const <String>[];
    final mediaHistoryEntries = ref
        .watch(watchHistoryEntriesProvider)
        .where((history) => history.mediaId.trim() == item.id.trim())
        .toList();
    final isTv = _normalizeType(item.type) == 'tv';
    final latestMediaProgress = _latestMediaProgress(
      mediaHistoryEntries,
      item.type,
    );
    final latestEpisodeProgress = isTv
        ? _latestEpisodeProgress(mediaHistoryEntries)
        : null;
    final tvEpisodeHistory = isTv
        ? _tvEpisodeProgressByKey(mediaHistoryEntries)
        : const <String, WatchHistory>{};
    final continueWatchingAsync = ref.watch(continueWatchingProvider);
    final continueItem = isTv
        ? _continueItemForMedia(continueWatchingAsync.value ?? const [])
        : null;
    final inLibrary = ref.watch(
      libraryProvider.select(
        (items) => items.any((libraryItem) => libraryItem.id == item.id),
      ),
    );
    final isWatched = ref.watch(
      watchedProvider.select(
        (items) => items.any((watchedItem) => watchedItem.id == item.id),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F13),
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          // Hero AppBar with double gradient
          SliverAppBar(
            expandedHeight: 320,
            pinned: true,
            backgroundColor: const Color(0xFF0F0F13),
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.backdropUrl != null || item.posterUrl != null)
                    AppNetworkImage(
                      item.backdropUrl ?? item.posterUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          const ColoredBox(color: Colors.black),
                    )
                  else
                    const ColoredBox(color: Colors.black),
                  // Top & bottom gradient overlays
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.6),
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.4),
                          const Color(0xFF0F0F13),
                        ],
                        stops: const [0.0, 0.3, 0.7, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Main Header Info
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Metadata Badges Row
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // IMDb Rating Badge
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star_rounded, color: Colors.amber, size: 16),
                            const SizedBox(width: 4),
                            Text(
                              (item.rating ?? mediaDetails?.rating)?.toStringAsFixed(1) ?? 'N/A',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Content Type Pill
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          text.t(item.type).toUpperCase(),
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      // Release Date
                      if (mediaDetails?.releaseDate != null && mediaDetails!.releaseDate!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Text(
                            mediaDetails.releaseDate!,
                            style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                      // Runtime
                      if (mediaDetails?.runtimeMinutes != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Text(
                            '${mediaDetails!.runtimeMinutes} ${text.t('minutes_suffix')}',
                            style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),

                  // Genres
                  if (mediaDetails != null && mediaDetails.genres.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: mediaDetails.genres.map((genre) {
                        return InkWell(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => CategoryMediaScreen(
                                  categoryKey: 'genre_$genre',
                                  title: genre,
                                  crossAxisCount: 3,
                                ),
                              ),
                            );
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Text(
                              genre,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade300,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Main Action Row (Library & Watched Toggles)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final added = await ref.read(libraryProvider.notifier).toggle(item);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  added ? text.t('added_to_library') : text.t('removed_from_library'),
                                ),
                              ),
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: inLibrary ? Colors.redAccent : Colors.white24,
                            ),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: Icon(
                            inLibrary ? Icons.bookmark_remove : Icons.bookmark_add_outlined,
                            color: inLibrary ? Colors.redAccent : Colors.white,
                          ),
                          label: Text(
                            inLibrary ? text.t('remove_from_library') : text.t('add_to_library'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: inLibrary ? Colors.redAccent : Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final added = await ref.read(watchedProvider.notifier).toggle(item);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  added ? text.t('added_to_watched') : text.t('removed_from_watched'),
                                ),
                              ),
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isWatched ? const Color(0xFF00E054) : Colors.white,
                            side: BorderSide(
                              color: isWatched ? const Color(0xFF00E054) : Colors.white24,
                            ),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: Icon(
                            isWatched ? Icons.check_circle : Icons.visibility_outlined,
                            color: isWatched ? const Color(0xFF00E054) : Colors.white,
                          ),
                          label: Text(
                            isWatched ? text.t('watched') : text.t('mark_as_watched'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: isWatched ? const Color(0xFF00E054) : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),                  // Movie Play Button (if Movie)
                  if (!isTv) ...[
                    const SizedBox(height: 12),
                    if (latestMediaProgress != null &&
                        (latestMediaProgress.lastPosition > 0 ||
                            latestMediaProgress.isWatched)) ...[
                      Builder(
                        builder: (context) {
                          final detailsRuntime = mediaDetails?.runtimeMinutes;
                          final movieEffectiveDuration = (latestMediaProgress.duration > 1)
                              ? latestMediaProgress.duration
                              : ((detailsRuntime != null && detailsRuntime > 0)
                                  ? detailsRuntime * 60 * 1000
                                  : 120 * 60 * 1000);
                          final movieProgressRatio = latestMediaProgress.isWatched
                              ? 1.0
                              : (latestMediaProgress.lastPosition / movieEffectiveDuration).clamp(0.0, 1.0);

                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: _isResolving
                                ? null
                                : () => _resolveAndPickSource(
                                    runtimeMinutes: mediaDetails?.runtimeMinutes,
                                  ),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            latestMediaProgress.isWatched
                                                ? Icons.check_circle_rounded
                                                : Icons.play_circle_fill_rounded,
                                            size: 16,
                                            color: latestMediaProgress.isWatched
                                                ? const Color(0xFF00E054)
                                                : Colors.redAccent,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            text.t('watch_history'),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        latestMediaProgress.isWatched
                                            ? text.t('completed')
                                            : '%${(movieProgressRatio * 100).clamp(0, 100).round()}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: latestMediaProgress.isWatched
                                              ? const Color(0xFF00E054)
                                              : Colors.redAccent,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: movieProgressRatio,
                                      minHeight: 6,
                                      backgroundColor: Colors.white10,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        latestMediaProgress.isWatched
                                            ? const Color(0xFF00E054)
                                            : Colors.redAccent,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        latestMediaProgress.isWatched
                                            ? text.t('completed')
                                            : text.t('in_progress'),
                                        style: const TextStyle(fontSize: 11, color: Colors.white60),
                                      ),
                                      if (movieEffectiveDuration > 0)
                                        Text(
                                          '${_formatDuration(latestMediaProgress.lastPosition)} / ${_formatDuration(movieEffectiveDuration)}',
                                          style: const TextStyle(fontSize: 11, color: Colors.white60, fontWeight: FontWeight.w500),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: SizedBox(
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed: _isResolving
                                  ? null
                                  : () => _resolveAndPickSource(
                                      runtimeMinutes: mediaDetails?.runtimeMinutes,
                                    ),
                              onLongPress: _isResolving
                                  ? null
                                  : () => _openWith(
                                      (player) => _resolveAndPickSource(
                                        runtimeMinutes: mediaDetails?.runtimeMinutes,
                                        preferredPlayer: player,
                                      ),
                                    ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.redAccent,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                elevation: 0,
                              ),
                              icon: _isResolving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Icon(Icons.play_arrow_rounded, size: 24),
                              label: Text(
                                _isResolving ? _resolvingLabel(text) : text.t('play_now'),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 48,
                            child: OutlinedButton.icon(
                              onPressed: () => _showDownloadQualityPicker(
                                title: widget.mediaItem.title,
                                mediaType: 'movie',
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.cyanAccent,
                                side: const BorderSide(color: Colors.cyanAccent, width: 1.5),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              icon: const Icon(Icons.download_for_offline_rounded, size: 20, color: Colors.cyanAccent),
                              label: Text(
                                text.languageCode == 'tr' ? 'İndir' : 'Download',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 20),

                  // Segmented Tabs Header
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: [
                        if (isTv) ...[
                          Expanded(
                            child: _buildSegmentTab(
                              title: text.t('episodes'),
                              isSelected: _selectedTabIndex == 0,
                              onTap: () => setState(() => _selectedTabIndex = 0),
                            ),
                          ),
                        ],
                        Expanded(
                          child: _buildSegmentTab(
                            title: text.t('overview') != 'overview' ? text.t('overview') : (text.languageCode == 'tr' ? 'Genel Bakış' : 'Overview'),
                            isSelected: isTv ? _selectedTabIndex == 1 : _selectedTabIndex == 0,
                            onTap: () => setState(() => _selectedTabIndex = isTv ? 1 : 0),
                          ),
                        ),
                        Expanded(
                          child: _buildSegmentTab(
                            title: text.languageCode == 'tr' ? 'Benzer Yapımlar' : 'Related',
                            isSelected: isTv ? _selectedTabIndex == 2 : _selectedTabIndex == 1,
                            onTap: () => setState(() => _selectedTabIndex = isTv ? 2 : 1),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Tab Contents
                  if (isTv && _selectedTabIndex == 0)
                    _buildSeasonsSection(
                      context,
                      latestEpisodeProgress: latestEpisodeProgress,
                      continueItem: continueItem,
                      tvEpisodeHistory: tvEpisodeHistory,
                      runtimeMinutes: mediaDetails?.runtimeMinutes,
                    )
                  else if ((isTv && _selectedTabIndex == 1) || (!isTv && _selectedTabIndex == 0))
                    _buildOverviewSection(
                      context,
                      item: item,
                      mediaDetails: mediaDetails,
                      directorsList: directorsList,
                      creatorsList: creatorsList,
                    )
                  else
                    _buildRelatedSection(
                      context,
                      mediaDetails: mediaDetails,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentTab({
    required String title,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? Colors.redAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.grey.shade400,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildOverviewSection(
    BuildContext context, {
    required MediaItem item,
    required MediaDetailsInfo? mediaDetails,
    required List<String> directorsList,
    required List<String> creatorsList,
  }) {
    final text = ref.watch(appTextProvider);
    final descriptionText = item.description?.trim().isNotEmpty == true
        ? item.description!.trim()
        : (mediaDetails?.description ?? '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Overview Text
        if (descriptionText.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Text(
              descriptionText,
              style: TextStyle(
                fontSize: 14,
                color: Colors.grey.shade300,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Cast & Crew Info Card
        if (mediaDetails != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Directors
                if (item.type == 'movie' && directorsList.isNotEmpty) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.movie_creation_outlined, size: 16, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: RichText(
                          text: TextSpan(
                            text: '${text.t('director')}: ',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 13),
                            children: List.generate(directorsList.length, (idx) {
                              final name = directorsList[idx];
                              return TextSpan(
                                children: [
                                  TextSpan(
                                    text: name,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.underline,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => CategoryMediaScreen(
                                              categoryKey: 'actor_$name',
                                              title: name,
                                              crossAxisCount: 3,
                                            ),
                                          ),
                                        );
                                      },
                                  ),
                                  if (idx < directorsList.length - 1)
                                    const TextSpan(text: ', ', style: TextStyle(color: Colors.white70, decoration: TextDecoration.none)),
                                ],
                              );
                            }),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                // Creators
                if (item.type == 'tv' && creatorsList.isNotEmpty) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.create_outlined, size: 16, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: RichText(
                          text: TextSpan(
                            text: '${text.t('creator')}: ',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 13),
                            children: List.generate(creatorsList.length, (idx) {
                              final name = creatorsList[idx];
                              return TextSpan(
                                children: [
                                  TextSpan(
                                    text: name,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.underline,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => CategoryMediaScreen(
                                              categoryKey: 'actor_$name',
                                              title: name,
                                              crossAxisCount: 3,
                                            ),
                                          ),
                                        );
                                      },
                                  ),
                                  if (idx < creatorsList.length - 1)
                                    const TextSpan(text: ', ', style: TextStyle(color: Colors.white70, decoration: TextDecoration.none)),
                                ],
                              );
                            }),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                // Cast Names
                if (mediaDetails.castNames.isNotEmpty) ...[
                  const Divider(color: Colors.white10, height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.people_outline, size: 16, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: RichText(
                          text: TextSpan(
                            text: '${text.t('cast')}: ',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 13),
                            children: List.generate(mediaDetails.castNames.length, (idx) {
                              final name = mediaDetails.castNames[idx];
                              return TextSpan(
                                children: [
                                  TextSpan(
                                    text: name,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontWeight: FontWeight.normal,
                                      decoration: TextDecoration.underline,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => CategoryMediaScreen(
                                              categoryKey: 'actor_$name',
                                              title: name,
                                              crossAxisCount: 3,
                                            ),
                                          ),
                                        );
                                      },
                                  ),
                                  if (idx < mediaDetails.castNames.length - 1)
                                    const TextSpan(text: ', ', style: TextStyle(color: Colors.white70, decoration: TextDecoration.none)),
                                ],
                              );
                            }),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                // Production Companies
                if (mediaDetails.productionCompanies.isNotEmpty) ...[
                  const Divider(color: Colors.white10, height: 16),
                  Text(
                    text.t('production_companies'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: mediaDetails.productionCompanies.map((company) {
                      return InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CategoryMediaScreen(
                                categoryKey: 'company_$company',
                                title: company,
                                crossAxisCount: 3,
                              ),
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.business_center_outlined, size: 11, color: Colors.grey),
                              const SizedBox(width: 4),
                              Text(company, style: const TextStyle(fontSize: 11, color: Colors.white70)),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSeasonsSection(
    BuildContext context, {
    ({int season, int episode})? latestEpisodeProgress,
    ContinueWatchItem? continueItem,
    required Map<String, WatchHistory> tvEpisodeHistory,
    int? runtimeMinutes,
  }) {
    final text = ref.watch(appTextProvider);
    final seasonsAsync = ref.watch(seriesSeasonsProvider(widget.mediaItem.id));

    return seasonsAsync.when(
      data: (seasons) {
        if (seasons.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(text.t('no_seasons'), style: const TextStyle(color: Colors.white60)),
            ),
          );
        }

        final continueTarget = _resolveContinueTarget(
          seasons,
          continueItem: continueItem,
          latestEpisodeProgress: latestEpisodeProgress,
        );
        final previousTarget = _previousEpisodeTarget(seasons, continueTarget);
        final nextTarget = _nextEpisodeTarget(seasons, continueTarget);
        final continueHistory = tvEpisodeHistory[_episodeHistoryKey(
          continueTarget.season,
          continueTarget.episode,
        )];
        final shouldAdvanceToNextEpisode = continueHistory?.isWatched == true && nextTarget != null;
        final primaryTarget = shouldAdvanceToNextEpisode ? nextTarget : continueTarget;
        _prefetchSources(primaryTarget.season, primaryTarget.episode);
        final primaryHistory = tvEpisodeHistory[_episodeHistoryKey(
          primaryTarget.season,
          primaryTarget.episode,
        )];
        final primaryWatched = primaryHistory?.isWatched ?? false;
        final continueRuntimeMs = (runtimeMinutes != null && runtimeMinutes > 0)
            ? runtimeMinutes * 60 * 1000
            : 45 * 60 * 1000;
        final primaryDuration = (primaryHistory != null && primaryHistory.duration > 0)
            ? primaryHistory.duration
            : continueRuntimeMs;
        final primaryProgressRatio = primaryWatched
            ? 1.0
            : ((primaryHistory != null && primaryDuration > 0)
                ? (primaryHistory.lastPosition / primaryDuration).clamp(0.0, 1.0)
                : 0.0);
        final primaryLabel = shouldAdvanceToNextEpisode
            ? text.t('next_episode')
            : (primaryProgressRatio > 0 ? text.t('in_progress') : text.t('last_watched_episode'));

        _selectedSeason ??= continueTarget.season;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Continue Watching Box
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            primaryWatched
                                ? Icons.check_circle_rounded
                                : (primaryProgressRatio > 0
                                    ? Icons.play_circle_fill_rounded
                                    : Icons.play_arrow_rounded),
                            size: 16,
                            color: primaryWatched
                                ? const Color(0xFF00E054)
                                : Colors.redAccent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$primaryLabel: S${primaryTarget.season}:E${primaryTarget.episode}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      if (primaryWatched)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF00E054).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            text.t('completed'),
                            style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xFF00E054),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        )
                      else if (primaryProgressRatio > 0)
                        Text(
                          '%${(primaryProgressRatio * 100).round()}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.redAccent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: primaryWatched ? 1.0 : primaryProgressRatio,
                      minHeight: 6,
                      backgroundColor: Colors.white10,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        primaryWatched
                            ? const Color(0xFF00E054)
                            : Colors.redAccent,
                      ),
                    ),
                  ),
                  if (primaryHistory != null &&
                      primaryHistory.duration > 0 &&
                      !primaryWatched &&
                      primaryProgressRatio > 0) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${_formatDuration(primaryHistory.lastPosition)} / ${_formatDuration(primaryHistory.duration)}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.white54,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      if (previousTarget != null) ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _isResolving
                                ? null
                                : () => _resolveAndPickSource(
                                    season: previousTarget.season,
                                    episode: previousTarget.episode,
                                    preferredSourceId: continueItem?.baseHistory.sourceId,
                                    runtimeMinutes: runtimeMinutes,
                                  ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white24),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.skip_previous, size: 16),
                            label: Text(
                              text.t('watch_previous_episode'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          onPressed: _isResolving
                              ? null
                              : () => _resolveAndPickSource(
                                  season: primaryTarget.season,
                                  episode: primaryTarget.episode,
                                  preferredSourceId: continueItem?.baseHistory.sourceId,
                                  runtimeMinutes: runtimeMinutes,
                                ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.redAccent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            elevation: 0,
                          ),
                          icon: _isResolving
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.play_arrow_rounded, size: 18),
                          label: Text(
                            _isResolving ? _resolvingLabel(text) : text.t('play_now'),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                      ),
                      if (nextTarget != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _isResolving
                                ? null
                                : () => _resolveAndPickSource(
                                    season: nextTarget.season,
                                    episode: nextTarget.episode,
                                    preferredSourceId: continueItem?.baseHistory.sourceId,
                                    runtimeMinutes: runtimeMinutes,
                                  ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white24),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.skip_next, size: 16),
                            label: Text(
                              text.t('watch_next_episode'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Highest Rated IMDb Episode Banner
            ref.watch(highestRatedEpisodeProvider(widget.mediaItem.id)).maybeWhen(
              data: (info) {
                if (info == null) return const SizedBox.shrink();
                return Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  child: InkWell(
                    onTap: () => _scrollToEpisode(info.seasonNumber, info.episode.episodeNumber),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.amber.withValues(alpha: 0.15),
                            Colors.amber.withValues(alpha: 0.05),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.star_rounded, color: Colors.amber, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  text.languageCode == 'tr' ? 'En Yüksek IMDb\'li Bölüm' : 'Highest Rated Episode',
                                  style: const TextStyle(fontSize: 11, color: Colors.amber, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  'S${info.seasonNumber}:E${info.episode.episodeNumber} - ${info.episode.name}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.amber,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              info.episode.voteAverage?.toStringAsFixed(1) ?? 'N/A',
                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
              orElse: () => const SizedBox.shrink(),
            ),

            // Horizontal Season Selector Pills
            SizedBox(
              height: 38,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: seasons.length,
                itemBuilder: (context, index) {
                  final season = seasons[index];
                  final isSelected = season.seasonNumber == _selectedSeason;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(season.name.isNotEmpty ? season.name : 'Sezon ${season.seasonNumber}'),
                      selected: isSelected,
                      selectedColor: Colors.redAccent,
                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                      side: BorderSide(
                        color: isSelected ? Colors.redAccent : Colors.white12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      labelStyle: TextStyle(
                        color: isSelected ? Colors.white : Colors.grey.shade400,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        fontSize: 12,
                      ),
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            _selectedSeason = season.seasonNumber;
                          });
                        }
                      },
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 16),

            // Episode List
            if (_selectedSeason != null)
              _buildEpisodesSection(
                context,
                _selectedSeason!,
                latestEpisodeProgress: latestEpisodeProgress,
                tvEpisodeHistory: tvEpisodeHistory,
                runtimeMinutes: runtimeMinutes,
              ),
          ],
        );
      },
      loading: () => const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
      error: (error, _) => Text('${text.t('resolve_failed')}: $error'),
    );
  }

  Widget _buildEpisodesSection(
    BuildContext context,
    int seasonNumber, {
    ({int season, int episode})? latestEpisodeProgress,
    required Map<String, WatchHistory> tvEpisodeHistory,
    int? runtimeMinutes,
  }) {
    final text = ref.watch(appTextProvider);
    final episodesAsync = ref.watch(
      seasonEpisodesProvider('${widget.mediaItem.id}_$seasonNumber'),
    );

    return episodesAsync.when(
      data: (episodes) {
        if (episodes.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Text(text.t('no_episodes'), style: const TextStyle(color: Colors.white60)),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    text.languageCode == 'tr'
                        ? 'Sezon $seasonNumber Bölümleri (${episodes.length})'
                        : 'Season $seasonNumber Episodes (${episodes.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Colors.white,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _downloadEntireSeason(
                      season: seasonNumber,
                      episodes: episodes,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.cyanAccent,
                      side: const BorderSide(color: Colors.cyanAccent),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(
                      Icons.download_for_offline_rounded,
                      size: 16,
                      color: Colors.cyanAccent,
                    ),
                    label: Text(
                      text.languageCode == 'tr'
                          ? 'Tüm Sezonu İndir'
                          : 'Download Season',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: episodes.length.clamp(0, _episodeLimit),
              itemBuilder: (itemContext, index) {
                final episode = episodes[index];
                final episodeRuntimeMinutes = episode.runtimeMinutes ?? runtimeMinutes;
                final episodeHistory = tvEpisodeHistory[_episodeHistoryKey(
                  seasonNumber,
                  episode.episodeNumber,
                )];
                final isEpisodeWatched = episodeHistory?.isWatched == true;
                final hasProgress = episodeHistory != null &&
                    (episodeHistory.lastPosition > 0 || isEpisodeWatched);
                final episodeEffectiveDuration = (episodeHistory != null && episodeHistory.duration > 0)
                    ? episodeHistory.duration
                    : ((episodeRuntimeMinutes != null && episodeRuntimeMinutes > 0)
                        ? episodeRuntimeMinutes * 60 * 1000
                        : 45 * 60 * 1000);
                final episodeProgressRatio = isEpisodeWatched
                    ? 1.0
                    : ((episodeHistory != null && episodeEffectiveDuration > 0)
                        ? (episodeHistory.lastPosition / episodeEffectiveDuration).clamp(0.0, 1.0)
                        : 0.0);
                final bool isAired = episode.isAired;
                final isHighlighted = episode.episodeNumber == _highlightedEpisodeNumber;

                return Container(
                  key: _episodeKeys.putIfAbsent(episode.episodeNumber, () => GlobalKey()),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: isHighlighted
                        ? Colors.amber.withValues(alpha: 0.15)
                        : Colors.white.withValues(alpha: 0.03),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isHighlighted ? Colors.amber : Colors.white10,
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 100,
                        height: 60,
                        child: Stack(
                          fit: StackFit.expand,
                          alignment: Alignment.center,
                          children: [
                            episode.stillPath != null
                                ? AppNetworkImage(
                                    episode.stillPath!,
                                    fit: BoxFit.cover,
                                    errorBuilder: (buildContext, error, stackTrace) =>
                                        const ColoredBox(
                                          color: Colors.white10,
                                          child: Icon(Icons.movie, color: Colors.grey),
                                        ),
                                  )
                                : const ColoredBox(
                                    color: Colors.white10,
                                    child: Icon(Icons.movie, color: Colors.grey),
                                  ),
                            if (isAired)
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.5),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    title: Text(
                      '${episode.episodeNumber}. ${episode.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isAired ? Colors.white : Colors.white38,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (episode.voteAverage != null && episode.voteAverage! > 0) ...[
                              const Icon(Icons.star_rounded, color: Colors.amber, size: 14),
                              const SizedBox(width: 2),
                              Text(
                                episode.voteAverage!.toStringAsFixed(1),
                                style: const TextStyle(fontSize: 11, color: Colors.amber, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (episodeRuntimeMinutes != null && episodeRuntimeMinutes > 0)
                              Text(
                                '$episodeRuntimeMinutes dk',
                                style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                              ),
                          ],
                        ),
                        if (!isAired && episode.airDate != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              '${text.t('airs_on')}: ${episode.formattedAirDate}',
                              style: const TextStyle(fontSize: 11, color: Colors.orangeAccent, fontWeight: FontWeight.w500),
                            ),
                          ),
                        if (hasProgress && episodeProgressRatio > 0) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: LinearProgressIndicator(
                                    value: episodeProgressRatio,
                                    minHeight: 3,
                                    backgroundColor: Colors.white10,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      isEpisodeWatched
                                          ? const Color(0xFF00E054)
                                          : Colors.redAccent,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                isEpisodeWatched
                                    ? text.t('completed')
                                    : '%${(episodeProgressRatio * 100).round()}',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isEpisodeWatched
                                      ? const Color(0xFF00E054)
                                      : Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isAired)
                          IconButton(
                            icon: const Icon(
                              Icons.download_for_offline_outlined,
                              size: 20,
                              color: Colors.cyanAccent,
                            ),
                            tooltip: text.languageCode == 'tr'
                                ? 'Bölümü İndir (IDM)'
                                : 'Download Episode',
                            onPressed: () => _showDownloadQualityPicker(
                              title: '${widget.mediaItem.title} S${seasonNumber}E${episode.episodeNumber} - ${episode.name}',
                              mediaType: 'tv',
                              season: seasonNumber,
                              episode: episode.episodeNumber,
                              episodeTitle: episode.name,
                            ),
                          ),
                        Tooltip(
                          message: isEpisodeWatched
                              ? (text.languageCode == 'tr' ? 'İzlemedim olarak işaretle' : 'Mark as unwatched')
                              : (text.languageCode == 'tr' ? 'İzledim olarak işaretle' : 'Mark as watched'),
                          child: InkWell(
                            onTap: () {
                              _toggleEpisodeWatched(
                                season: seasonNumber,
                                episodeNumber: episode.episodeNumber,
                                isCurrentlyWatched: isEpisodeWatched,
                                tvEpisodeHistory: tvEpisodeHistory,
                              );
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Padding(
                              padding: const EdgeInsets.all(6.0),
                              child: Icon(
                                isEpisodeWatched
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: isEpisodeWatched
                                    ? const Color(0xFF00E054)
                                    : Colors.white30,
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    onTap: (!isAired || _isResolving)
                        ? null
                        : () => _resolveAndPickSource(
                            season: seasonNumber,
                            episode: episode.episodeNumber,
                            runtimeMinutes: episodeRuntimeMinutes,
                          ),
                    onLongPress: (!isAired || _isResolving)
                        ? null
                        : () => _openWith(
                            (player) => _resolveAndPickSource(
                              season: seasonNumber,
                              episode: episode.episodeNumber,
                              runtimeMinutes: episodeRuntimeMinutes,
                              preferredPlayer: player,
                            ),
                          ),
                  ),
                );
              },
            ),
            if (episodes.length > _episodeLimit)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: FilledButton.tonalIcon(
                    onPressed: () => setState(() => _episodeLimit += _episodePage),
                    icon: const Icon(Icons.expand_more_rounded),
                    label: Text(
                      '${text.t('show_more')} (${episodes.length - _episodeLimit})',
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      loading: () => const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
      error: (error, _) => Text('${text.t('resolve_failed')}: $error'),
    );
  }

  Widget _buildRelatedSection(
    BuildContext context, {
    required MediaDetailsInfo? mediaDetails,
  }) {
    final text = ref.watch(appTextProvider);

    if (mediaDetails == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final hasSequels = mediaDetails.relatedItems.isNotEmpty;
    final hasRecs = mediaDetails.recommendations.isNotEmpty;

    if (!hasSequels && !hasRecs) {
      return Container(
        padding: const EdgeInsets.all(20),
        alignment: Alignment.center,
        child: Text(
          text.languageCode == 'tr' ? 'Benzer içerik bulunamadı' : 'No related media found',
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasSequels) ...[
          Text(
            text.languageCode == 'tr' ? 'Devam Filmleri & Spin-off\'lar' : 'Sequels & Spin-offs',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: mediaDetails.relatedItems.length,
              itemBuilder: (context, index) {
                final rel = mediaDetails.relatedItems[index];
                return _buildRelatedCard(context, rel);
              },
            ),
          ),
          const SizedBox(height: 20),
        ],
        if (hasRecs) ...[
          Text(
            text.languageCode == 'tr' ? 'Benzer Yapımlar' : 'Similar Recommendations',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: mediaDetails.recommendations.length,
              itemBuilder: (context, index) {
                final rec = mediaDetails.recommendations[index];
                return _buildRelatedCard(context, rec);
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRelatedCard(BuildContext context, MediaItem item) {
    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DarkScope(child: MediaDetailsScreen(mediaItem: item)),
          ),
        );
      },
      child: Container(
        width: 130,
        margin: const EdgeInsets.only(right: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    item.posterUrl != null
                        ? AppNetworkImage(
                            item.posterUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                const ColoredBox(color: Colors.white10),
                          )
                        : const ColoredBox(
                            color: Colors.white10,
                            child: Center(child: Icon(Icons.movie, color: Colors.grey)),
                          ),
                    if (item.rating != null && item.rating! > 0)
                      Positioned(
                        bottom: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: Colors.amber, size: 12),
                              const SizedBox(width: 2),
                              Text(
                                item.rating!.toStringAsFixed(1),
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}
