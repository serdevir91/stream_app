import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:stream_app/core/settings/app_settings.dart';
import 'package:stream_app/core/settings/app_settings_provider.dart';
import 'package:stream_app/core/settings/app_settings_repository.dart';
import 'package:stream_app/core/subtitles/subtitle_prefs.dart';
import 'package:stream_app/core/theme/app_theme.dart';
import 'package:stream_app/core/theme/theme_x.dart';
import 'package:stream_app/core/tutorial/onboarding_tutorial_dialog.dart';
import 'package:stream_app/core/widgets/brand.dart';
import 'package:stream_app/features/addons/presentation/screens/addon_manager_screen.dart';
import 'package:stream_app/features/anime/presentation/screens/anime_extensions_screen.dart';
import 'package:stream_app/features/discover/presentation/screens/discover_screen.dart';
import 'package:stream_app/features/home/presentation/screens/home_screen.dart';
import 'package:stream_app/features/library/data/repositories/library_repository.dart';
import 'package:stream_app/features/library/data/repositories/watched_repository.dart';
import 'package:stream_app/features/library/presentation/screens/library_screen.dart';
import 'package:stream_app/features/player/data/repositories/watch_history_repository.dart';
import 'package:stream_app/features/search/domain/entities/media_item.dart';
import 'package:stream_app/features/search/presentation/providers/search_provider.dart';
import 'package:stream_app/features/search/presentation/screens/media_details_screen.dart';
import 'package:stream_app/features/search/presentation/screens/search_screen.dart';
import 'package:stream_app/features/settings/presentation/screens/home_categories_manager_screen.dart';
import 'package:stream_app/features/settings/presentation/screens/settings_screen.dart';
import 'package:stream_app/features/sources/data/repositories/sources_repository.dart';

/// Every main screen at phone, small phone, tablet and desktop size, with long
/// titles and in both languages. An overflow fails the test.
///
/// `SHOTS=/some/folder flutter test test/layout_test.dart` also saves pictures.
const _sizes = {
  'phone': Size(412, 915),
  'small': Size(340, 640),
  'landscape': Size(915, 412),
  'tablet': Size(820, 1180),
  'desktop': Size(1440, 900),
};

class _Settings extends AppSettingsNotifier {
  _Settings(this.value);
  final AppSettings value;

  @override
  AppSettings build() => value;

  @override
  Future<TmdbSyncStatus> saveSettings(AppSettings next) async {
    state = next;
    return TmdbSyncStatus.skipped;
  }
}

/// A catalogue with invented titles; some are long on purpose.
class _Catalogue implements HttpClientAdapter {
  static const _titles = [
    'The Last Canal',
    'A Very Long Title That Needs More Than One Line on Any Phone',
    'Rain',
  ];

  Map<String, dynamic> _item(int i, String kind) => {
        'id': 1000 + i,
        'media_type': kind,
        'overview': 'An engineer returns to a flooded city to switch off the machine she built. ' * 3,
        'vote_average': 8.4,
        'vote_count': 900,
        'genre_ids': [18],
        kind == 'movie' ? 'title' : 'name': _titles[i % 3],
        kind == 'movie' ? 'release_date' : 'first_air_date': '2024-05-10',
      };

