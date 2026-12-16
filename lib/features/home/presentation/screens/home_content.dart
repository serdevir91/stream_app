import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/tmdb_instructions_dialog.dart';
import '../../../../core/theme/theme_x.dart';
import '../../../../core/widgets/app_network_image.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../discover/presentation/screens/discover_screen.dart';
import '../../../library/presentation/providers/library_provider.dart';
import '../../../player/data/repositories/watch_history_repository.dart';
import '../../../player/domain/entities/watch_history.dart';
import '../../../player/presentation/providers/player_provider.dart';
import '../../../player/presentation/screens/player_screen.dart';
import '../../../search/domain/entities/media_item.dart';
import '../../../search/presentation/screens/media_details_screen.dart';
import '../providers/home_provider.dart';
import 'category_media_screen.dart';

/// Home tab: featured hero, continue watching, my list, then the user's
/// category rails. Each section watches only its own provider, so a change
/// in one (say, watch progress) does not rebuild the others, and category
/// rails fetch only when scrolled near.
class HomeContent extends ConsumerWidget {
  const HomeContent({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final categories =
        ref.watch(appSettingsProvider.select((s) => s.homeCategories));
    final hasToken = ref.watch(
      appSettingsProvider.select((s) => s.tmdbAccessToken.trim().isNotEmpty),
    );

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(featuredWeeklyProvider);
          ref.invalidate(continueWatchingProvider);
          for (final key in categories) {
            _invalidateCategory(ref, key);
          }
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              snap: true,
              titleSpacing: 16,
              title: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: context.cs.primary,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(Icons.play_arrow_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Text(text.t('app_name')),
                ],
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.explore_outlined),
                  tooltip: text.t('discover'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const DarkScope(child: DiscoverScreen()),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
            if (!hasToken) const SliverToBoxAdapter(child: _TokenBanner()),
            const SliverToBoxAdapter(child: _FeaturedHero()),
            const SliverToBoxAdapter(child: _ContinueWatchingSection()),
            const SliverToBoxAdapter(child: _MyListSection()),
            SliverList.builder(
              itemCount: categories.length,
              itemBuilder: (context, index) =>
                  _CategoryRail(categoryKey: categories[index]),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 28)),
          ],
        ),
      ),
    );
  }
}

void _invalidateCategory(WidgetRef ref, String key) {
  final provider = _categoryProvider(key);
  if (provider != null) ref.invalidate(provider);
}

FutureProvider<List<MediaItem>>? _categoryProvider(String key) {
  if (key.startsWith('studio_')) {
    return studioMediaProvider(key.replaceFirst('studio_', ''));
  }
  return switch (key) {
    'recommended_for_you' => recommendedForYouProvider,
    'trending_movies' => trendingMoviesProvider,
    'trending_series' => trendingSeriesProvider,
    'animation_movies' => animationMoviesProvider,
    'anime_series' => animeSeriesProvider,
    'anime_movies' => animeMoviesProvider,
    'top_rated_anime' => topRatedAnimeProvider,
    'horror_movies' => horrorMoviesProvider,
    'drama_movies' => dramaMoviesProvider,
    'thriller_movies' => thrillerMoviesProvider,
    'classic_movies' => classicsProvider,
    'western_movies' => westernProvider,
    'movies_1950s' => movies1950sProvider,
    'movies_1960s' => movies1960sProvider,
    'movies_1970s' => movies1970sProvider,
    'movies_1980s' => movies1980sProvider,
    _ => null,
  };
}

void _openDetails(BuildContext context, MediaItem item) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => DarkScope(child: MediaDetailsScreen(mediaItem: item)),
    ),
  );
}

