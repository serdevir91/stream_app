import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/tmdb_cache_interceptor.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../domain/entities/media_item.dart';
import '../../data/repositories/search_repository.dart';
import '../../../player/presentation/providers/player_provider.dart';
import '../../../library/presentation/providers/watched_provider.dart';

/// One Dio for TMDB with sane timeouts and a 6 h response cache.
final Dio _sharedDio = Dio(
  BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 15),
  ),
)..interceptors.add(TmdbCacheInterceptor());

final dioProvider = Provider<Dio>((ref) => _sharedDio);

final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  final dio = ref.watch(dioProvider);
  // Only token and language change what TMDB returns. Watching all settings
  // rebuilt this repository, and refetched every home row, on any save.
  final token = ref.watch(appSettingsProvider.select((s) => s.tmdbAccessToken));
  final language = ref.watch(appSettingsProvider.select((s) => s.appLanguage));
  final tmdbLanguage = language == 'en' ? 'en-US' : 'tr-TR';
  return SearchRepository(
    dio,
    tmdbAccessToken: token,
    tmdbLanguage: tmdbLanguage,
  );
});

/// Raw TMDB details. Kept apart from the watched filter below so a change in
/// watch history does not refetch and re-decode the whole details payload.
final _mediaDetailsRawProvider =
    FutureProvider.family<MediaDetailsInfo?, String>((ref, mediaKey) async {
  final repo = ref.watch(searchRepositoryProvider);
  final parts = mediaKey.split(':');
  if (parts.length < 2) {
    return null;
  }
  final mediaType = parts.first;
  final mediaId = parts.sublist(1).join(':');
  return repo.getMediaDetails(mediaId, mediaType);
});

final mediaDetailsProvider = FutureProvider.family<MediaDetailsInfo?, String>((
  ref,
  mediaKey,
) async {
  final details = await ref.watch(_mediaDetailsRawProvider(mediaKey).future);
  if (details == null) return null;

  // Reactively rebuild when watched lists change
  ref.watch(watchHistoryChangesProvider);
  ref.watch(watchedChangesProvider);

  final history = ref.read(watchHistoryRepositoryProvider).getAllHistory();
  final manuallyWatched = ref.read(watchedRepositoryProvider).getItems();

  final watchedIds = <String>{};
  for (final h in history) {
    watchedIds.add(h.mediaId);
  }
  for (final m in manuallyWatched) {
    watchedIds.add(m.id);
  }

  final filteredRelated = details.relatedItems
      .where((item) => !watchedIds.contains(item.id))
      .toList();

  final filteredRecs = details.recommendations
      .where((item) => !watchedIds.contains(item.id))
      .toList();

  return details.copyWith(
    relatedItems: filteredRelated,
    recommendations: filteredRecs,
  );
});

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) {
    state = query.trim();
  }
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

class RecentSearchesNotifier extends Notifier<List<String>> {
  static const int _maxItems = 8;

  @override
  List<String> build() => const [];

  void addQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return;
    }

    final next = <String>[trimmed];
    for (final item in state) {
      if (item.toLowerCase() != trimmed.toLowerCase()) {
        next.add(item);
      }
      if (next.length >= _maxItems) {
        break;
      }
    }
    state = next;
  }

  void clear() {
    state = const [];
  }
}

final recentSearchesProvider =
    NotifierProvider<RecentSearchesNotifier, List<String>>(
      RecentSearchesNotifier.new,
    );

final searchResultsProvider = FutureProvider<List<MediaItem>>((ref) async {
  final query = ref.watch(searchQueryProvider).trim();

  if (query.isEmpty) return [];

  final repository = ref.watch(searchRepositoryProvider);
  return repository.search(query);
});

