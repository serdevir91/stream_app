import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/backend/mirrors.dart';

void main() {
  Map<String, dynamic> s(String provider, String title, [String url = '']) =>
      {'provider': provider, 'title': title, 'url': url};

  test('matches VidBox mirrors by provider or title', () {
    expect(streamMatchesMirror(s('VidBox - Cargo', 'VidBox (Cargo 1080p)'), 'cargo'), isTrue);
    expect(streamMatchesMirror(s('VidBox - Vidx', 'VidBox (Vidx 1080p)'), 'cargo'), isFalse);
    expect(streamMatchesMirror(s('VidBox - Cabin', 'VidBox (Cabin HD)'), 'CABIN'), isTrue);
  });

  test('does not match substrings of URLs or other names', () {
    expect(streamMatchesMirror(s('VidSrc', 'VidSrc', 'https://x.tile.example/e'), 'tile'), isFalse);
    expect(streamMatchesMirror(s('VidBox - Halo', 'VidBox (Halo HD)'), 'auto'), isFalse);
  });

  test('every mirror key has a label', () {
    for (final m in vidBoxMirrors) {
      expect(mirrorLabel(m)[0], m[0].toUpperCase());
    }
  });
}
