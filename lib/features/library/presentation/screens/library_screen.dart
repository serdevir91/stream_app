import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../search/domain/entities/media_item.dart';
import '../../../search/presentation/screens/media_details_screen.dart';
import '../../../downloads/presentation/screens/downloads_tab.dart';
import '../providers/library_provider.dart';
import '../providers/watched_provider.dart';
import '../../../../core/widgets/app_network_image.dart';
import '../../../../core/widgets/ui_kit.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final isTr = text.languageCode == 'tr';
    final isAr = text.languageCode == 'ar';
    final isFa = text.languageCode == 'fa';
    final libraryItems = ref.watch(sortedLibraryProvider);
    final newEpisodes = ref.watch(newEpisodesProvider);
    final watchedItems = ref.watch(sortedWatchedProvider);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(text.t('library_title')),
          bottom: TabBar(
            isScrollable: false,
            tabs: [
              Tab(text: text.t('my_list')),
              Tab(text: text.t('watched_movies')),
              Tab(
                text: isTr
                    ? 'İndirilenler'
                    : isAr
                        ? 'التنزيلات'
                        : isFa
                            ? 'دانلودها'
                            : 'Downloads',
              ),
            ],
            indicatorColor: Colors.cyanAccent,
            labelColor: Theme.of(context).colorScheme.onSurface,
            unselectedLabelColor: Colors.grey,
          ),
        ),
        body: TabBarView(
          children: [
            _buildWatchlistTab(context, ref, text, libraryItems, newEpisodes),
            _buildWatchedTab(context, ref, text, watchedItems),
            const DownloadsTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildWatchlistTab(
    BuildContext context,
    WidgetRef ref,
    AppText text,
    List<MediaItem> libraryItems,
    AsyncValue<List<NewEpisodeItem>> newEpisodes,
  ) {
    return _buildMediaGrid(
      context: context,
      ref: ref,
      text: text,
      items: libraryItems,
      emptyTextKey: 'no_saved_items',
      onRemove: (item) => ref.read(libraryProvider.notifier).remove(item.id),
      header: newEpisodes.when(
        data: (items) {
          if (items.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text.t('new_episodes'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...items.map(
                (item) => Card(
                  child: ListTile(
                    leading: item.series.posterUrl != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: AppNetworkImage(
                              item.series.posterUrl!,
                              width: 46,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) =>
                                  const Icon(Icons.tv),
                            ),
                          )
                        : const Icon(Icons.tv),
                    title: Text(item.series.title),
                    subtitle: Text(
                      'S${item.episode.seasonNumber}:E${item.episode.episodeNumber} - ${item.episode.name}'
                      '${item.episode.formattedAirDate.isEmpty ? '' : ' • ${item.episode.formattedAirDate}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) =>
                              DarkScope(child: MediaDetailsScreen(mediaItem: item.series)),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                text.t('saved_items'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ],
          );
        },
        loading: () => const SizedBox.shrink(),
        error: (error, stackTrace) => const SizedBox.shrink(),
      ),
    );
  }

  Widget _buildWatchedTab(
    BuildContext context,
    WidgetRef ref,
    AppText text,
    List<MediaItem> watchedItems,
  ) {
    return _buildMediaGrid(
      context: context,
      ref: ref,
      text: text,
      items: watchedItems,
      emptyTextKey: 'no_watched_items',
      onRemove: (item) => ref.read(watchedProvider.notifier).remove(item.id),
    );
  }

  Widget _buildMediaGrid({
    required BuildContext context,
    required WidgetRef ref,
    required AppText text,
    required List<MediaItem> items,
    required String emptyTextKey,
    required void Function(MediaItem item) onRemove,
    Widget? header,
  }) {
    if (items.isEmpty && header == null) {
      return EmptyState(
        icon: Icons.video_library_outlined,
        message: text.t(emptyTextKey),
      );
    }

    return CustomScrollView(
      slivers: [
        if (header != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: header,
            ),
          ),
        if (items.isEmpty && header != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
              child: Center(
                child: Text(
                  text.t(emptyTextKey),
                  style: TextStyle(color: context.fgMuted, fontSize: 15),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            sliver: SliverGrid.builder(
              gridDelegate: posterGridDelegate(context),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return PosterCard(
                  title: item.title,
                  imageUrl: item.posterUrl,
                  rating: item.rating,
                  subtitle: text.t(item.type == 'tv' ? 'series' : 'movie'),
                  badge: _RemoveBadge(onTap: () => onRemove(item)),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DarkScope(child: MediaDetailsScreen(mediaItem: item)),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _RemoveBadge extends StatelessWidget {
  const _RemoveBadge({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.7),
        ),
        child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
      ),
    );
  }
}
