/// VidBox mirror servers, in the order the add-on returns them.
const List<String> vidBoxMirrors = [
  'vidx', 'cargo', 'cabin', 'boxr', 'tile', 'cube', 'hatch', 'gale', 'glow',
  'veil', 'pixel', 'halo', 'crate', 'aero', 'comet', 'pulse', 'tide',
  'umbra', 'stash',
];

/// Display name for a mirror key ('vidx' -> 'Vidx').
String mirrorLabel(String key) =>
    key.isEmpty ? key : key[0].toUpperCase() + key.substring(1);

/// Whether [stream] comes from [mirror]. Matches the provider name
/// ('VidBox - Cargo') rather than any substring of the URL, so 'tile' does
/// not match an unrelated link.
bool streamMatchesMirror(Map<String, dynamic> stream, String mirror) {
  final m = mirror.trim().toLowerCase();
  if (m.isEmpty || m == 'auto') return false;
  final provider = (stream['provider'] ?? '').toString().toLowerCase();
  final title = (stream['title'] ?? '').toString().toLowerCase();
  return provider == m ||
      provider.endsWith(' - $m') ||
      title.contains('($m ') ||
      title.contains('($m)');
}
