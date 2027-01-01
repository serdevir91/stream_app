import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_baseline.dart';
import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/sync/sync_provider.dart';
import '../../../../core/theme/theme_x.dart';
import '../../../../core/tutorial/onboarding_tutorial_dialog.dart';
import '../../../../core/widgets/brand.dart';
import '../../../../core/widgets/ui_kit.dart';
import '../../../library/presentation/screens/library_screen.dart';
import '../../../player/presentation/providers/mini_player_provider.dart';
import '../../../player/presentation/screens/player_screen.dart';
import '../../../player/presentation/widgets/mini_player.dart';
import '../../../search/presentation/screens/search_screen.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import 'home_content.dart';

/// App shell: floating bar on phones, side rail on tablets and desktop.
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
  _Tab('library', Icons.video_library_outlined, Icons.video_library_rounded),
  _Tab('settings', Icons.tune_outlined, Icons.tune_rounded),
];

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _currentIndex = 0;
  final Set<int> _visitedTabs = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      ref.read(syncServiceProvider);
      await SplashGate.gone(context);
      if (!mounted) return;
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
            _SideRail(index: _currentIndex, onSelect: _select),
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

    // The bar floats over the page, so lists run to the screen's edge. The
    // scaffold adds its height to the bottom padding the lists read.
    return Scaffold(
      extendBody: true,
      body: stack,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?mini,
          _FloatingBar(index: _currentIndex, onSelect: _select),
        ],
      ),
    );
  }
}

/// Phone navigation: a floating pill. The open tab shows its name.
class _FloatingBar extends ConsumerWidget {
  const _FloatingBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final bg = context.bg;
    return DecoratedBox(
      // Fades the list out behind the bar.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [bg.withValues(alpha: 0), bg.withValues(alpha: 0.92)],
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Center(
            heightFactor: 1,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              height: 62,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: context.cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(31),
                border: Border.all(color: context.line),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: context.isLight ? 0.10 : 0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    Expanded(
                      flex: i == index ? 17 : 10,
                      child: _BarItem(
                        tab: _tabs[i],
                        label: text.t(_tabs[i].labelKey),
                        selected: i == index,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.tab,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final _Tab tab;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? cs.primary : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected ? tab.selectedIcon : tab.icon,
                size: 24,
                color: selected ? cs.onPrimary : cs.onSurfaceVariant,
              ),
              if (selected) ...[
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
                    style: TextStyle(
                      color: cs.onPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tablet and desktop navigation.
class _SideRail extends ConsumerWidget {
  const _SideRail({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final cs = context.cs;
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 92,
          child: Column(
            children: [
              const SizedBox(height: 20),
              const BrandMark(size: 44),
              const SizedBox(height: 28),
              for (var i = 0; i < _tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    child: Material(
                      color: i == index ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onSelect(i),
                        child: SizedBox(
                          width: double.infinity,
                          height: 64,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                i == index ? _tabs[i].selectedIcon : _tabs[i].icon,
                                color: i == index ? cs.primary : cs.onSurfaceVariant,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                text.t(_tabs[i].labelKey),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                                  color: i == index ? cs.onSurface : cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
