import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:stream_app/features/player/data/repositories/watch_history_repository.dart';
import 'package:stream_app/features/player/domain/entities/watch_history.dart';
import 'package:stream_app/features/player/domain/watch_progress.dart';

const _min = 60 * 1000;

void main() {
  group('progressSample', () {
    ProgressSample? direct(int pos, int dur, {bool finishing = false}) =>
        progressSample(
          positionMs: pos,
          durationMs: dur,
          runtimeMs: 45 * _min,
          threshold: 0.9,
          isEmbed: false,
          finishing: finishing,
        );

    test('nothing to save at 0', () {
      expect(direct(0, 40 * _min), isNull);
    });

    test('watched from the completion threshold', () {
      expect(direct(35 * _min, 40 * _min)!.watched, isFalse);
      expect(direct(36 * _min, 40 * _min)!.watched, isTrue);
    });

    test('position never exceeds the duration', () {
      expect(direct(41 * _min, 40 * _min)!.pos, 40 * _min);
    });

    test('unknown length is an estimate and never watched', () {
      final s = direct(50 * _min, 0)!;
      expect(s.watched, isFalse);
      expect(s.dur, greaterThan(s.pos));
    });

    test('leaving for the next episode near the end counts as watched', () {
      expect(direct(20 * _min, 40 * _min, finishing: true)!.watched, isFalse);
      expect(direct(29 * _min, 40 * _min, finishing: true)!.watched, isTrue);
      // Short episode: under 70 %, but inside the last 5 minutes.
      expect(direct(10 * _min, 14 * _min)!.watched, isFalse);
      expect(direct(10 * _min, 14 * _min, finishing: true)!.watched, isTrue);
    });

    test('embeds need 5 s and fall back to the runtime', () {
      ProgressSample? embed(int pos) => progressSample(
            positionMs: pos,
            durationMs: 0,
            runtimeMs: 45 * _min,
            threshold: 0.9,
            isEmbed: true,
          );
      expect(embed(4000), isNull);
      expect(embed(30 * _min)!.watched, isFalse);
      expect(embed(41 * _min)!.watched, isTrue);
      expect(embed(50 * _min)!.dur, greaterThan(50 * _min));
    });

    test('watched is sticky', () {
      expect(
        keepWatched(sampleWatched: false, sessionWatched: false, storedWatched: true),
        isTrue,
      );
      expect(
        keepWatched(sampleWatched: false, sessionWatched: true, storedWatched: false),
        isTrue,
      );
      expect(
        keepWatched(sampleWatched: false, sessionWatched: false, storedWatched: false),
        isFalse,
      );
    });
  });

  group('markEpisodesWatched', () {
    late Directory dir;
    late WatchHistoryRepository repo;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('watch_history_test');
      Hive.init(dir.path);
      repo = WatchHistoryRepository();
      await repo.init();
    });

    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Future<void> mark(List<({int season, int episode})> eps) =>
        repo.markEpisodesWatched(mediaId: '42', title: 'Show', episodes: eps);

    ({int season, int episode, bool fromStart}) next() {
      final item = repo.getContinueWatchingItems().single;
      return (
        season: item.targetSeason,
        episode: item.targetEpisode,
        fromStart: item.startFromBeginning,
      );
    }

    test('fresh show: tick E5, then mark earlier, continue at E6', () async {
      await mark([(season: 1, episode: 5)]);
      await mark([for (var e = 1; e <= 4; e++) (season: 1, episode: e)]);
      expect(next(), (season: 1, episode: 6, fromStart: true));
      expect(repo.getAllHistory().where((h) => h.isWatched).length, 5);
    });

    test('marking an old episode keeps continue on the episode in progress',
        () async {
      await repo.saveProgress(WatchHistory(
        mediaId: '42',
        title: 'Show',
        mediaType: 'tv',
        season: 2,
        episode: 3,
        lastPosition: 10 * _min,
        duration: 40 * _min,
        isWatched: false,
      ));
      await mark([(season: 1, episode: 2)]);
      expect(next(), (season: 2, episode: 3, fromStart: false));
    });

    test('marked rows keep a measured duration', () async {
      await repo.saveProgress(WatchHistory(
        mediaId: '42',
        title: 'Show',
        mediaType: 'tv',
        season: 1,
        episode: 1,
        lastPosition: 5 * _min,
        duration: 42 * _min,
        isWatched: false,
      ));
      await mark([(season: 1, episode: 1)]);
      final row = repo.getProgress('42', mediaType: 'tv', season: 1, episode: 1)!;
      expect(row.isWatched, isTrue);
      expect(row.duration, 42 * _min);
      expect(row.lastPosition, 42 * _min);
    });
  });
}
