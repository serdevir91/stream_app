import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_baseline.dart';
import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/sync/sync_provider.dart';
import '../../../../core/theme/theme_x.dart';
import '../../../../core/tutorial/onboarding_tutorial_dialog.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../anime/presentation/screens/anime_screen.dart';
import '../../../library/presentation/screens/library_screen.dart';
import '../../../player/presentation/providers/mini_player_provider.dart';
import '../../../player/presentation/screens/player_screen.dart';
import '../../../player/presentation/widgets/mini_player.dart';
import '../../../search/presentation/screens/search_screen.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import 'home_content.dart';

/// App shell: bottom bar on phones, side rail on tablets and desktop.
/// Tabs are built on first visit and keep their state; hidden tabs stop
/// their animations (TickerMode) so they cost nothing while out of view.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _Tab {
  const _Tab(this.labelKey, this.icon, this.selectedIcon);
  final String labelKey;
  final IconData icon;
  final IconData selectedIcon;
}

const _tabs = [
  _Tab('home', Icons.home_outlined, Icons.home_rounded),
  _Tab('search', Icons.search_rounded, Icons.manage_search_rounded),
  _Tab('anime', Icons.auto_awesome_outlined, Icons.auto_awesome),
  _Tab('library', Icons.video_library_outlined, Icons.video_library_rounded),
  _Tab('settings', Icons.tune_outlined, Icons.tune_rounded),
];

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _currentIndex = 0;
  final Set<int> _visitedTabs = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(syncServiceProvider);
      final seenTutorial = ref.read(appSettingsProvider).hasSeenTutorial;
      if (!seenTutorial && mounted) {
        OnboardingTutorialDialog.show(context);
      } else if (mounted) {
        AppBaseline.checkForUpdatesSilently(context);
      }
    });
  }

  Widget _screenFor(int index) {
    switch (index) {
      case 0:
        return const HomeContent();
      case 1:
        return const SearchScreen();
      case 2:
        return const DarkScope(child: AnimeScreen());
      case 3:
        return const LibraryScreen();
      default:
        return const SettingsScreen();
    }
  }

  void _select(int index) {
    if (index == _currentIndex) return;
    setState(() {
      _currentIndex = index;
      _visitedTabs.add(index);
    });
  }

  void _openMiniPlayer() {
    final state = ref.read(miniPlayerProvider);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DarkScope(
          child: PlayerScreen(
            mediaId: state.mediaId ?? '',
            title: state.title ?? '',
            type: state.type ?? 'movie',
            season: state.season,
            episode: state.episode,
            posterUrl: state.posterUrl,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final miniActive =
        ref.watch(miniPlayerProvider.select((s) => s.isActive));
    final wide = Breakpoints.isWide(context);

    final stack = IndexedStack(
      index: _currentIndex,
      children: [
        for (var i = 0; i < _tabs.length; i++)
          TickerMode(
            enabled: i == _currentIndex,
            child: _visitedTabs.contains(i)
                ? _screenFor(i)
                : const SizedBox.shrink(),
          ),
      ],
    );

    final mini = miniActive
        ? MiniPlayer(onTap: _openMiniPlayer, onClose: () {})
        : null;

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _currentIndex,
              onDestinationSelected: _select,
              labelType: NavigationRailLabelType.all,
              backgroundColor: context.cs.surfaceContainerLow,
              indicatorColor: context.cs.primary.withValues(alpha: 0.18),
              selectedIconTheme: IconThemeData(color: context.cs.primary),
              leading: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 20),
                child: _BrandMark(),
              ),
              destinations: [
                for (final t in _tabs)
                  NavigationRailDestination(
                    icon: Icon(t.icon),
                    selectedIcon: Icon(t.selectedIcon),
                    label: Text(text.t(t.labelKey)),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: context.line),
            Expanded(
              child: Column(
                children: [
                  Expanded(child: stack),
                  ?mini,
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: stack,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?mini,
          NavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: _select,
            height: 64,
            destinations: [
              for (final t in _tabs)
                NavigationDestination(
                  icon: Icon(t.icon),
                  selectedIcon: Icon(t.selectedIcon),
                  label: text.t(t.labelKey),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: context.cs.primary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
    );
  }
}
