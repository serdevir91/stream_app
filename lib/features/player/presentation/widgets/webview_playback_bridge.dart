import 'dart:convert';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show BoxFit;

import '../../../../core/subtitles/subtitle_engine.dart';
import 'playback_bridge.dart';

/// A subtitle track exposed by the web page's own `<video>` or JS player.
@immutable
class WebViewSubtitleTrack {
  const WebViewSubtitleTrack({
    required this.id,
    required this.label,
    this.language = '',
    this.selected = false,
  });

  final String id;
  final String label;
  final String language;
  final bool selected;
}

typedef WebViewCommandSender = Future<void> Function(
  Map<String, dynamic> command, {
  bool broadcast,
});

/// Connects Stream App's [PlaybackBridge] / [PlayerControls] to an HTML5
/// `<video>` playing inside a WebView, keeping the video element in place.
class WebViewPlaybackBridge extends PlaybackBridge {
  WebViewPlaybackBridge({
    required this.sendCommand,
    this.onReferenceSubtitles,
    this.onStateReported,
  });

  final WebViewCommandSender sendCommand;

  /// Fired once a reference caption timeline is discovered on the `<video>`.
  final void Function(SubtitleDocument reference)? onReferenceSubtitles;

  /// Fired on every state payload so watch-history / resume tracking stays in sync.
  final void Function(Duration position, Duration duration, bool playing)?
      onStateReported;

  /// True while an active `<video>` is adopted in the WebView.
  final ValueNotifier<bool> hasVideo = ValueNotifier(false);

  /// Bumped whenever qualities, audio tracks, or subtitle tracks change.
  final ValueNotifier<int> _tracksVersion = ValueNotifier(0);

  @override
  ValueListenable<int> get tracksChanged => _tracksVersion;

  List<QualityOption> _qualities = const [];
  List<AudioOption> _audioTracks = const [];
  List<WebViewSubtitleTrack> _subtitleTracks = const [];
  Size? _videoSize;

  final Stopwatch _clock = Stopwatch();
  Duration _lastReportedPos = Duration.zero;
  bool _disposed = false;

  List<WebViewSubtitleTrack> get subtitleTracks => _subtitleTracks;

  /// Smoothly extrapolated playback position between JS `timeupdate` reports.
  Duration get interpolatedPosition {
    final s = state.value;
    if (!s.playing || s.buffering || !_clock.isRunning) {
      return _lastReportedPos;
    }
    final deltaMs =
        (_clock.elapsedMilliseconds * s.rate).round().clamp(0, 2500);
    final next = _lastReportedPos + Duration(milliseconds: deltaMs);
    if (s.duration > Duration.zero && next > s.duration) return s.duration;
    return next;
  }

