/// Title, year and episode read from a file name or a link, for videos that
/// do not come from the catalogue. The title is empty when the address names
/// nothing but a server.
class VideoName {
  const VideoName({required this.title, this.year, this.season, this.episode});

  final String title;
  final int? year;
  final int? season;
  final int? episode;

  bool get isEpisode => season != null && episode != null;

  static final _episode = RegExp(
    r'\b(?:s(\d{1,2})[ ._-]*e(\d{1,3})|(\d{1,2})x(\d{2,3}))\b',
    caseSensitive: false,
  );
  static final _year = RegExp(r'\b(19\d{2}|20\d{2})\b');
  static final _tags = RegExp(
    r'\b(?:2160p|1440p|1080p|720p|576p|480p|360p|4k|uhd|hdr|web-?dl|webrip|web|bluray|blu-ray|'
    r'brrip|bdrip|dvdrip|hdtv|remux|x26[45]|h ?26[45]|hevc|av1|aac|ac3|dts|multi|dual|proper|repack)\b',
    caseSensitive: false,
  );

  factory VideoName.parse(String source) {
    var name = source;
    final uri = Uri.tryParse(source);
    if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
      final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      // master.m3u8 says nothing; the folder above it often does.
      while (parts.isNotEmpty &&
          RegExp(r'^(?:master|index|playlist|video|hls|main|stream|manifest)(?:\.\w+)?$', caseSensitive: false)
              .hasMatch(parts.last)) {
        parts.removeLast();
      }
      if (parts.isEmpty) return const VideoName(title: '');
      name = parts.last;
    } else {
      name = source.split(RegExp(r'[\\/]')).last;
    }
    name = name
        .replaceFirst(RegExp(r'\.(?:mkv|mp4|m4v|avi|mov|webm|ts|m3u8|mpd|wmv|flv)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final ep = _episode.firstMatch(name);
    // A film may be named after a year, so the year is never the first word.
    final year = _year.allMatches(name).where((m) => m.start > 0).lastOrNull;
    final tag = _tags.firstMatch(name);
    final cuts = [
      ?ep?.start,
      ?year?.start,
      if (tag != null && tag.start > 0) tag.start,
    ]..sort();
    final title = (cuts.isEmpty ? name : name.substring(0, cuts.first))
        .replaceAll(RegExp(r'[\s(\[\-]+$'), '')
        .trim();
    return VideoName(
      title: title.isEmpty ? name : title,
      year: int.tryParse(year?.group(1) ?? ''),
      season: int.tryParse(ep?.group(1) ?? ep?.group(3) ?? ''),
      episode: int.tryParse(ep?.group(2) ?? ep?.group(4) ?? ''),
    );
  }
}
