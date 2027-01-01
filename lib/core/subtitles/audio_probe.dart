import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'subtitle_sync.dart';

/// Listens to a video without playing it: a second, silent player decodes
/// only the sound, as fast as the connection allows, and the speech curve is
/// kept. The sound itself is deleted right away.
class AudioProbe {
  AudioProbe({required this.url, this.headers});

  final String url;
  final Map<String, String>? headers;

  static const int _rate = 8000;
  static const Duration _stall = Duration(seconds: 25);

  bool _cancelled = false;
  Player? _player;

  void cancel() {
    _cancelled = true;
    final p = _player;
    _player = null;
    if (p != null) unawaited(p.dispose().catchError((_) {}));
  }

  /// A few stretches spread over the film. Enough for a plain shift.
  Future<List<SpeechWindow>> samples(
    Duration film, {
    void Function(double progress)? onProgress,
  }) async {
    final points = SubtitleSync.samplePoints(film);
    final out = <SpeechWindow>[];
    for (var i = 0; i < points.length && !_cancelled; i++) {
      final level = await _listen(points[i], SubtitleSync.sampleLength);
      if (level != null && level.length > 200) {
        out.add(SpeechWindow(
          start: points[i],
          levels: SubtitleSync.centred(level),
        ));
      }
      onProgress?.call((i + 1) / points.length);
    }
    return out;
  }

  /// The whole film as one curve, for subtitles made for another cut.
  Future<SpeechWindow?> wholeFilm(
    Duration film, {
    void Function(double progress)? onProgress,
  }) async {
    const part = Duration(minutes: 10);
    final cells = film.inMilliseconds ~/ SubtitleSync.step.inMilliseconds;
    final all = Float64List(cells);
    final perPart = part.inMilliseconds ~/ SubtitleSync.step.inMilliseconds;
    for (var at = 0; at < cells; at += perPart) {
      if (_cancelled) return null;
      final level = await _listen(SubtitleSync.step * at, part);
      if (level == null) return null;
      for (var i = 0; i < level.length && i < perPart && at + i < cells; i++) {
        all[at + i] = level[i];
      }
      // A part that came back short stays at its own floor.
      if (level.isNotEmpty) {
        for (var i = level.length; i < perPart && at + i < cells; i++) {
          all[at + i] = level.last;
        }
      }
      onProgress?.call(((at + perPart) / cells).clamp(0.0, 1.0));
    }
    return SpeechWindow(
      start: Duration.zero,
      levels: SubtitleSync.centred(all),
    );
  }

  Future<Float64List?> _listen(Duration start, Duration length) async {
    if (_cancelled) return null;
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/probe_${DateTime.now().microsecondsSinceEpoch}.pcm',
    );
    final player = Player(
      configuration: const PlayerConfiguration(bufferSize: 8 * 1024 * 1024),
    );
    _player = player;
    final done = Completer<bool>();
    void finish(bool ok) {
      if (!done.isCompleted) done.complete(ok);
    }

    final subs = [
      player.stream.completed.listen((c) {
        if (c) finish(true);
      }),
      player.stream.error.listen((e) => debugPrint('Audio probe: $e')),
    ];
    Timer? watchdog;
    try {
      final native = player.platform;
      if (native is! NativePlayer) return null;
      final options = {
        'vid': 'no',
        'sid': 'no',
        'ao': 'pcm',
        'ao-pcm-file': file.path,
        'ao-pcm-waveheader': 'no',
        'audio-format': 's16',
        'audio-samplerate': '$_rate',
        'audio-channels': 'mono',
        'hls-bitrate': 'min',
        'hr-seek': 'yes',
        'start': '${start.inMilliseconds / 1000}',
        'length': '${length.inMilliseconds / 1000}',
      };
      for (final e in options.entries) {
        await native.setProperty(e.key, e.value);
      }
      await player.open(Media(url, httpHeaders: headers), play: true);
      // Ends on its own; the watchdog only catches a dead connection.
      var size = -1;
      watchdog = Timer.periodic(_stall, (_) {
        final now = file.existsSync() ? file.lengthSync() : 0;
        if (_cancelled || now == size) finish(false);
        size = now;
      });
      final ok = await done.future;
      if (_cancelled || !file.existsSync()) return null;
      await player.stop();
      if (!ok && file.lengthSync() < _rate * 2 * 30) return null;
      final level = await _read(file.path);
      // HLS begins up to a packet (about 0.25 s) before the target and still
      // ends on time, so whatever is too long is at the front.
      final want = length.inMilliseconds ~/ SubtitleSync.step.inMilliseconds;
      return level.length > want
          ? Float64List.sublistView(level, level.length - want)
          : level;
    } catch (e) {
      debugPrint('Audio probe failed: $e');
      return null;
    } finally {
      watchdog?.cancel();
      for (final s in subs) {
        unawaited(s.cancel());
      }
      if (identical(_player, player)) {
        _player = null;
        await player.dispose().catchError((_) {});
      }
      if (file.existsSync()) file.deleteSync();
    }
  }

  static Future<Float64List> _read(String path) => Isolate.run(() {
        final bytes = File(path).readAsBytesSync();
        return SubtitleSync.loudness(
          bytes.buffer.asInt16List(0, bytes.length ~/ 2),
          sampleRate: _rate,
        );
      });
}
