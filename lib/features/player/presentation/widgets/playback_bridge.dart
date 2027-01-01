import 'dart:async';

import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:media_kit/media_kit.dart';
import 'package:video_player/video_player.dart' as vp;

/// What the controls need to draw: one snapshot, whatever the engine.
@immutable
class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
    this.playing = false,
    this.buffering = false,
    this.rate = 1.0,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final bool playing;
  final bool buffering;
  final double rate;

  @override
  bool operator ==(Object other) =>
      other is PlaybackSnapshot &&
      other.position == position &&
      other.duration == duration &&
      other.buffered == buffered &&
      other.playing == playing &&
      other.buffering == buffering &&
      other.rate == rate;

  @override
  int get hashCode =>
      Object.hash(position, duration, buffered, playing, buffering, rate);
}

/// One selectable video variant (an HLS rendition or a stream track).
@immutable
class QualityOption {
  const QualityOption({
    required this.id,
    this.height,
    this.bitrate,
    this.selected = false,
    this.raw,
  });

  final String id;
  final int? height;
  final int? bitrate;
  final bool selected;

  /// The engine's own track object.
  final Object? raw;

  String get label {
    if (height != null && height! > 0) {
      final h = height!;
      final name = h >= 2160 ? '4K' : '${h}p';
      if (bitrate != null && bitrate! > 0) {
        return '$name · ${(bitrate! / 1e6).toStringAsFixed(1)} Mbps';
      }
      return name;
    }
    if (bitrate != null && bitrate! > 0) {
      return '${(bitrate! / 1e6).toStringAsFixed(1)} Mbps';
    }
    return id;
  }
}

/// One selectable sound track.
@immutable
class AudioOption {
  const AudioOption({
    required this.id,
    required this.label,
    this.selected = false,
    this.raw,
  });

  final String id;
  final String label;
  final bool selected;
  final Object? raw;
}

/// One interface over media_kit, video_player (ExoPlayer) and VLC so the
/// seek bar and buttons exist once. Position updates are coalesced to about
/// four per second and published through a [ValueListenable]; only widgets
/// that listen rebuild, never the whole player screen.
abstract class PlaybackBridge {
  PlaybackBridge();

  factory PlaybackBridge.mediaKit(Player player) = _MediaKitBridge;
  factory PlaybackBridge.native(vp.VideoPlayerController c) = _NativeBridge;
  factory PlaybackBridge.vlc(VlcPlayerController c) = _VlcBridge;

  final ValueNotifier<PlaybackSnapshot> state =
      ValueNotifier(const PlaybackSnapshot());

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);

  /// Video variants the engine can switch between, best first. Empty when
  /// the stream has one rendition or the engine cannot switch.
  Future<List<QualityOption>> qualities() async => const [];

  /// Locks playback to [option]; null returns to automatic selection.
  Future<void> selectQuality(QualityOption? option) async {}

  /// Picks the best variant not above [height] once the variants are known.
  Future<void> preferHeight(int height) async {
    final options = await qualities();
    if (options.isEmpty || options.any((o) => o.selected)) return;
    final pick = options.where((o) => (o.height ?? 0) > 0 && o.height! <= height + 40);
    await selectQuality(pick.isEmpty ? options.last : pick.first);
  }

  /// Sound tracks (languages); empty or one when there is no choice.
  Future<List<AudioOption>> audioTracks() async => const [];
  Future<void> selectAudio(AudioOption option) async {}

  /// Shape of the picture, for the small window.
  Size? get videoSize => null;

  /// Whether the engine can switch variants at all.
  bool get supportsQuality => false;

  /// Optional listenable that notifies when [qualities] or [audioTracks] change.
  ValueListenable<int>? get tracksChanged => null;

  Future<void> togglePlay() =>
      state.value.playing ? pause() : play();

  Future<void> seekBy(Duration delta) {
    final s = state.value;
    var target = s.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (s.duration > Duration.zero && target > s.duration) target = s.duration;
    return seek(target);
  }

  @mustCallSuper
  void dispose() => state.dispose();

  // Coalesces bursts of engine events into one publish per frame budget.
  Timer? _pending;
  PlaybackSnapshot? _next;

  @protected
  void publish(PlaybackSnapshot next, {bool immediate = false}) {
    _next = next;
    if (immediate) {
      _pending?.cancel();
      _pending = null;
      _flush();
      return;
    }
    _pending ??= Timer(const Duration(milliseconds: 250), _flush);
  }

  void _flush() {
    _pending = null;
    final n = _next;
    if (n != null && n != state.value) state.value = n;
  }

  @protected
  void cancelPending() {
    _pending?.cancel();
    _pending = null;
  }
}

class _MediaKitBridge extends PlaybackBridge {
  _MediaKitBridge(this.player) {
    _read(immediate: true);
    _subs = [
      player.stream.position.listen((_) => _read()),
      player.stream.duration.listen((_) => _read(immediate: true)),
      player.stream.buffer.listen((_) => _read()),
      player.stream.playing.listen((_) => _read(immediate: true)),
      player.stream.buffering.listen((_) => _read(immediate: true)),
      player.stream.rate.listen((_) => _read(immediate: true)),
    ];
  }

  final Player player;
  late final List<StreamSubscription> _subs;

