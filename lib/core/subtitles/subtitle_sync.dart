import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'subtitle_engine.dart';

/// How active speech is over time in one stretch of the video, one value per
/// [SubtitleSync.step]. Values are centred on zero: above it somebody is
/// probably talking, below it probably not.
class SpeechWindow {
  const SpeechWindow({required this.start, required this.levels});

  /// Position of the first value on the video's own clock.
  final Duration start;
  final Float32List levels;

  Duration get length => SubtitleSync.step * levels.length;
}

/// From [start] on the video's clock, cues are moved by [offset].
class SyncSegment {
  const SyncSegment({required this.start, required this.offset});

  final Duration start;
  final Duration offset;
}

/// Result of matching one subtitle file against the video.
class SyncMatch {
  const SyncMatch({
    required this.scale,
    required this.segments,
    required this.score,
    required this.chance,
  });

  static const SyncMatch none =
      SyncMatch(scale: 1, segments: [], score: 0, chance: 1);

  final double scale;

  /// One entry for a plain shift, more when scenes were cut or added.
  final List<SyncSegment> segments;

  /// How well speech and the corrected subtitle agree, 0 to 1. Comparable
  /// between subtitle files of the same video.
  final double score;

  /// What the same file scores against the speech played backwards, which
  /// by construction cannot fit.
  final double chance;

  double get confidence => chance <= 0 ? 0 : score / chance;

  /// Anything less is not clearly better than chance, and moving the
  /// subtitle would do more harm than good. A best shift of about zero out of
  /// thousands is evidence by itself, so it needs less.
  bool get reliable =>
      segments.isNotEmpty &&
      (score >= 0.12 && confidence >= 1.8 ||
          _inPlace && score >= 0.10 && confidence >= 1.3);

  /// Scores this low are what files of other films get.
  bool get unlikely => score < 0.10;

  bool get _inPlace =>
      scale == 1 && segments.every((s) => s.offset.inMilliseconds.abs() <= 500);

  Duration get offset => segments.isEmpty ? Duration.zero : segments.first.offset;

  /// The subtitle on the video's clock.
  SubtitleDocument retime(SubtitleDocument doc) {
    if (segments.isEmpty) return doc;
    Duration moved(Duration raw, SyncSegment s) =>
        Duration(milliseconds: (raw.inMilliseconds * scale).round()) + s.offset;
    final out = <SubtitleCue>[];
    for (final c in doc.cues) {
      // The segment that still contains the cue once it is moved. In a
      // stretch the video does not have, the nearest one wins.
      var pick = segments.first;
      var miss = double.infinity;
      for (var i = 0; i < segments.length; i++) {
        final at = moved(c.start, segments[i]).inMilliseconds.toDouble();
        final from = i == 0
            ? double.negativeInfinity
            : segments[i].start.inMilliseconds.toDouble();
        final to = i + 1 < segments.length
            ? segments[i + 1].start.inMilliseconds.toDouble()
            : double.infinity;
        final d = at < from ? from - at : (at >= to ? at - to : 0.0);
        if (d < miss) {
          miss = d;
          pick = segments[i];
        }
      }
      final end = moved(c.end, pick);
      if (end <= Duration.zero) continue;
      final start = moved(c.start, pick);
      out.add(SubtitleCue(
        start: start.isNegative ? Duration.zero : start,
        end: end,
        text: c.text,
      ));
    }
    return SubtitleDocument(out);
  }
}

/// Finds the offset and the frame-rate scale that put a subtitle on the
/// video's clock, by comparing when subtitles are on screen with when people
/// speak (or with another subtitle that is known to be in time).
class SubtitleSync {
  SubtitleSync._();

  static const Duration step = Duration(milliseconds: 50);
  static const int _stepMs = 50;
  static const Duration sampleLength = Duration(seconds: 150);
  static const int maxOffsetMs = 90000;

  /// Ratios between the frame rates films are released in.
  static const List<double> scales = [
    1.0,
    25 / 23.976,
    23.976 / 25,
    25 / 24,
    24 / 25,
    24 / 23.976,
    23.976 / 24,
  ];

