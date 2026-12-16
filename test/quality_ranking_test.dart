import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/backend/source_ranking.dart';
import 'package:stream_app/core/widgets/ui_kit.dart';

void main() {
  group('SourceRanking.qualityScore', () {
    test('auto keeps 1080p as the sweet spot', () {
      expect(SourceRanking.qualityScore(1080, null),
          greaterThan(SourceRanking.qualityScore(2160, null)));
      expect(SourceRanking.qualityScore(1080, null),
          greaterThan(SourceRanking.qualityScore(720, null)));
    });

    test('preferred 720p beats 1080p and 4K', () {
      final at720 = SourceRanking.qualityScore(720, 720);
      expect(at720, greaterThan(SourceRanking.qualityScore(1080, 720)));
      expect(at720, greaterThan(SourceRanking.qualityScore(2160, 720)));
      expect(at720, greaterThan(SourceRanking.qualityScore(480, 720)));
    });

    test('preferred 4K ranks 4K first, then 1080p', () {
      expect(SourceRanking.qualityScore(2160, 2160),
          greaterThan(SourceRanking.qualityScore(1080, 2160)));
      expect(SourceRanking.qualityScore(1080, 2160),
          greaterThan(SourceRanking.qualityScore(480, 2160)));
    });

    test('rank orders streams by the preferred quality', () {
      final streams = [
        {'url': 'a', 'title': '1080p', 'addon_id': 'x'},
        {'url': 'b', 'title': '720p', 'addon_id': 'x'},
        {'url': 'c', 'title': '2160p', 'addon_id': 'x'},
      ];
      final ranked = SourceRanking.rank(
        streams,
        reliabilityOf: (_) => const AddonReliability(),
        orderOf: (_) => 0,
        targetHeight: 720,
      );
      expect(ranked.first['url'], 'b');
    });
  });

  group('tmdbSized', () {
    test('swaps the size segment', () {
      expect(tmdbSized('https://image.tmdb.org/t/p/w500/abc.jpg', 'w342'),
          'https://image.tmdb.org/t/p/w342/abc.jpg');
    });
    test('leaves other URLs alone', () {
      expect(tmdbSized('https://example.com/a.jpg', 'w342'),
          'https://example.com/a.jpg');
      expect(tmdbSized(null, 'w342'), '');
    });
  });
}
