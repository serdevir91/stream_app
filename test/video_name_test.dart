import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/subtitles/video_name.dart';

void main() {
  void check(String from, String title, {int? year, int? season, int? episode}) {
    test(from, () {
      final v = VideoName.parse(from);
      expect((v.title, v.year, v.season, v.episode), (title, year, season, episode));
    });
  }

  check('/sdcard/Movies/Tears.of.Steel.2012.1080p.WEB-DL.mkv', 'Tears of Steel', year: 2012);
  check('Night of the Living Dead (1968).mp4', 'Night of the Living Dead', year: 1968);
  check('Some.Show.S02E05.720p.HDTV.x264.mkv', 'Some Show', season: 2, episode: 5);
  check('Some Show 1x07.avi', 'Some Show', season: 1, episode: 7);
  check('2012.2009.BluRay.mkv', '2012', year: 2009);
  check(r'C:\Films\sintel.mp4', 'sintel');
  check('https://host.example/films/Sintel%202010/hls/master.m3u8?t=1', 'Sintel', year: 2010);
  check('https://host.example/hls/master.m3u8', '');
}
