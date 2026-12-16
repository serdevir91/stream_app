import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/settings/app_settings.dart';
import 'package:stream_app/core/settings/app_settings_provider.dart';
import 'package:stream_app/core/widgets/ui_kit.dart';
import 'package:stream_app/features/search/domain/entities/media_item.dart';
import 'package:stream_app/features/search/presentation/providers/search_provider.dart';
import 'package:stream_app/features/search/presentation/screens/search_screen.dart';

class _Settings extends AppSettingsNotifier {
  @override
  AppSettings build() =>
      AppSettings.defaults.copyWith(tmdbAccessToken: 'test-token');
}

final _results = [
  for (var i = 0; i < 9; i++)
    MediaItem(
      id: '$i',
      title: 'Result $i',
      type: i.isEven ? 'movie' : 'tv',
      rating: 7.5,
    ),
];

final _recommended = [
  for (var i = 0; i < 6; i++)
    MediaItem(id: 'r$i', title: 'Pick $i', type: 'movie'),
];

Widget _app({
  Future<List<MediaItem>> Function()? search,
  Future<List<MediaItem>> Function()? recommended,
}) {
  return ProviderScope(
    retry: (_, _) => null,
    overrides: [
      appSettingsProvider.overrideWith(_Settings.new),
      searchResultsProvider.overrideWith((ref) {
        final q = ref.watch(searchQueryProvider);
        if (q.isEmpty) return const <MediaItem>[];
        return (search ?? () async => _results)();
      }),
      mixedRecommendationsProvider.overrideWith(
        (ref) => (recommended ?? () async => _recommended)(),
      ),
    ],
    child: const MaterialApp(home: SearchScreen()),
  );
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump(const Duration(milliseconds: 400)); // debounce
  await tester.pump();
  await tester.pump();
}

void main() {
  for (final size in const [Size(412, 915), Size(1280, 800)]) {
    group('at ${size.width.toInt()} px', () {
      setUp(() {
        final binding = TestWidgetsFlutterBinding.ensureInitialized();
        binding.platformDispatcher.views.first
          ..physicalSize = size
          ..devicePixelRatio = 1;
      });

      tearDown(() {
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
          ..resetPhysicalSize()
          ..resetDevicePixelRatio();
      });

      testWidgets('discovery shows recommendations without overflow',
          (tester) async {
        await tester.pumpWidget(_app());
        await tester.pump();
        expect(find.text('Pick 0'), findsWidgets);
        expect(find.byType(PosterCard), findsWidgets);
        expect(tester.takeException(), isNull);
      });

      testWidgets('query shows grid, filters by type, clear returns',
          (tester) async {
        await tester.pumpWidget(_app());
        await tester.pump();

        await _type(tester, 'res');
        expect(find.text('Result 0'), findsWidgets);
        expect(find.text('Result 1'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.tap(find.widgetWithText(ChoiceChip, 'Series'));
        await tester.pump();
        expect(find.text('Result 0'), findsNothing);
        expect(find.text('Result 1'), findsWidgets);

        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pump();
        await tester.pump();
        expect(find.text('Pick 0'), findsWidgets);
        expect(find.text('Result 1'), findsNothing);
      });

      testWidgets('submit adds a recent search chip', (tester) async {
        await tester.pumpWidget(_app());
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'matrix');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pump();
        await tester.pump();
        expect(find.widgetWithText(ActionChip, 'matrix'), findsOneWidget);
      });

      testWidgets('empty and error states', (tester) async {
        await tester.pumpWidget(_app(search: () async => const []));
        await tester.pump();
        await _type(tester, 'zz');
        expect(find.byType(EmptyState), findsOneWidget);

      });

      testWidgets('error state offers retry', (tester) async {
        await tester.pumpWidget(_app(
          recommended: () async => throw Exception('boom'),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('boom'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