final mixedRecommendationsProvider = FutureProvider<List<MediaItem>>((
  ref,
) async {
  final repo = ref.watch(searchRepositoryProvider);
  final token = ref
      .watch(appSettingsProvider.select((s) => s.tmdbAccessToken))
      .trim();

  // Watch history and manually watched changes to reactively update recommendations
  ref.watch(watchHistoryChangesProvider);
  ref.watch(watchedChangesProvider);

  final history = ref.read(watchHistoryRepositoryProvider).getAllHistory();
  final manuallyWatched = ref.read(watchedRepositoryProvider).getItems();

  final watchedIds = <String>{};
  for (final h in history) {
    watchedIds.add(h.mediaId);
  }
  for (final m in manuallyWatched) {
    watchedIds.add(m.id);
  }

  final mixed = <MediaItem>[];
  if (token.isEmpty) {
    final localMovies = await repo.getLatestVidSrcMovies(page: 1);
    final localSeries = await repo.getLatestVidSrcSeries(page: 1);
    mixed.addAll(_alternateMerge(localMovies, localSeries));
  } else {
    final responses = await Future.wait([
      repo.getTrendingMovies(),
      repo.getTrendingSeries(),
      repo.getLatestVidSrcMovies(page: 1),
      repo.getLatestVidSrcSeries(page: 1),
    ]);

    final trendingMovies = responses[0];
    final trendingSeries = responses[1];
    final latestMovies = responses[2];
    final latestSeries = responses[3];

    mixed.addAll(_alternateMerge(trendingMovies, trendingSeries));
    mixed.addAll(_alternateMerge(latestMovies, latestSeries));
  }

  final filtered = mixed.where((item) => !watchedIds.contains(item.id)).toList();
  return _dedupeAndLimit(filtered, 40);
});

List<MediaItem> _alternateMerge(
  List<MediaItem> movies,
  List<MediaItem> series,
) {
  final merged = <MediaItem>[];
  final maxLen = movies.length > series.length ? movies.length : series.length;
  for (var i = 0; i < maxLen; i++) {
    if (i < movies.length) {
      merged.add(movies[i]);
    }
    if (i < series.length) {
      merged.add(series[i]);
    }
  }
  return merged;
}

List<MediaItem> _dedupeAndLimit(List<MediaItem> items, int limit) {
  final seen = <String>{};
  final result = <MediaItem>[];
  for (final item in items) {
    if (item.id.isEmpty) {
      continue;
    }
    final key = '${item.type}:${item.id}';
    if (!seen.add(key)) {
      continue;
    }
    result.add(item);
    if (result.length >= limit) {
      break;
    }
  }
  return result;
}

final seriesSeasonsProvider = FutureProvider.family<List<Season>, String>((
  ref,
  seriesId,
) async {
  final repo = ref.watch(searchRepositoryProvider);
  return repo.getSeriesSeasons(seriesId);
});

final seasonEpisodesProvider = FutureProvider.family<List<Episode>, String>((
  ref,
  args,
) async {
  final parts = args.split('_');
  final seriesId = parts[0];
  final seasonNumber = int.parse(parts[1]);
  final repo = ref.watch(searchRepositoryProvider);
  return repo.getSeasonEpisodes(seriesId, seasonNumber);
});

class HighestRatedEpisodeInfo {
  final Episode episode;
  final int seasonNumber;

  HighestRatedEpisodeInfo(this.episode, this.seasonNumber);
}

final highestRatedEpisodeProvider = FutureProvider.family<HighestRatedEpisodeInfo?, String>((
  ref,
  seriesId,
) async {
  final repo = ref.watch(searchRepositoryProvider);
  final seasons = await repo.getSeriesSeasons(seriesId);
  if (seasons.isEmpty) return null;

  final List<List<Episode>> episodesLists = await Future.wait(
    seasons.map((s) => repo.getSeasonEpisodes(seriesId, s.seasonNumber)),
  );

  Episode? bestEpisode;
  int bestSeasonNumber = 1;

  for (var i = 0; i < seasons.length; i++) {
    final seasonNum = seasons[i].seasonNumber;
    final episodes = episodesLists[i];
    for (final ep in episodes) {
      if (ep.voteAverage != null && ep.voteAverage! > 0) {
        if (bestEpisode == null || ep.voteAverage! > bestEpisode.voteAverage!) {
          bestEpisode = ep;
          bestSeasonNumber = seasonNum;
        }
      }
    }
  }

  if (bestEpisode != null) {
    return HighestRatedEpisodeInfo(bestEpisode, bestSeasonNumber);
  }
  return null;
});