  /// Where to listen: [count] stretches spread over the film, leaving out the
  /// opening titles and the end credits.
  static List<Duration> samplePoints(
    Duration film, {
    int count = 6,
    Duration length = sampleLength,
  }) {
    final total = film.inSeconds;
    final len = length.inSeconds;
    if (total <= len * 1.5) return const [Duration.zero];
    final from = total * 0.06;
    final to = total * 0.90 - len;
    final n = math.max(1, math.min(count, ((to - from) / len).floor() + 1));
    if (n == 1) return [Duration(seconds: ((from + to) / 2).round())];
    return [
      for (var i = 0; i < n; i++)
        Duration(seconds: (from + (to - from) * i / (n - 1)).round()),
    ];
  }

  /// Turns 16-bit mono PCM into a speech curve.
  static SpeechWindow fromPcm(
    Int16List pcm, {
    required int sampleRate,
    required Duration start,
  }) =>
      SpeechWindow(
        start: start,
        levels: centred(loudness(pcm, sampleRate: sampleRate)),
      );

  /// Log energy of the voice band per [step].
  static Float64List loudness(Int16List pcm, {required int sampleRate}) {
    final hop = sampleRate * _stepMs ~/ 1000;
    final n = hop == 0 ? 0 : pcm.length ~/ hop;
    final level = Float64List(n);
    final high = _Biquad.highPass(sampleRate, 250);
    final low = _Biquad.lowPass(sampleRate, math.min(3200, sampleRate * 0.45));
    for (var i = 0; i < n; i++) {
      var sum = 0.0;
      for (var k = i * hop; k < (i + 1) * hop; k++) {
        final v = low.next(high.next(pcm[k] / 32768));
        sum += v * v;
      }
      level[i] = math.log(sum / hop + 1e-8);
    }
    return level;
  }

  /// Uses a subtitle that already fits the video (one that came with the
  /// stream) as the clock.
  static SpeechWindow fromDocument(SubtitleDocument doc) {
    final n = doc.lastCueEnd.inMilliseconds ~/ _stepMs + 1;
    final levels = Float32List(n)..fillRange(0, n, -1);
    for (final c in doc.cues) {
      final a = (c.start.inMilliseconds ~/ _stepMs).clamp(0, n);
      final b = (c.end.inMilliseconds ~/ _stepMs).clamp(a, n);
      levels.fillRange(a, b, 1);
    }
    return SpeechWindow(start: Duration.zero, levels: levels);
  }