void _openPlayer(
  BuildContext context,
  WidgetRef ref,
  MediaItem item, {
  String? sourceId,
  int season = 1,
  int episode = 1,
}) {
  final settings = ref.read(appSettingsProvider);
  // A source pinned in Settings wins over the one saved in history.
  final pinned = settings.preferredSourceId.trim();
  final effectiveSourceId = pinned.isNotEmpty ? pinned : (sourceId ?? '').trim();
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => DarkScope(
        child: PlayerScreen(
          mediaId: item.id,
          title: item.title,
          type: item.type,
          season: season,
          episode: episode,
          posterUrl: item.posterUrl,
          backdropUrl: item.backdropUrl,
          sourceId: effectiveSourceId.isEmpty ? null : effectiveSourceId,
          subtitleLanguage: settings.subtitleLanguage,
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Featured hero
// ---------------------------------------------------------------------------

class _FeaturedHero extends ConsumerStatefulWidget {
  const _FeaturedHero();

  @override
  ConsumerState<_FeaturedHero> createState() => _FeaturedHeroState();
}

class _FeaturedHeroState extends ConsumerState<_FeaturedHero> {
  final PageController _controller = PageController();
  final ValueNotifier<int> _page = ValueNotifier(0);
  Timer? _timer;
  int _count = 0;

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    _page.dispose();
    super.dispose();
  }

  void _syncTimer(int count) {
    if (count == _count && (_timer != null || count <= 1)) return;
    _count = count;
    _timer?.cancel();
    _timer = null;
    if (count <= 1) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      // Skip while the tab is hidden or the user is dragging.
      if (!mounted || !_controller.hasClients || !TickerMode.valuesOf(context).enabled) {
        return;
      }
      if (_controller.position.isScrollingNotifier.value) return;
      final next = ((_controller.page?.round() ?? 0) + 1) % _count;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(featuredWeeklyProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 700;
    final height = wide ? (width * 0.36).clamp(320.0, 480.0) : width * 0.62 + 96;

    return async.when(
      loading: () => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: SkeletonBox(height: height, radius: 20),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (items) {
        final usable = items
            .where((i) => (i.backdropUrl ?? i.posterUrl ?? '').isNotEmpty)
            .take(10)
            .toList();
        _syncTimer(usable.length);
        if (usable.isEmpty) return const SizedBox.shrink();
        return Column(
          children: [
            SizedBox(
              height: height,
              child: PageView.builder(
                controller: _controller,
                itemCount: usable.length,
                onPageChanged: (i) => _page.value = i,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: _HeroCard(item: usable[index], wide: wide),
                ),
              ),
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<int>(
              valueListenable: _page,
              builder: (context, page, _) => Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < usable.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == page ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == page ? context.cs.primary : context.line,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HeroCard extends ConsumerWidget {
  const _HeroCard({required this.item, required this.wide});

  final MediaItem item;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final hasBackdrop = (item.backdropUrl ?? '').isNotEmpty;
    final image = hasBackdrop
        ? tmdbSized(item.backdropUrl, wide ? 'w1280' : 'w780')
        : tmdbSized(item.posterUrl, 'w500');

    return GestureDetector(
      onTap: () => _openDetails(context, item),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AppNetworkImage(
              image,
              fit: BoxFit.cover,
              alignment: hasBackdrop ? Alignment.center : Alignment.topCenter,
              errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black45),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.35, 1],
                  colors: [Colors.transparent, Color(0xE6000000)],
                ),
              ),
            ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _Chip(item.type == 'tv' ? text.t('series') : text.t('movie')),
                      if ((item.rating ?? 0) > 0) ...[
                        const SizedBox(width: 6),
                        RatingBadge(item.rating!),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: wide ? 30 : 22,
                      fontWeight: FontWeight.w900,
                      height: 1.1,
                      letterSpacing: -0.4,
                    ),
                  ),
                  if (wide && (item.description ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: 560,
                      child: Text(
                        item.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.35),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: () => _openPlayer(context, ref, item),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(text.t('play_now')),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          minimumSize: const Size(0, 42),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => _openDetails(context, item),
                        icon: const Icon(Icons.info_outline_rounded, size: 19),
                        label: Text(text.t('details')),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white54),
                          minimumSize: const Size(0, 42),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Continue watching
// ---------------------------------------------------------------------------

class _ContinueWatchingSection extends ConsumerWidget {
  const _ContinueWatchingSection();

  MediaItem _toMedia(WatchHistory h) => MediaItem(
        id: h.mediaId,
        title: h.title,
        type: h.mediaType,
        posterUrl: h.posterUrl,
        backdropUrl: h.backdropUrl,
      );

  Future<void> _remove(BuildContext context, WidgetRef ref, WatchHistory h) async {
    final text = ref.read(appTextProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(text.t('remove_from_continue')),
        content: Text(text.t('remove_from_continue_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(text.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(text.t('remove_button'))),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(watchHistoryRepositoryProvider).deleteProgress(h.mediaId);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text.t('removed_from_continue'))));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final items = ref.watch(continueWatchingProvider).value ?? const <ContinueWatchItem>[];
    if (items.isEmpty) return const SizedBox.shrink();

    final cardWidth = Breakpoints.isWide(context) ? 300.0 : 236.0;
    final cardHeight = cardWidth * 9 / 16;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(text.t('continue_watching')),
        MediaRail(
          itemCount: items.length,
          itemWidth: cardWidth,
          height: cardHeight + 46,
          itemBuilder: (context, index) {
            final item = items[index];
            final h = item.baseHistory;
            final duration = h.duration > 1 ? h.duration : 45 * 60 * 1000;
            final progress = item.startFromBeginning
                ? 0.0
                : (h.lastPosition > 0
                    ? (h.lastPosition / duration).clamp(0.0, 1.0)
                    : h.progressRatio);
            final isTv = h.mediaType == 'tv';
            final tag = 'S${item.targetSeason} · E${item.targetEpisode}';
            final label = isTv
                ? (item.startFromBeginning ? '${text.t('next_episode')} · $tag' : tag)
                : _remaining(h, text);
            final image = (h.backdropUrl ?? '').isNotEmpty
                ? tmdbSized(h.backdropUrl, 'w780')
                : tmdbSized(h.posterUrl, 'w500');

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openPlayer(
                context,
                ref,
                _toMedia(h),
                sourceId: h.sourceId,
                season: item.targetSeason,
                episode: item.targetEpisode,
              ),
              onLongPress: () => _remove(context, ref, h),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: cardHeight,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          AppNetworkImage(image, fit: BoxFit.cover),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Color(0x99000000)],
                              ),
                            ),
                          ),
                          const Center(
                            child: CircleAvatar(
                              radius: 22,
                              backgroundColor: Color(0x99000000),
                              child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                              onPressed: () => _remove(context, ref, h),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 4,
                              backgroundColor: Colors.white24,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    h.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: context.fgMuted),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  String _remaining(WatchHistory h, AppText text) {
    if (h.duration <= 1 || h.lastPosition <= 0) return text.t('resume');
    final left = Duration(milliseconds: (h.duration - h.lastPosition).clamp(0, h.duration));
    final mins = left.inMinutes;
    if (mins <= 0) return text.t('resume');
    return mins >= 60
        ? '${mins ~/ 60}h ${mins % 60}m ${text.t('left')}'
        : '$mins min ${text.t('left')}';
  }
}

// ---------------------------------------------------------------------------
// My list
// ---------------------------------------------------------------------------

class _MyListSection extends ConsumerWidget {
  const _MyListSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final items = ref.watch(sortedLibraryProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final w = Breakpoints.posterWidth(context);
    final count = items.length.clamp(0, 20);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(text.t('my_list')),
        MediaRail(
          itemCount: count,
          itemWidth: w,
          height: MediaRail.posterHeight(w),
          itemBuilder: (context, i) {
            final item = items[i];
            return PosterCard(
              title: item.title,
              imageUrl: item.posterUrl,
              rating: item.rating,
              width: w,
              onTap: () => _openDetails(context, item),
            );
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Category rails
// ---------------------------------------------------------------------------

class _CategoryRail extends ConsumerWidget {
  const _CategoryRail({required this.categoryKey});

  final String categoryKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final provider = _categoryProvider(categoryKey);
    if (provider == null) return const SizedBox.shrink();
    final async = ref.watch(provider);
    final w = Breakpoints.posterWidth(context);
    final title = text.t(categoryKey);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title,
          onMore: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CategoryMediaScreen(categoryKey: categoryKey, title: title),
            ),
          ),
        ),
        async.when(
          loading: () => PosterRailSkeleton(itemWidth: w),
          error: (_, _) => SizedBox(
            height: 80,
            child: Center(
              child: TextButton.icon(
                onPressed: () => _invalidateCategory(ref, categoryKey),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(text.t('try_again')),
              ),
            ),
          ),
          data: (items) {
            if (items.isEmpty) {
              return SizedBox(
                height: 60,
                child: Center(
                  child: Text(text.t('no_data'), style: TextStyle(color: context.fgFaint)),
                ),
              );
            }
            return MediaRail(
              itemCount: items.length,
              itemWidth: w,
              height: MediaRail.posterHeight(w),
              itemBuilder: (context, i) {
                final item = items[i];
                return PosterCard(
                  title: item.title,
                  imageUrl: item.posterUrl,
                  rating: item.rating,
                  width: w,
                  onTap: () => _openDetails(context, item),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// TMDB token banner
// ---------------------------------------------------------------------------

class _TokenBanner extends ConsumerStatefulWidget {
  const _TokenBanner();

  @override
  ConsumerState<_TokenBanner> createState() => _TokenBannerState();
}

class _TokenBannerState extends ConsumerState<_TokenBanner> {
  final _controller = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final token = _controller.text.trim();
    if (token.isEmpty || _saving) return;
    final text = ref.read(appTextProvider);
    setState(() => _saving = true);
    final settings = ref.read(appSettingsProvider);
    final status = await ref
        .read(appSettingsProvider.notifier)
        .saveSettings(settings.copyWith(tmdbAccessToken: token));
    if (!mounted) return;
    setState(() => _saving = false);
    final ok = status == TmdbSyncStatus.synced || status == TmdbSyncStatus.skipped;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? text.t('token_saved_success') : text.t('token_saved_fail')),
        backgroundColor: ok ? Colors.green : Colors.red,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    const amber = Color(0xFFFFB020);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: amber.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.key_rounded, color: amber),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text.t('tmdb_token_warning'),
                  style: const TextStyle(fontSize: 13.5, height: 1.35, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            style: const TextStyle(fontSize: 13),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              isDense: true,
              hintText: text.t('paste_token_here'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => showTmdbTokenInstructions(context, text),
                child: Text(text.t('get_tmdb_token')),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(text.t('save_token')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
