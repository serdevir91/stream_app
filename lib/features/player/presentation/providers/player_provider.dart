import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/subtitles/online_subtitle_repository.dart';
import '../../domain/entities/watch_history.dart';
import '../../data/repositories/watch_history_repository.dart';
import '../../../search/presentation/providers/search_provider.dart';
import '../../../search/domain/entities/media_item.dart';

final watchHistoryRepositoryProvider = Provider<WatchHistoryRepository>((ref) {
  return WatchHistoryRepository();
});

final onlineSubtitleRepositoryProvider = Provider<OnlineSubtitleRepository>((
  ref,
) {
  final token = ref.watch(appSettingsProvider.select((s) => s.tmdbAccessToken));
  final wyzie = ref.watch(appSettingsProvider.select((s) => s.wyzieApiKey));
  return OnlineSubtitleRepository(
    Dio(),
    tmdbAccessToken: token,
    wyzieApiKey: wyzie,
  );
});

final watchHistoryChangesProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(watchHistoryRepositoryProvider);
  return repo.watchChanges();
});

final continueWatchingProvider = FutureProvider<List<ContinueWatchItem>>((ref) async {
  ref.watch(watchHistoryChangesProvider);
  final repo = ref.watch(watchHistoryRepositoryProvider);
  final items = repo
      .getContinueWatchingItems()
      .where((i) => !i.baseHistory.mediaId.startsWith('open:'))
      .toList();

  final searchRepo = ref.watch(searchRepositoryProvider);

  // Items that need an "has the next episode aired?" check run in parallel;
  // one after another this took a round trip per series.
  Future<ContinueWatchItem?> check(ContinueWatchItem item) async {
    if (item.baseHistory.mediaType != 'tv' || !item.startFromBeginning) {
      return item;
    }
    try {
      final episodes = await searchRepo.getSeasonEpisodes(
        item.baseHistory.mediaId,
        item.targetSeason,
      );
      final nextEp = episodes.firstWhere(
        (e) => e.episodeNumber == item.targetEpisode,
        orElse: () => Episode(episodeNumber: -1, name: '', airDate: '9999-12-31'),
      );
      if (nextEp.episodeNumber != -1) {
        return nextEp.isAired ? item : null;
      }
      // Not in this season: roll over to the next season's first episode.
      final seasons = await searchRepo.getSeriesSeasons(item.baseHistory.mediaId);
      final currentSeasonIndex =
          seasons.indexWhere((s) => s.seasonNumber == item.targetSeason);
      if (currentSeasonIndex == -1 || currentSeasonIndex + 1 >= seasons.length) {
        return null;
      }
      final nextSeason = seasons[currentSeasonIndex + 1];
      final nextSeasonEpisodes = await searchRepo.getSeasonEpisodes(
        item.baseHistory.mediaId,
        nextSeason.seasonNumber,
      );
      final firstEp = nextSeasonEpisodes.firstWhere(
        (e) => e.episodeNumber == 1,
        orElse: () => Episode(episodeNumber: -1, name: '', airDate: '9999-12-31'),
      );
      if (firstEp.episodeNumber == -1 || !firstEp.isAired) return null;
      return ContinueWatchItem(
        baseHistory: item.baseHistory,
        targetSeason: nextSeason.seasonNumber,
        targetEpisode: 1,
        startFromBeginning: true,
      );
    } catch (_) {
      // Offline or TMDB error: keep the item so it does not disappear.
      return item;
    }
  }

  final checked = await Future.wait(items.map(check));
  final filteredItems = checked.whereType<ContinueWatchItem>().toList();
  return filteredItems;
});

final watchHistoryEntriesProvider = Provider<List<WatchHistory>>((ref) {
  ref.watch(watchHistoryChangesProvider);
  final repo = ref.watch(watchHistoryRepositoryProvider);
  return repo.getAllHistory();
});