  /// Measures loudness against its surroundings (about 12 s), so music and
  /// noise floors drop out, and limits outliers such as explosions.
  static Float32List centred(Float64List x) {
    final n = x.length;
    final out = Float32List(n);
    if (n == 0) return out;
    const half = 120;
    final sum = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      sum[i + 1] = sum[i] + x[i];
    }
    var spread = 0.0;
    for (var i = 0; i < n; i++) {
      final a = math.max(0, i - half);
      final b = math.min(n, i + half + 1);
      final d = x[i] - (sum[b] - sum[a]) / (b - a);
      out[i] = d;
      spread += d * d;
    }
    spread = math.sqrt(spread / n);
    if (spread < 1e-6) return Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = (out[i] / spread).clamp(-1.5, 1.5);
    }
    return out;
  }

  /// Best single shift (and frame-rate scale) for [doc]. Works on a few
  /// samples of the film. CPU bound; use [matchAll] from the UI.
  static SyncMatch match(List<SpeechWindow> speech, SubtitleDocument doc) {
    if (!_usable(speech, doc)) return SyncMatch.none;
    final backwards = [for (final w in speech) _reversed(w)];
    var best = SyncMatch.none;
    for (final scale in scales) {
      final on = _mask(doc, scale);
      final hit = _peak(_correlate(speech, on));
      // A frame-rate change must earn its place over a plain shift.
      if (hit.score - (scale == 1.0 ? 0.0 : 0.01) <= best.score) continue;
      best = SyncMatch(
        scale: scale,
        segments: [SyncSegment(start: Duration.zero, offset: hit.offset)],
        score: hit.score,
        chance: _peak(_correlate(backwards, on)).score,
      );
    }
    return best;
  }

  /// Like [match], but lets the shift change along the film, for subtitles
  /// made for another cut. Needs the sound of the whole film.
  static SyncMatch matchPieces(SpeechWindow film, SubtitleDocument doc) {
    if (!_usable([film], doc)) return SyncMatch.none;
    final backwards = _reversed(film);
    var best = SyncMatch.none;
    // The path itself follows 0.1 % differences such as 24 to 23.976.
    for (final scale in const [1.0, 25 / 23.976, 23.976 / 25]) {
      final on = _mask(doc, scale);
      final path = _bestPath(film, on);
      if (path.score - (scale == 1.0 ? 0.0 : 0.01) <= best.score) continue;
      best = SyncMatch(
        scale: scale,
        segments: path.segments,
        score: path.score,
        chance: _bestPath(backwards, on).score,
      );
    }
    return best;
  }

  /// Matches several files without blocking the UI.
  static Future<List<SyncMatch>> matchAll(
    List<SpeechWindow> speech,
    List<SubtitleDocument> docs, {
    bool pieces = false,
  }) =>
      Isolate.run(() => [
            for (final d in docs)
              pieces ? matchPieces(speech.first, d) : match(speech, d),
          ]);

  static bool _usable(List<SpeechWindow> speech, SubtitleDocument doc) =>
      doc.cues.length >= 8 &&
      speech.fold(0, (n, w) => n + w.levels.length) >= 2400;

  static SpeechWindow _reversed(SpeechWindow w) => SpeechWindow(
        start: w.start,
        levels: Float32List.fromList(w.levels.reversed.toList()),
      );

  static const int _shifts = 2 * maxOffsetMs ~/ _stepMs + 1;
  static const int _mid = _shifts ~/ 2;

  /// 1 where a cue is on screen, per step.
  static Uint8List _mask(SubtitleDocument doc, double scale) {
    final cells =
        (doc.lastCueEnd.inMilliseconds * scale).round() ~/ _stepMs + 2;
    final on = Uint8List(cells);
    for (final c in doc.cues) {
      final a = (c.start.inMilliseconds * scale / _stepMs).round().clamp(0, cells);
      final b = (c.end.inMilliseconds * scale / _stepMs).round().clamp(a, cells);
      on.fillRange(a, b, 1);
    }
    return on;
  }

  /// For every shift: the sum of [levels] from [from] to [to] under the
  /// shifted cues, and how many steps were covered.
  static void _overlap(
    SpeechWindow w,
    int from,
    int to,
    Uint8List on,
    Float64List hits,
    Float64List active,
  ) {
    final first = w.start.inMilliseconds ~/ _stepMs;
    final x = w.levels;
    final cells = on.length;
    for (var s = 0; s < _shifts; s++) {
      final base = first - (s - _mid);
      final a = math.max(from, -base);
      final b = math.min(to, cells - base);
      var h = 0.0;
      var n = 0;
      for (var i = a; i < b; i++) {
        if (on[base + i] != 0) {
          h += x[i];
          n++;
        }
      }
      hits[s] += h;
      active[s] += n;
    }
  }

  /// Pearson correlation for each shift, over all windows together.
  static Float64List _correlate(List<SpeechWindow> speech, Uint8List on) {
    final hits = Float64List(_shifts);
    final active = Float64List(_shifts);
    var n = 0;
    var sum = 0.0, squares = 0.0;
    for (final w in speech) {
      n += w.levels.length;
      for (final v in w.levels) {
        sum += v;
        squares += v * v;
      }
      _overlap(w, 0, w.levels.length, on, hits, active);
    }
    final varX = squares - sum * sum / n;
    final r = Float64List(_shifts);
    if (varX <= 0) return r;
    for (var s = 0; s < _shifts; s++) {
      final a = active[s];
      // Nearly always on or off says nothing about timing.
      if (a < n * 0.04 || a > n * 0.97) continue;
      r[s] = (hits[s] - sum * a / n) / math.sqrt(varX * (a - a * a / n));
    }
    return r;
  }

  static ({Duration offset, double score}) _peak(Float64List r) {
    var p = 0;
    for (var s = 1; s < _shifts; s++) {
      if (r[s] > r[p]) p = s;
    }
    return (offset: Duration(milliseconds: (p - _mid) * _stepMs), score: r[p]);
  }

  /// Follows the best shift through the film in 30 s blocks. Staying put (or
  /// drifting by one step) is free, a jump costs about as much as a minute
  /// of well matched speech gains.
  static ({List<SyncSegment> segments, double score}) _bestPath(
    SpeechWindow film,
    Uint8List on,
  ) {
    const block = 30000 ~/ _stepMs;
    const jump = 260.0;
    const drift = 6.0;
    final n = film.levels.length;
    final blocks = math.max(1, n ~/ block);
    var mean = 0.0, squares = 0.0;
    for (final v in film.levels) {
      mean += v;
      squares += v * v;
    }
    mean /= n;
    final sd = math.sqrt(math.max(1e-9, squares / n - mean * mean));

    var total = Float64List(_shifts);
    var covered = Float64List(_shifts);
    final from = List.generate(blocks, (_) => Int32List(_shifts));
    for (var b = 0; b < blocks; b++) {
      final hits = Float64List(_shifts);
      final active = Float64List(_shifts);
      _overlap(film, b * block, b == blocks - 1 ? n : (b + 1) * block, on, hits, active);
      var top = 0;
      for (var s = 1; s < _shifts; s++) {
        if (total[s] > total[top]) top = s;
      }
      final next = Float64List(_shifts);
      final nextCovered = Float64List(_shifts);
      for (var s = 0; s < _shifts; s++) {
        var p = s;
        if (s > 0 && total[s - 1] - drift > total[p]) p = s - 1;
        if (s + 1 < _shifts && total[s + 1] - drift > total[p] - (p == s ? 0 : drift)) {
          p = s + 1;
        }
        var v = total[p] - (p == s ? 0 : drift);
        if (b > 0 && total[top] - jump > v) {
          p = top;
          v = total[top] - jump;
        }
        from[b][s] = p;
        next[s] = v + (hits[s] - mean * active[s]) / sd;
        nextCovered[s] = covered[p] + active[s];
      }
      total = next;
      covered = nextCovered;
    }
    var s = 0;
    for (var i = 1; i < _shifts; i++) {
      if (total[i] > total[s]) s = i;
    }
    final a = covered[s];
    final score =
        a <= 0 || a >= n ? 0.0 : total[s] / math.sqrt(n * (a - a * a / n));
    final shifts = List.filled(blocks, 0);
    for (var b = blocks - 1; b >= 0; b--) {
      shifts[b] = s;
      s = from[b][s];
    }
    return (
      segments: [
        for (var b = 0; b < blocks; b++)
          if (b == 0 || shifts[b] != shifts[b - 1])
            SyncSegment(
              start: film.start + step * (b * block),
              offset: Duration(milliseconds: (shifts[b] - _mid) * _stepMs),
            ),
      ],
      score: score,
    );
  }
}

class _Biquad {
  _Biquad._(this.b0, this.b1, this.b2, this.a1, this.a2);

  factory _Biquad.lowPass(int rate, double hz) => _Biquad._make(rate, hz, false);
  factory _Biquad.highPass(int rate, double hz) => _Biquad._make(rate, hz, true);

  factory _Biquad._make(int rate, double hz, bool high) {
    final w = 2 * math.pi * hz / rate;
    final c = math.cos(w);
    final alpha = math.sin(w) / math.sqrt2;
    final a0 = 1 + alpha;
    final edge = high ? (1 + c) / 2 : (1 - c) / 2;
    return _Biquad._(
      edge / a0,
      (high ? -(1 + c) : 1 - c) / a0,
      edge / a0,
      -2 * c / a0,
      (1 - alpha) / a0,
    );
  }

  final double b0, b1, b2, a1, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  double next(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}
