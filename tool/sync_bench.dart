// Measures subtitle sync on real films. For every <name>.pcm (s16le, mono,
// 16 kHz) in the folder, its own <name>.<lang>.srt files must be put in time
// and the files of the other films must be refused.
//   dart run tool/sync_bench.dart <folder>
import 'dart:io';
import 'dart:typed_data';

import 'package:stream_app/core/subtitles/subtitle_engine.dart';
import 'package:stream_app/core/subtitles/subtitle_sync.dart';

void main(List<String> a) {
  final files = Directory(a[0]).listSync().whereType<File>().toList();
  String base(File f) => f.path.split('/').last;
  final subs = {
    for (final f in files)
      if (base(f).endsWith('.srt')) base(f): SubtitleEngine.parseBytes(f.readAsBytesSync()),
  };
  for (final f in files.where((f) => f.path.endsWith('.pcm'))) {
    final name = base(f).replaceAll('.pcm', '');
    final bytes = f.readAsBytesSync();
    final pcm = bytes.buffer.asInt16List(0, bytes.length ~/ 2);
    final total = pcm.length ~/ 16000;
    for (final pieces in [false, true]) {
      SpeechWindow cut(int from, int to) => SubtitleSync.fromPcm(
            Int16List.sublistView(pcm, from * 16000, to * 16000),
            sampleRate: 16000,
            start: Duration(seconds: from),
          );
      final speech = pieces
          ? [cut(0, total)]
          : [
              for (final s in SubtitleSync.samplePoints(Duration(seconds: total)))
                cut(s.inSeconds, (s + SubtitleSync.sampleLength).inSeconds.clamp(0, total)),
            ];
      final own = <String>[], other = <String>[];
      for (final e in subs.entries) {
        final mine = e.key.startsWith('$name.');
        for (final (off, sc) in mine ? [(0.0, 1.0), (-17.4, 1.0), (3.0, 25 / 23.976)] : [(0.0, 1.0), (31.0, 1.0)]) {
          final shifted = SubtitleEngine.parse(e.value.toSrt(SubtitleTiming(offsetSeconds: off, scale: sc)));
          final m = pieces ? SubtitleSync.matchPieces(speech.single, shifted) : SubtitleSync.match(speech, shifted);
          final line = '${m.score.toStringAsFixed(3)}/${m.confidence.toStringAsFixed(2)}';
          if (mine) {
            own.add('${e.key.split('.')[1]}($off) ${m.reliable ? 'OK' : '--'} $line x${m.scale.toStringAsFixed(4)} '
                '${m.segments.map((s) => '${s.start.inSeconds}s:${s.offset.inMilliseconds / 1000}').take(6).join(' ')}');
          } else if (m.reliable) {
            other.add('${e.key} $line');
          }
        }
      }
      stdout.writeln('== $name ${pieces ? 'whole film' : 'samples'}\n   ${own.join('\n   ')}\n   WRONG FILM ACCEPTED: $other');
    }
  }
}