  /// Parses an incoming message from `assets/player/embed_bridge.js`.
  /// Returns true when the payload was handled as a player bridge message.
  bool handleMessage(dynamic raw) {
    if (_disposed) return false;
    Map<dynamic, dynamic>? data;
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) data = decoded;
      } catch (_) {
        return false;
      }
    } else if (raw is Map) {
      data = raw;
    }
    if (data == null) return false;

    final type = data['type']?.toString();
    if (type == 'detached') {
      _clock.stop();
      if (hasVideo.value) hasVideo.value = false;
      return true;
    }

    if (type == 'referenceCues') {
      final rawCues = data['cues'];
      if (rawCues is List && rawCues.length >= 20) {
        final cues = <SubtitleCue>[];
        for (final entry in rawCues) {
          if (entry is List && entry.length >= 2) {
            final startMs = (entry[0] as num?)?.round();
            final endMs = (entry[1] as num?)?.round();
            if (startMs != null && endMs != null && endMs > startMs) {
              cues.add(
                SubtitleCue(
                  start: Duration(milliseconds: startMs),
                  end: Duration(milliseconds: endMs),
                  text: 'x',
                ),
              );
            }
          }
        }
        if (cues.length >= 20) {
          onReferenceSubtitles?.call(SubtitleDocument(cues));
        }
      }
      return true;
    }

    if (type != 'state') return false;

    final currentSec = _num(data['currentTime']) ?? 0.0;
    final durationSec = _num(data['duration']) ?? 0.0;
    final bufferedSec = _num(data['buffered']) ?? 0.0;
    final rate = (_num(data['rate']) ?? 1.0).clamp(0.25, 4.0);
    final playing = data['playing'] == true;
    final buffering = data['buffering'] == true;
    final attached = data['attached'] == true;

    final pos = Duration(milliseconds: (currentSec * 1000).round().clamp(0, 86400000));
    final dur = Duration(milliseconds: (durationSec * 1000).round().clamp(0, 86400000));
    final buf = Duration(milliseconds: (bufferedSec * 1000).round().clamp(0, 86400000));

    final w = _num(data['width']) ?? 0.0;
    final h = _num(data['height']) ?? 0.0;
    if (w > 0 && h > 0) {
      _videoSize = Size(w, h);
    }

    var tracksUpdated = false;
    if (data.containsKey('qualities')) {
      final list = _parseQualities(data['qualities']);
      _qualities = list;
      tracksUpdated = true;
    }
    if (data.containsKey('audioTracks')) {
      final list = _parseAudioTracks(data['audioTracks']);
      _audioTracks = list;
      tracksUpdated = true;
    }
    if (data.containsKey('subtitleTracks')) {
      final list = _parseSubtitleTracks(data['subtitleTracks']);
      _subtitleTracks = list;
      tracksUpdated = true;
    }

    _lastReportedPos = pos;
    _clock.reset();
    if (playing && !buffering) {
      _clock.start();
    } else {
      _clock.stop();
    }

    final prev = state.value;
    final immediate = prev.playing != playing ||
        prev.buffering != buffering ||
        prev.duration != dur ||
        prev.rate != rate ||
        !hasVideo.value;

    publish(
      PlaybackSnapshot(
        position: pos,
        duration: dur,
        buffered: buf,
        playing: playing,
        buffering: buffering,
        rate: rate,
      ),
      immediate: immediate,
    );

    if (attached && !hasVideo.value) {
      hasVideo.value = true;
    }
    if (tracksUpdated) {
      _tracksVersion.value++;
    }
    onStateReported?.call(pos, dur, playing);
    return true;
  }

  static double? _num(dynamic v) {
    if (v is num) return v.isFinite ? v.toDouble() : null;
    if (v is String) {
      final parsed = double.tryParse(v);
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }

  static List<QualityOption> _parseQualities(dynamic raw) {
    if (raw is! List) return const [];
    final out = <QualityOption>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final height = (item['height'] as num?)?.toInt();
      final bitrate = (item['bitrate'] as num?)?.toInt();
      out.add(
        QualityOption(
          id: id,
          height: (height != null && height > 0) ? height : null,
          bitrate: (bitrate != null && bitrate > 0) ? bitrate : null,
          selected: item['selected'] == true,
        ),
      );
    }
    out.sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
    return out;
  }

  static List<AudioOption> _parseAudioTracks(dynamic raw) {
    if (raw is! List) return const [];
    final out = <AudioOption>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      final label = item['label']?.toString() ?? '';
      if (id.isEmpty || label.isEmpty) continue;
      out.add(
        AudioOption(
          id: id,
          label: label,
          selected: item['selected'] == true,
        ),
      );
    }
    return out;
  }

  static List<WebViewSubtitleTrack> _parseSubtitleTracks(dynamic raw) {
    if (raw is! List) return const [];
    final out = <WebViewSubtitleTrack>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      final label = item['label']?.toString() ?? '';
      if (id.isEmpty || label.isEmpty) continue;
      out.add(
        WebViewSubtitleTrack(
          id: id,
          label: label,
          language: item['language']?.toString() ?? '',
          selected: item['selected'] == true,
        ),
      );
    }
    return out;
  }

  @override
  bool get supportsQuality => _qualities.isNotEmpty;

  @override
  Size? get videoSize => _videoSize;

  @override
  Future<void> play() => sendCommand(const {'action': 'play'});

  @override
  Future<void> pause() => sendCommand(const {'action': 'pause'});

  @override
  Future<void> seek(Duration position) {
    final sec = position.inMilliseconds / 1000.0;
    _lastReportedPos = position;
    _clock.reset();
    if (state.value.playing) _clock.start();
    publish(
      PlaybackSnapshot(
        position: position,
        duration: state.value.duration,
        buffered: state.value.buffered,
        playing: state.value.playing,
        buffering: state.value.buffering,
        rate: state.value.rate,
      ),
      immediate: true,
    );
    return sendCommand({'action': 'seek', 'seconds': sec});
  }

  @override
  Future<void> setRate(double rate) =>
      sendCommand({'action': 'setRate', 'rate': rate});

  @override
  Future<List<QualityOption>> qualities() async => _qualities;

  @override
  Future<void> selectQuality(QualityOption? option) =>
      sendCommand({'action': 'selectQuality', 'id': option?.id});

  @override
  Future<List<AudioOption>> audioTracks() async => _audioTracks;

  @override
  Future<void> selectAudio(AudioOption option) =>
      sendCommand({'action': 'selectAudio', 'id': option.id});

  Future<void> selectSubtitleTrack(String? id) =>
      sendCommand({'action': 'selectSubtitle', 'id': id});

  Future<void> disablePageSubtitles() =>
      sendCommand(const {'action': 'disableSubtitles'}, broadcast: true);

  Future<void> setFit(BoxFit fit) => sendCommand(
        {'action': 'setFit', 'fit': fit == BoxFit.cover ? 'cover' : 'contain'},
        broadcast: true,
      );

  Future<void> useSitePlayer() =>
      sendCommand(const {'action': 'useSitePlayer'}, broadcast: true);

  Future<void> useAppPlayer() =>
      sendCommand(const {'action': 'useAppPlayer'}, broadcast: true);

  Future<void> refreshTracks() =>
      sendCommand(const {'action': 'refreshTracks'});

  @override
  void dispose() {
    _disposed = true;
    _clock.stop();
    cancelPending();
    hasVideo.dispose();
    _tracksVersion.dispose();
    super.dispose();
  }
}