  Object _answer(Uri uri) {
    final one = RegExp(r'^/3/(movie|tv)/(\d+)(/.*)?$').firstMatch(uri.path);
    if (one != null) {
      final sub = one.group(3) ?? '';
      if (sub.startsWith('/season')) {
        return {
          'episodes': [
            for (var e = 1; e <= 8; e++)
              {
                'episode_number': e,
                'season_number': 1,
                'name': _titles[e % 3],
                'overview': 'Something happens. ' * 12,
                'air_date': '2024-06-0$e',
                'vote_average': 8.0,
                'runtime': 48,
              },
          ],
        };
      }
      if (sub.contains('external')) return {'imdb_id': null};
      if (sub.isNotEmpty) return {'results': [for (var i = 0; i < 9; i++) _item(i, 'movie')]};
      return {
        ..._item(1, one.group(1)!),
        'genres': [
          {'id': 1, 'name': 'Science Fiction'},
          {'id': 2, 'name': 'Action & Adventure'},
          {'id': 3, 'name': 'Drama'},
        ],
        'runtime': 112,
        'episode_run_time': [48],
        'credits': {
          'cast': [
            for (var i = 0; i < 6; i++) {'id': i, 'name': 'Maximiliana Featherstone', 'character': 'The Keeper of the Lantern'},
          ],
          'crew': [
            {'job': 'Director', 'name': 'Lena Marsh'},
          ],
        },
        'seasons': [
          for (var s = 1; s <= 9; s++) {'season_number': s, 'name': 'Season $s', 'episode_count': 8, 'air_date': '2024-06-01'},
        ],
        'number_of_seasons': 9,
        'recommendations': {'results': [for (var i = 0; i < 9; i++) _item(i, 'movie')]},
      };
    }
    if (uri.path.contains('genre')) {
      return {
        'genres': [
          {'id': 18, 'name': 'Drama'},
        ],
      };
    }
    final kind = uri.path.contains('/tv') ? 'tv' : 'movie';
    return {'results': [for (var i = 0; i < 12; i++) _item(i, kind)], 'total_pages': 1, 'page': 1};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async =>
      ResponseBody.fromString(jsonEncode(_answer(options.uri)), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  void close({bool force = false}) {}
}

MediaItem _media(String type) => MediaItem(
      id: '1001',
      title: 'A Very Long Title That Needs More Than One Line on Any Phone',
      type: type,
      rating: 8.4,
      description: 'An engineer returns to a flooded city.',
    );

final _screens = <String, Widget Function()>{
  'home': () => const HomeScreen(),
  'search': () => const SearchScreen(),
  'library': () => const LibraryScreen(),
  'settings': () => const SettingsScreen(),
  'film': () => DarkScope(child: MediaDetailsScreen(mediaItem: _media('movie'))),
  'series': () => DarkScope(child: MediaDetailsScreen(mediaItem: _media('tv'))),
  'discover': () => const DarkScope(child: DiscoverScreen()),
  'anime-sources': () => const AnimeExtensionsScreen(),
  'addons': () => const AddonManagerScreen(),
  'rows': () => const HomeCategoriesManagerScreen(),
  'tutorial': () => const Scaffold(body: OnboardingTutorialDialog()),
};

void main() {
  final shots = Platform.environment['SHOTS'];
  final shotKey = GlobalKey();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Hive.init(Directory.systemTemp.createTempSync('stream_app_layout_').path);
    await AppSettingsRepository().init();
    await SubtitlePrefs.init();
    await SourcesRepository().init();
    await WatchHistoryRepository().init();
    await LibraryRepository().init();
    await WatchedRepository().init();
    for (final t in ['movie', 'tv']) {
      await LibraryRepository().upsert(_media(t));
    }
    final font = FontLoader(AppTheme.font)
      ..addFont(File('assets/fonts/Figtree.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    await font.load();
    final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')
            ..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b))))
          .load();
    }
  });

  Future<void> show(
    WidgetTester tester,
    Widget screen,
    Size size, {
    String language = 'en',
    String mode = 'dark',
    String token = 'x',
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dio = Dio()..httpClientAdapter = _Catalogue();
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        dioProvider.overrideWithValue(dio),
        appSettingsProvider.overrideWith(() => _Settings(AppSettings.defaults.copyWith(
              tmdbAccessToken: token,
              appLanguage: language,
              hasSeenTutorial: true,
            ))),
      ],
      child: RepaintBoundary(
        key: shotKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.forMode(mode),
          home: screen,
        ),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (shots == null) return;
    await tester.runAsync(() async {
      final image = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$shots/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
    for (final MapEntry(key: name, value: build) in _screens.entries) {
      for (final language in ['en', 'tr']) {
        testWidgets('$name, $sizeName, $language', (tester) async {
          await show(tester, build(), size, language: language);
          expect(tester.takeException(), isNull);
          await shoot(tester, '$name-$sizeName-$language');
          // The rest of a long page is built only when it scrolls into view.
          final page = find.byWidgetPredicate((w) =>
              w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
          for (var i = 0; i < 4 && page.evaluate().isNotEmpty; i++) {
            await tester.drag(page.first, Offset(0, -size.height * 0.7), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.takeException(), isNull);
          }
          await shoot(tester, '$name-$sizeName-$language-down');
          await close(tester);
        });
      }
    }
  }

  for (final MapEntry(key: name, value: build) in _screens.entries) {
    testWidgets('$name, light', (tester) async {
      await show(tester, build(), _sizes['phone']!, mode: 'light');
      expect(tester.takeException(), isNull);
      await shoot(tester, '$name-light');
      await close(tester);
    });
  }

  for (final mode in ['light', 'amoled']) {
    testWidgets('home without a catalogue key, $mode', (tester) async {
      await show(tester, const HomeScreen(), _sizes['phone']!, mode: mode, token: '');
      expect(tester.takeException(), isNull);
      await shoot(tester, 'welcome-$mode');
      await close(tester);
    });
  }

  testWidgets('home rows can be dragged and removed', (tester) async {
    await show(tester, const HomeCategoriesManagerScreen(), _sizes['phone']!);
    List<String> rows() => ProviderScope.containerOf(tester.element(find.byType(HomeCategoriesManagerScreen)))
        .read(appSettingsProvider)
        .homeCategories;
    final before = rows();
    final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator).first));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final moved = rows().indexOf(before.first);
    expect(moved, greaterThan(0));
    expect(rows().toSet(), before.toSet());

    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await tester.pump();
    expect(rows().length, before.length - 1);
    await close(tester);
  });

  testWidgets('splash shows the mark without a studio name, then leaves', (tester) async {
    var gone = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.forMode('dark'),
      home: SplashGate(
        child: Builder(builder: (context) {
          SplashGate.gone(context).then((_) => gone = true);
          return const Text('app');
        }),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(BrandMark), findsOneWidget);
    expect(find.text('ERDEVIR LABS'), findsNothing);
    expect(gone, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(BrandMark), findsNothing);
    expect(find.text('app'), findsOneWidget);
    expect(gone, isTrue);
  });
}
