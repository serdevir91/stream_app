import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/subtitles/audio_probe.dart';
import 'package:stream_app/core/subtitles/online_subtitle_repository.dart';
import 'package:stream_app/core/subtitles/subtitle_engine.dart';
import 'package:stream_app/core/subtitles/subtitle_sync.dart';
import 'package:stream_app/features/player/presentation/subtitles/subtitle_session.dart';

/// Irregular dialogue, as in a film.
SubtitleDocument film(int seed, {int seconds = 2400}) {
  final r = Random(seed);
  final cues = <SubtitleCue>[];
  var t = 20000;
  while (t < seconds * 1000) {
    final len = 800 + r.nextInt(3200);
    cues.add(SubtitleCue(
      start: Duration(milliseconds: t),
      end: Duration(milliseconds: t + len),
      text: 'line ${cues.length}',
    ));
    t += len + (r.nextInt(4) == 0 ? 4000 + r.nextInt(20000) : r.nextInt(1500));
  }
  return SubtitleDocument(cues);
}

/// Speech that follows [doc] loosely: late starts, noise, music.
SpeechWindow speechOf(SubtitleDocument doc, {int seed = 1, int seconds = 2400}) {
  final r = Random(seed);
  final x = Float64List(seconds * 20);
  for (var i = 0; i < x.length; i++) {
    x[i] = r.nextDouble() * 3 + sin(i / 300);
  }
  for (final c in doc.cues) {
    final a = c.start.inMilliseconds ~/ 50 + r.nextInt(5);
    final b = c.end.inMilliseconds ~/ 50 - r.nextInt(12);
    for (var i = a; i < b && i < x.length; i++) {
      x[i] += 1.6;
    }
  }
  return SpeechWindow(start: Duration.zero, levels: SubtitleSync.centred(x));
}

SpeechWindow cut(SpeechWindow w, int from, int seconds) => SpeechWindow(
      start: Duration(seconds: from),
      levels: Float32List.sublistView(w.levels, from * 20, (from + seconds) * 20),
    );

SubtitleDocument moved(SubtitleDocument d, double offset, [double scale = 1]) =>
    SubtitleEngine.parse(
      d.toSrt(SubtitleTiming(offsetSeconds: offset, scale: scale)),
    );

int worstError(SubtitleDocument a, SubtitleDocument b) {
  final byText = {for (final c in b.cues) c.text: c.start};
  var worst = 0;
  for (final c in a.cues) {
    worst = max(worst, (c.start - byText[c.text]!).inMilliseconds.abs());
  }
  return worst;
}

/// Its samples say nothing, the whole sound does.
class DeafSamples extends FakeProbe {
  DeafSamples(super.speech);

  @override
  Future<List<SpeechWindow>> samples(Duration film, {void Function(double)? onProgress}) async {
    final r = Random(5);
    return [
      for (final s in [200, 900])
        SpeechWindow(
          start: Duration(seconds: s),
          levels: Float32List.fromList([for (var i = 0; i < 3000; i++) r.nextDouble() * 2 - 1]),
        ),
    ];
  }
}

class FakeProbe extends AudioProbe {
  FakeProbe(this.speech) : super(url: 'x');
  final SpeechWindow? speech;

  @override
  Future<List<SpeechWindow>> samples(Duration film, {void Function(double)? onProgress}) async =>
      [if (speech != null) for (final s in [200, 900, 1700]) cut(speech!, s, 150)];

  @override
  Future<SpeechWindow?> wholeFilm(Duration film, {void Function(double)? onProgress}) async => speech;
}

