import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/tmdb_instructions_dialog.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_x.dart';
import '../../../../core/widgets/app_network_image.dart';
import '../../../../core/widgets/brand.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../discover/presentation/screens/discover_screen.dart';
import '../../../library/presentation/providers/library_provider.dart';
import '../../../open/presentation/open_video_sheet.dart';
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
class HomeContent extends ConsumerStatefulWidget {
  const HomeContent({super.key});

  @override
  ConsumerState<HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends ConsumerState<HomeContent> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final categories =
        ref.watch(appSettingsProvider.select((s) => s.homeCategories));
    final hasToken = ref.watch(
      appSettingsProvider.select((s) => s.tmdbAccessToken.trim().isNotEmpty),
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      body: RefreshIndicator(
        edgeOffset: MediaQuery.paddingOf(context).top + kToolbarHeight,
        onRefresh: () async {
          ref.invalidate(featuredWeeklyProvider);
          ref.invalidate(continueWatchingProvider);
          for (final key in categories) {
            _invalidateCategory(ref, key);
          }
        },
        child: Stack(
          children: [
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: hasToken ? const _FeaturedHero() : const _Welcome(),
                ),
                const SliverToBoxAdapter(child: _ContinueWatchingSection()),
                const SliverToBoxAdapter(child: _MyListSection()),
                if (hasToken)
                  SliverList.builder(
                    itemCount: categories.length,
                    itemBuilder: (context, index) =>
                        _CategoryRail(categoryKey: categories[index]),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
                ),
              ],
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _TopBar(scroll: _scroll, overArt: hasToken),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mark, name and two actions. Clear over the artwork, solid once the page
/// has scrolled away from it.
class _TopBar extends ConsumerWidget {
  const _TopBar({required this.scroll, required this.overArt});

  final ScrollController scroll;
  final bool overArt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    return AnimatedBuilder(
      animation: scroll,
      builder: (context, _) {
        final offset = scroll.hasClients ? scroll.offset : 0.0;
        final solid = overArt ? ((offset - 120) / 160).clamp(0.0, 1.0) : (offset / 24).clamp(0.0, 1.0);
        // White on the artwork in every theme, page text color afterwards.
        final fg = overArt ? Color.lerp(Colors.white, context.fg, solid)! : context.fg;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: context.bg.withValues(alpha: solid),
          ),
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: kToolbarHeight,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  const BrandMark(size: 36),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      text.t('app_name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.add_link_rounded, color: fg),
                    tooltip: text.t('open_video'),
                    onPressed: () => showOpenVideoSheet(context),
                  ),
                  IconButton(
                    icon: Icon(Icons.explore_outlined, color: fg),
                    tooltip: text.t('discover'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const DarkScope(child: DiscoverScreen()),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// First run, before a catalogue is connected: the player already works.
class _Welcome extends ConsumerWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Material(
              color: context.card,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showOpenVideoSheet(context),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                  child: Row(
                    children: [
                      const BrandMark(size: 76),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              text.t('open_video'),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              text.t('open_video_desc'),
                              style: TextStyle(color: context.fgMuted, height: 1.35),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: context.fgMuted),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const _TokenBanner(),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 16, 28, 8),
            child: Text(
              text.t('empty_home'),
              textAlign: TextAlign.center,
              style: TextStyle(color: context.fgFaint, height: 1.4),
            ),
          ),
        ],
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
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 700;
    final height = wide
        ? (screen.height * 0.72).clamp(380.0, 680.0)
        : (screen.height * 0.64).clamp(420.0, 640.0);

    return async.when(
      loading: () => SkeletonBox(height: height, radius: 0),
      error: (_, _) => SizedBox(height: MediaQuery.paddingOf(context).top + kToolbarHeight),
      data: (items) {
        final usable = items
            .where((i) => (i.backdropUrl ?? i.posterUrl ?? '').isNotEmpty)
            .take(8)
            .toList();
        _syncTimer(usable.length);
        if (usable.isEmpty) {
          return SizedBox(height: MediaQuery.paddingOf(context).top + kToolbarHeight);
        }
        return SizedBox(
          height: height,
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: usable.length,
                onPageChanged: (i) => _page.value = i,
                itemBuilder: (context, index) => _HeroPage(item: usable[index], wide: wide),
              ),
              Positioned(
                left: wide ? 40 : 16,
                right: wide ? 40 : 16,
                bottom: 6,
                child: ValueListenableBuilder<int>(
                  valueListenable: _page,
                  builder: (context, page, _) => Row(
                    children: [
                      for (var i = 0; i < usable.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                          margin: const EdgeInsets.only(right: 5),
                          width: i == page ? 26 : 10,
                          height: 3,
                          decoration: BoxDecoration(
                            color: i == page ? context.cs.primary : context.fg.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One featured title: the artwork runs under the status bar and melts into
/// the page, whatever the theme.
class _HeroPage extends ConsumerWidget {
  const _HeroPage({required this.item, required this.wide});

  final MediaItem item;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final bg = context.bg;
    // Tall screens show the poster, wide ones the backdrop.
    final poster = item.posterUrl ?? '';
    final backdrop = item.backdropUrl ?? '';
    final usePoster = wide ? backdrop.isEmpty : poster.isNotEmpty;
    final image = usePoster ? tmdbSized(poster, 'w780') : tmdbSized(backdrop, 'w1280');
    final saved = ref.watch(libraryProvider.select((l) => l.any((m) => m.id == item.id)));
    final side = wide ? 40.0 : 16.0;

    return GestureDetector(
      onTap: () => _openDetails(context, item),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppNetworkImage(
            image,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, _, _) => ColoredBox(color: context.cardHigh),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.2, 0.42, 0.78, 1],
                colors: [
                  Colors.black.withValues(alpha: 0.55),
                  Colors.transparent,
                  bg.withValues(alpha: 0),
                  bg.withValues(alpha: 0.9),
                  bg,
                ],
              ),
            ),
          ),
          Positioned(
            left: side,
            right: side,
            bottom: 26,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      item.type == 'tv' ? text.t('series') : text.t('movie'),
                      style: TextStyle(
                        color: context.cs.primary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if ((item.rating ?? 0) > 0) ...[
                      const SizedBox(width: 10),
                      const Icon(Icons.star_rounded, size: 16, color: AppColors.star),
                      const SizedBox(width: 3),
                      Text(
                        item.rating!.toStringAsFixed(1),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: wide ? 46 : 34,
                      fontWeight: FontWeight.w800,
                      height: 1.04,
                      letterSpacing: -1.1,
                    ),
                  ),
                ),
                if ((item.description ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Text(
                      item.description!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.fgMuted, fontSize: 14, height: 1.4),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    PlayButton(
                      label: text.t('play_now'),
                      onTap: () => _openPlayer(context, ref, item),
                    ),
                    const SizedBox(width: 10),
                    _RoundAction(
                      icon: saved ? Icons.check_rounded : Icons.add_rounded,
                      label: text.t(saved ? 'saved_to_list' : 'save_to_list'),
                      onTap: () {
                        ref.read(libraryProvider.notifier).toggle(item);
                      },
                    ),
                    const SizedBox(width: 8),
                    _RoundAction(
                      icon: Icons.info_outline_rounded,
                      label: text.t('details'),
                      onTap: () => _openDetails(context, item),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        tooltip: label,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          fixedSize: const Size(50, 50),
          foregroundColor: context.fg,
          backgroundColor: context.fg.withValues(alpha: 0.12),
        ),
      );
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

    final cardWidth = Breakpoints.isWide(context) ? 320.0 : 264.0;
    final cardHeight = cardWidth * 9 / 16;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(text.t('continue_watching')),
        MediaRail(
          itemCount: items.length,
          itemWidth: cardWidth,
          height: cardHeight,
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
                      borderRadius: BorderRadius.circular(18),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          AppNetworkImage(image, fit: BoxFit.cover),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.3, 1],
                                colors: [Colors.transparent, Color(0xD9000000)],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 14,
                            child: Row(
                              children: [
                                const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        h.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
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
        ? '${mins ~/ 60} ${text.t('hours_suffix')} ${mins % 60} ${text.t('minutes_suffix')} ${text.t('left')}'
        : '$mins ${text.t('minutes_suffix')} ${text.t('left')}';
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
            if (categoryKey.startsWith('trending_')) {
              return _RankedRail(items: items.take(10).toList(), posterWidth: w);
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

/// Trending lists have an order, so the place is part of the card.
class _RankedRail extends StatelessWidget {
  const _RankedRail({required this.items, required this.posterWidth});

  final List<MediaItem> items;
  final double posterWidth;

  @override
  Widget build(BuildContext context) {
    final height = posterWidth * 1.5;
    final digits = posterWidth * 0.58;
    return MediaRail(
      itemCount: items.length,
      itemWidth: posterWidth + digits,
      height: height,
      spacing: 10,
      itemBuilder: (context, i) {
        final item = items[i];
        return Semantics(
          button: true,
          label: '${i + 1}. ${item.title}',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openDetails(context, item),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  bottom: -height * 0.085,
                  child: Text(
                    '${i + 1}',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: height * 0.66,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -height * 0.075,
                      color: context.fg.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: posterWidth,
                  child: PosterImage(title: item.title, url: item.posterUrl, rating: item.rating),
                ),
              ],
            ),
          ),
        );
      },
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
        backgroundColor: ok ? AppColors.good : AppColors.danger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final amber = context.cs.primary;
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
              Icon(Icons.key_rounded, color: amber),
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
