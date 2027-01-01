import 'dart:async';
import '../../../../core/theme/theme_x.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import '../../domain/entities/media_item.dart';
import '../providers/search_provider.dart';
import 'media_details_screen.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../discover/presentation/screens/discover_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(searchQueryProvider),
    );
  }

  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Searches as the user types, once they pause for 350 ms.
  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      ref.read(searchQueryProvider.notifier).setQuery('');
      return;
    }
    if (query.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      ref.read(searchQueryProvider.notifier).setQuery(query);
    });
  }

  void _submitSearch() {
    _debounce?.cancel();
    final query = _searchController.text.trim();
    ref.read(searchQueryProvider.notifier).setQuery(query);
    if (query.isNotEmpty) {
      ref.read(recentSearchesProvider.notifier).addQuery(query);
    }
  }

  Widget _buildTokenWarningBanner(BuildContext context, AppText text) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.orangeAccent,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text.t('tmdb_token_warning'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orangeAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SettingsScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.settings, size: 16),
              label: Text(text.t('go_to_settings')),
            ),
          ),
        ],
      ),
    );
  }

  String _typeFilter = 'all';

  void _openDetails(MediaItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DarkScope(child: MediaDetailsScreen(mediaItem: item))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final isTokenMissing = ref.watch(
      appSettingsProvider.select((s) => s.tmdbAccessToken.trim().isEmpty),
    );
    final hasQuery = ref.watch(searchQueryProvider).trim().isNotEmpty;

    final field = TextField(
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _submitSearch(),
      onChanged: (v) {
        _onQueryChanged(v);
        setState(() {}); // clear button visibility
      },
      decoration: InputDecoration(
        hintText: text.t('search_hint'),
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _searchController.clear();
                  _onQueryChanged('');
                  setState(() {});
                },
              ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(text.t('search')),
        actions: [
          IconButton(
            tooltip: text.t('discover'),
            icon: const Icon(Icons.explore_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DarkScope(child: DiscoverScreen())),
            ),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: field,
          ),
        ),
      ),
      body: isTokenMissing
          ? ListView(
              children: [
                _buildTokenWarningBanner(context, text),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    text.t('api_required'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.fgMuted),
                  ),
                ),
              ],
            )
          : (hasQuery ? _buildSearchResults(text) : _buildDiscoveryContent(text)),
    );
  }

  Widget _grid(List<MediaItem> items) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
      sliver: SliverGrid.builder(
        gridDelegate: posterGridDelegate(context),
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          return PosterCard(
            title: item.title,
            imageUrl: item.posterUrl,
            rating: item.rating,
            subtitle: ref.read(appTextProvider).t(item.type == 'tv' ? 'series' : 'movie'),
            onTap: () => _openDetails(item),
          );
        },
      ),
    );
  }

  Widget _buildSearchResults(AppText text) {
    final searchResults = ref.watch(searchResultsProvider);
    return searchResults.when(
      data: (results) {
        final filtered = _typeFilter == 'all'
            ? results
            : results.where((r) => r.type == _typeFilter).toList();
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final (key, label) in [
                      ('all', text.t('all')),
                      ('movie', text.t('movie')),
                      ('tv', text.t('series')),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _typeFilter == key,
                        onSelected: (_) => setState(() => _typeFilter = key),
                      ),
                  ],
                ),
              ),
            ),
            if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.search_off_rounded, message: text.t('no_results')),
              )
            else
              _grid(filtered),
          ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => EmptyState(
        icon: Icons.wifi_off_rounded,
        message: '$err',
        actionLabel: text.t('try_again'),
        onAction: () => ref.invalidate(searchResultsProvider),
      ),
    );
  }

  Widget _buildDiscoveryContent(AppText text) {
    final recentSearches = ref.watch(recentSearchesProvider);
    final mixedRecommendations = ref.watch(mixedRecommendationsProvider);
    return CustomScrollView(
      slivers: [
        if (recentSearches.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: SectionHeader(
              text.t('recent_searches'),
              trailing: TextButton(
                onPressed: () => ref.read(recentSearchesProvider.notifier).clear(),
                child: Text(text.t('clear_recent_searches')),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final query in recentSearches)
                    ActionChip(
                      avatar: const Icon(Icons.history_rounded, size: 16),
                      label: Text(query),
                      onPressed: () {
                        _searchController.text = query;
                        _submitSearch();
                        setState(() {});
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
        SliverToBoxAdapter(child: SectionHeader(text.t('mixed_recommendations'))),
        ...mixedRecommendations.when(
          data: (items) => items.isEmpty
              ? [SliverToBoxAdapter(child: EmptyState(icon: Icons.movie_filter_outlined, message: text.t('no_data')))]
              : [_grid(items)],
          loading: () => [
            const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            ),
          ],
          error: (err, _) => [
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                message: '$err',
                actionLabel: text.t('try_again'),
                onAction: () => ref.invalidate(mixedRecommendationsProvider),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