void main() {
  final doc = film(3);
  final speech = speechOf(doc);
  final samples = [for (final s in [200, 900, 1700]) cut(speech, s, 150)];

  test('finds a plain shift from samples', () {
    for (final off in [0.0, 7.3, -41.0]) {
      final m = SubtitleSync.match(samples, moved(doc, off));
      expect(m.reliable, isTrue, reason: '$off: ${m.score}/${m.confidence}');
      expect(worstError(m.retime(moved(doc, off)), doc), lessThan(250));
    }
  });

  test('finds a frame-rate difference', () {
    final bad = moved(doc, 4, 25 / 23.976);
    final m = SubtitleSync.match(samples, bad);
    expect(m.reliable, isTrue);
    expect(worstError(m.retime(bad), doc), lessThan(350));
  });

  test('repairs a subtitle made for another cut', () {
    final bad = SubtitleDocument([
      for (final c in doc.cues)
        SubtitleCue(
          start: c.start - Duration(seconds: c.start.inSeconds > 1400 ? 28 : (c.start.inSeconds > 700 ? 12 : 0)),
          end: c.end - Duration(seconds: c.start.inSeconds > 1400 ? 28 : (c.start.inSeconds > 700 ? 12 : 0)),
          text: c.text,
        ),
    ]);
    final m = SubtitleSync.matchPieces(speech, bad);
    expect(m.reliable, isTrue);
    final fixed = m.retime(bad);
    final byText = {for (final c in doc.cues) c.text: c.start};
    final off = fixed.cues.where((c) => (c.start - byText[c.text]!).inMilliseconds.abs() > 400);
    // Only cues around the two joins may be unsure.
    expect(off.length, lessThan(doc.cues.length * 0.05));
  });

  test('refuses subtitles of another film', () {
    for (var seed = 50; seed < 62; seed++) {
      expect(SubtitleSync.match(samples, film(seed)).reliable, isFalse, reason: 'samples $seed');
      expect(SubtitleSync.matchPieces(speech, film(seed)).reliable, isFalse, reason: 'film $seed');
    }
  });

  test('uses another subtitle as the clock', () {
    final m = SubtitleSync.matchPieces(SubtitleSync.fromDocument(doc), moved(doc, -12.5));
    expect(m.reliable, isTrue);
    expect(m.offset.inMilliseconds, closeTo(12500, 60));
  });

  test('samplePoints stay inside the film', () {
    for (final s in [100, 300, 734, 2700, 7200]) {
      final p = SubtitleSync.samplePoints(Duration(seconds: s));
      expect(p, isNotEmpty);
      for (final x in p) {
        expect(x.inSeconds, lessThan(s));
      }
    }
  });

  group('session', () {
    OnlineSubtitleResult sub(String id, {String lang = 'tr'}) =>
        OnlineSubtitleResult(url: 'http://t/$id', label: id, languageCode: lang);
    SubtitleSession make(Map<String, SubtitleDocument> files, SpeechWindow? heard, {bool byName = false}) =>
        SubtitleSession(
          search: (l) async => [
            for (final k in files.keys)
              if (k.startsWith(l)) byName ? sub(k, lang: l).asNameMatch() : sub(k, lang: l),
          ],
          loader: (s) async => files[s.label]!.toSrt().codeUnits,
          probe: (_) => FakeProbe(heard),
        );
    const video = PlayingVideo(url: 'x', duration: Duration(seconds: 2400));

    test('drops the wrong file and times the right one', () async {
      final s = make({'tr-wrong': film(77), 'tr-right': moved(doc, 9)}, speech);
      await s.start(['tr', 'en'], video: () async => video);
      expect(s.phase, SyncPhase.synced);
      expect(s.active!.subtitle.label, 'tr-right');
      expect(worstError(s.document, doc), lessThan(250));
    });

    test('keeps the file as it is when the sound says nothing', () async {
      final s = make({'tr-a': moved(doc, 9)}, null);
      await s.start(['tr'], video: () async => video);
      expect(s.phase, SyncPhase.unverified);
      expect(s.document.cues.first.start, moved(doc, 9).cues.first.start);
    });

    test('a name match of another film is turned off', () async {
      final s = make({'tr-wrong': film(77)}, speech, byName: true);
      await s.start(['tr'], video: () async => video);
      expect(s.active, isNull);
      expect(s.document.isEmpty, isTrue);
    });

    test('a name match that fits is timed', () async {
      final s = make({'tr-late': moved(doc, 9)}, speech, byName: true);
      await s.start(['tr'], video: () async => video);
      expect(s.phase, SyncPhase.synced);
      expect(worstError(s.document, doc), lessThan(250));
    });

    test('a name match stays when the sound says nothing', () async {
      final s = make({'tr-a': doc}, null, byName: true);
      await s.start(['tr'], video: () async => video);
      expect(s.active, isNotNull);
    });

    test('hears all of a short video when samples say nothing', () async {
      Future<SyncPhase> phaseFor(int minutes, {bool metered = false}) async {
        final s = SubtitleSession(
          search: (l) async => [sub('a')],
          loader: (_) async => moved(doc, 9).toSrt().codeUnits,
          probe: (_) => DeafSamples(speech),
        );
        await s.start(['tr'], video: () async =>
            PlayingVideo(url: 'x', duration: Duration(minutes: minutes), metered: metered));
        return s.phase;
      }

      expect(await phaseFor(25), SyncPhase.synced);
      expect(await phaseFor(90), SyncPhase.unverified);
      expect(await phaseFor(25, metered: true), SyncPhase.unverified);
    });

    test('falls back to the next language', () async {
      final s = make({'en-a': doc}, speech);
      await s.start(['tr', 'en'], video: () async => video);
      expect(s.active!.subtitle.languageCode, 'en');
    });

    test('off during listening stays off', () async {
      final s = make({'tr-a': doc}, speech);
      final f = s.start(['tr'], video: () async => video);
      await Future<void>.delayed(Duration.zero);
      s.turnOff();
      await f;
      expect(s.active, isNull);
      expect(s.document.isEmpty, isTrue);
    });
  });
}