  void _read({bool immediate = false}) {
    final s = player.state;
    publish(
      PlaybackSnapshot(
        position: s.position,
        duration: s.duration,
        buffered: s.buffer,
        playing: s.playing,
        buffering: s.buffering,
        rate: s.rate,
      ),
      immediate: immediate,
    );
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> setRate(double rate) => player.setRate(rate);

  @override
  bool get supportsQuality => true;

  @override
  Future<List<QualityOption>> qualities() async {
    final current = player.state.track.video.id;
    final tracks = player.state.tracks.video
        .where((t) => t.id != 'auto' && t.id != 'no' && t.image != true && t.albumart != true)
        .toList();
    if (tracks.length < 2) return const [];
    final out = [
      for (final t in tracks)
        QualityOption(
          id: t.id,
          height: t.h,
          bitrate: t.bitrate,
          selected: current == t.id,
          raw: t,
        ),
    ];
    out.sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
    return out;
  }

  @override
  Future<void> selectQuality(QualityOption? option) {
    final raw = option?.raw;
    return player.setVideoTrack(raw is VideoTrack ? raw : VideoTrack.auto());
  }

  @override
  Future<List<AudioOption>> audioTracks() async {
    final current = player.state.track.audio.id;
    final tracks = player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    return [
      for (var i = 0; i < tracks.length; i++)
        AudioOption(
          id: tracks[i].id,
          label: _trackName(tracks[i].title, tracks[i].language, i),
          selected: current == tracks[i].id || (current == 'auto' && i == 0),
          raw: tracks[i],
        ),
    ];
  }

  @override
  Future<void> selectAudio(AudioOption option) async {
    final raw = option.raw;
    if (raw is AudioTrack) await player.setAudioTrack(raw);
  }

  @override
  Size? get videoSize {
    final w = player.state.width, h = player.state.height;
    return w == null || h == null ? null : Size(w.toDouble(), h.toDouble());
  }

  @override
  void dispose() {
    cancelPending();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}

class _NativeBridge extends PlaybackBridge {
  _NativeBridge(this.controller) {
    controller.addListener(_onChange);
    _onChange();
  }

  final vp.VideoPlayerController controller;
  String? _lockedId;
  bool _lastPlaying = false;
  bool _lastBuffering = false;

  void _onChange() {
    final v = controller.value;
    final buffered = v.buffered.isEmpty ? Duration.zero : v.buffered.last.end;
    final changedState =
        v.isPlaying != _lastPlaying || v.isBuffering != _lastBuffering;
    _lastPlaying = v.isPlaying;
    _lastBuffering = v.isBuffering;
    publish(
      PlaybackSnapshot(
        position: v.position,
        duration: v.duration,
        buffered: buffered,
        playing: v.isPlaying,
        buffering: v.isBuffering,
        rate: v.playbackSpeed,
      ),
      immediate: changedState,
    );
  }

  @override
  Future<void> play() => controller.play();
  @override
  Future<void> pause() => controller.pause();
  @override
  Future<void> seek(Duration position) => controller.seekTo(position);
  @override
  Future<void> setRate(double rate) => controller.setPlaybackSpeed(rate);

  @override
  bool get supportsQuality => controller.isVideoTrackSupportAvailable();

  @override
  Future<List<QualityOption>> qualities() async {
    if (!supportsQuality) return const [];
    final tracks = await controller.getVideoTracks();
    if (tracks.length < 2) return const [];
    // In adaptive mode ExoPlayer marks every variant as selected, so the
    // pick the user made is tracked here instead.
    final out = [
      for (final t in tracks)
        QualityOption(
          id: t.id,
          height: t.height,
          bitrate: t.bitrate,
          selected: t.id == _lockedId,
          raw: t,
        ),
    ];
    out.sort((a, b) {
      final c = (b.height ?? 0).compareTo(a.height ?? 0);
      return c != 0 ? c : (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
    });
    return out;
  }

  @override
  Future<void> selectQuality(QualityOption? option) {
    final raw = option?.raw;
    _lockedId = raw is vp.VideoTrack ? option!.id : null;
    return controller.selectVideoTrack(raw is vp.VideoTrack ? raw : null);
  }

  @override
  Future<List<AudioOption>> audioTracks() async {
    if (!controller.isAudioTrackSupportAvailable()) return const [];
    final tracks = await controller.getAudioTracks();
    return [
      for (var i = 0; i < tracks.length; i++)
        AudioOption(
          id: tracks[i].id,
          label: _trackName(tracks[i].label, tracks[i].language, i),
          selected: tracks[i].isSelected,
        ),
    ];
  }

  @override
  Future<void> selectAudio(AudioOption option) =>
      controller.selectAudioTrack(option.id);

  @override
  Size? get videoSize =>
      controller.value.size.isEmpty ? null : controller.value.size;

  @override
  void dispose() {
    cancelPending();
    controller.removeListener(_onChange);
    super.dispose();
  }
}

class _VlcBridge extends PlaybackBridge {
  _VlcBridge(this.controller) {
    controller.addListener(_onChange);
    _onChange();
  }

  final VlcPlayerController controller;
  bool _lastPlaying = false;
  bool _lastBuffering = false;

  void _onChange() {
    final v = controller.value;
    final changedState =
        v.isPlaying != _lastPlaying || v.isBuffering != _lastBuffering;
    _lastPlaying = v.isPlaying;
    _lastBuffering = v.isBuffering;
    publish(
      PlaybackSnapshot(
        position: v.position,
        duration: v.duration,
        playing: v.isPlaying,
        buffering: v.isBuffering,
        rate: v.playbackSpeed,
      ),
      immediate: changedState,
    );
  }

  @override
  Future<void> play() => controller.play();
  @override
  Future<void> pause() => controller.pause();
  @override
  Future<void> seek(Duration position) => controller.seekTo(position);
  @override
  Future<void> setRate(double rate) => controller.setPlaybackSpeed(rate);

  @override
  void dispose() {
    cancelPending();
    controller.removeListener(_onChange);
    super.dispose();
  }
}

String _trackName(String? title, String? language, int index) {
  final parts = [title, language]
      .whereType<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && e != 'und')
      .toSet();
  return parts.isEmpty ? '${index + 1}' : parts.join(' · ');
}
