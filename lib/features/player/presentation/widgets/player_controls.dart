import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/player/player_device.dart';
import '../subtitles/subtitle_panel.dart';
import 'playback_bridge.dart';
import 'player_panel.dart';

String formatPlaybackTime(Duration d) {
  final neg = d.isNegative;
  d = d.abs();
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  final body = h > 0 ? '$h:$m:$s' : '$m:$s';
  return neg ? '-$body' : body;
}

const playbackSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

enum _Panel { more, speed, quality, subtitles }

enum _Drag { undecided, seek, volume, brightness, pinch, ignored }

/// The player's own controls, the same feel as Ferrow's: a tap shows them,
/// double tap on a side skips 10 s, sideways drag seeks, up and down sets
/// volume (right) and brightness (left), pinch fills the screen, a long
/// press plays at double speed. They listen to [bridge] themselves, so
/// position ticks never rebuild the video surface.
class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.bridge,
    required this.text,
    required this.title,
    required this.visible,
    required this.onShow,
    required this.onHide,
    required this.onInteraction,
    required this.onBack,
    required this.fit,
    required this.onFitChanged,
    required this.subtitles,
    this.subtitle,
    this.sourceLabel,
    this.onSources,
    this.onExternal,
    this.onUseSitePlayer,
    this.onRotate,
    this.onPip,
    this.onNext,
    this.onPanelChanged,
  });

  final PlaybackBridge bridge;
  final AppText text;
  final String title;
  final String? subtitle;
  final String? sourceLabel;
  final bool visible;
  final VoidCallback onShow;
  final VoidCallback onHide;

  /// Called on any control use so the screen can re-arm its auto-hide.
  final VoidCallback onInteraction;
  final VoidCallback onBack;
  final BoxFit fit;
  final ValueChanged<BoxFit> onFitChanged;
  final SubtitleControls subtitles;
  final VoidCallback? onSources;
  final VoidCallback? onExternal;
  final VoidCallback? onUseSitePlayer;
  final VoidCallback? onRotate;
  final VoidCallback? onPip;
  final VoidCallback? onNext;

  /// True while a panel is open: the controls must not hide then.
  final ValueChanged<bool>? onPanelChanged;

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  final FocusNode _focus = FocusNode();

  bool _locked = false;
  bool _lockHint = false;
  Timer? _lockHintTimer;

  _Panel? _panel;
  List<QualityOption> _qualities = const [];
  List<AudioOption> _audio = const [];

  // Taps.
  DateTime _lastTap = DateTime(0);
  double _lastTapX = 0;
  Timer? _hideTimer;
  int _skipSide = 0;
  int _skipCount = 0;
  Timer? _skipTimer;

  // Drags.
  _Drag _drag = _Drag.undecided;
  Offset _from = Offset.zero;
  double _level = 0;
  Duration _seekFrom = Duration.zero;
  final ValueNotifier<Duration?> _seekTo = ValueNotifier(null);
  final ValueNotifier<({bool volume, double level})?> _levelShown = ValueNotifier(null);
  Timer? _levelTimer;

  double? _rateBeforeBoost;

  AppText get t => widget.text;
  PlaybackSnapshot get _now => widget.bridge.state.value;

  @override
  void initState() {
    super.initState();
    widget.bridge.tracksChanged?.addListener(_onTracksChanged);
    _loadTracks();
  }

  @override
  void didUpdateWidget(PlayerControls old) {
    super.didUpdateWidget(old);
    if (!identical(old.bridge, widget.bridge)) {
      old.bridge.tracksChanged?.removeListener(_onTracksChanged);
      widget.bridge.tracksChanged?.addListener(_onTracksChanged);
      _loadTracks();
    }
  }

  void _onTracksChanged() {
    unawaited(_loadTracks());
  }

  @override
  void dispose() {
    widget.bridge.tracksChanged?.removeListener(_onTracksChanged);
    _lockHintTimer?.cancel();
    _hideTimer?.cancel();
    _skipTimer?.cancel();
    _levelTimer?.cancel();
    _seekTo.dispose();
    _levelShown.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadTracks() async {
    final bridge = widget.bridge;
    final q = await bridge.qualities();
    final a = await bridge.audioTracks();
    if (!mounted || !identical(bridge, widget.bridge)) return;
    setState(() {
      _qualities = q;
      _audio = a;
    });
  }

  void _open(_Panel? panel) {
    if (panel == _Panel.more || panel == _Panel.quality) unawaited(_loadTracks());
    setState(() => _panel = panel);
    widget.onPanelChanged?.call(panel != null);
    widget.onInteraction();
  }

  // ------------------------------------------------------------------ taps

  void _tap(double x, double width) {
    _focus.requestFocus();
    if (_panel != null) {
      _open(null);
      return;
    }
    if (_locked) {
      _showLockHint();
      return;
    }
    final side = x < width * 0.38 ? -1 : (x > width * 0.62 ? 1 : 0);
    if (side != 0 && side == _skipSide) {
      _skip(side);
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastTap).inMilliseconds < 280 && (x - _lastTapX).abs() < 90) {
      _hideTimer?.cancel();
      _lastTap = DateTime(0);
      if (side == 0) {
        widget.bridge.togglePlay();
        widget.onShow();
      } else {
        _skip(side);
      }
      return;
    }
    _lastTap = now;
    _lastTapX = x;
    // Shown at once; only hiding waits for a possible second tap.
    if (!widget.visible) {
      widget.onShow();
      return;
    }
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) widget.onHide();
    });
  }

  void _skip(int side) {
    HapticFeedback.selectionClick();
    setState(() {
      _skipCount = side == _skipSide ? _skipCount + 1 : 1;
      _skipSide = side;
    });
    widget.bridge.seekBy(Duration(seconds: 10 * side));
    _skipTimer?.cancel();
    _skipTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _skipSide = 0);
    });
  }

  // ------------------------------------------------------------ long press

  void _boostOn() {
    if (_locked || _panel != null || !_now.playing) return;
    HapticFeedback.mediumImpact();
    _rateBeforeBoost = _now.rate;
    widget.bridge.setRate(2);
    setState(() {});
  }

  void _boostOff() {
    final r = _rateBeforeBoost;
    if (r == null) return;
    _rateBeforeBoost = null;
    widget.bridge.setRate(r);
    if (mounted) setState(() {});
  }

  // ----------------------------------------------------------------- drags

  void _dragStart(ScaleStartDetails d, Size size) {
    _from = d.localFocalPoint;
    const edge = 28.0;
    final atEdge = _from.dx < edge ||
        _from.dx > size.width - edge ||
        _from.dy < edge ||
        _from.dy > size.height - edge;
    _drag = _locked || _panel != null || atEdge ? _Drag.ignored : _Drag.undecided;
  }

  Future<void> _dragUpdate(ScaleUpdateDetails d, Size size) async {
    if (_drag == _Drag.ignored) return;
    if (d.pointerCount > 1) {
      if (_drag == _Drag.undecided) _drag = _Drag.pinch;
      if (_drag != _Drag.pinch) return;
      if (d.scale > 1.15 && widget.fit != BoxFit.cover) widget.onFitChanged(BoxFit.cover);
      if (d.scale < 0.87 && widget.fit != BoxFit.contain) widget.onFitChanged(BoxFit.contain);
      return;
    }
    final move = d.localFocalPoint - _from;
    if (_drag == _Drag.undecided) {
      if (move.distance < 16) return;
      if (move.dx.abs() > move.dy.abs()) {
        if (_now.duration <= Duration.zero) {
          _drag = _Drag.ignored;
          return;
        }
        _drag = _Drag.seek;
        _seekFrom = _now.position;
        _from = d.localFocalPoint;
      } else {
        if (!PlayerDevice.supported) {
          _drag = _Drag.ignored;
          return;
        }
        final right = _from.dx > size.width / 2;
        _drag = _Drag.ignored; // until the level is known
        final level = right ? await PlayerDevice.volume() : await PlayerDevice.brightness();
        if (level == null || !mounted) return;
        _level = level;
        _from = d.localFocalPoint;
        _drag = right ? _Drag.volume : _Drag.brightness;
      }
      return;
    }
    switch (_drag) {
      case _Drag.seek:
        final span = math.min(_now.duration.inMilliseconds, 180000);
        final ms = _seekFrom.inMilliseconds + move.dx / size.width * span;
        _seekTo.value = Duration(
          milliseconds: ms.round().clamp(0, _now.duration.inMilliseconds),
        );
      case _Drag.volume || _Drag.brightness:
        final volume = _drag == _Drag.volume;
        final level = (_level - move.dy / (size.height * 0.6)).clamp(0.0, 1.0);
        _levelTimer?.cancel();
        _levelShown.value = (volume: volume, level: level);
        if (volume) {
          unawaited(PlayerDevice.setVolume(level));
        } else {
          unawaited(PlayerDevice.setBrightness(level));
        }
      default:
        break;
    }
  }

  void _dragEnd() {
    final to = _seekTo.value;
    if (_drag == _Drag.seek && to != null) {
      widget.bridge.seek(to);
      widget.onInteraction();
    }
    _seekTo.value = null;
    _levelTimer?.cancel();
    _levelTimer = Timer(const Duration(milliseconds: 500), () => _levelShown.value = null);
    _drag = _Drag.undecided;
  }

  // ------------------------------------------------------------------ lock

  void _setLock(bool on) {
    HapticFeedback.selectionClick();
    setState(() => _locked = on);
    if (on) {
      _showLockHint();
    } else {
      _lockHintTimer?.cancel();
      setState(() => _lockHint = false);
      widget.onShow();
    }
  }

  void _showLockHint() {
    setState(() => _lockHint = true);
    _lockHintTimer?.cancel();
    _lockHintTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _lockHint = false);
    });
  }

  // -------------------------------------------------------------- keyboard

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent || _locked) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.keyK ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      widget.bridge.togglePlay();
      widget.onShow();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _skip(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _skip(1);
    } else if (key == LogicalKeyboardKey.keyC) {
      widget.onShow();
      _open(_panel == _Panel.subtitles ? null : _Panel.subtitles);
    } else if (key == LogicalKeyboardKey.escape && _panel != null) {
      _open(null);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: PlayerDevice.inPip,
      builder: (context, pip, child) => pip ? const SizedBox.shrink() : child!,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = box.biggest;
            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _tap(d.localPosition.dx, size.width),
                  onLongPressStart: (_) => _boostOn(),
                  onLongPressEnd: (_) => _boostOff(),
                  onLongPressCancel: _boostOff,
                  onScaleStart: (d) => _dragStart(d, size),
                  onScaleUpdate: (d) => _dragUpdate(d, size),
                  onScaleEnd: (_) => _dragEnd(),
                  supportedDevices: const {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.stylus,
                  },
                ),
                if (_skipSide != 0) _SkipWave(side: _skipSide, label: t.t('seconds_short').replaceAll('{param}', '${_skipCount * 10}')),
                IgnorePointer(
                  ignoring: !widget.visible || _locked,
                  child: AnimatedOpacity(
                    opacity: widget.visible && !_locked ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: _controls(size),
                  ),
                ),
                _Spinner(bridge: widget.bridge),
                if (_rateBeforeBoost != null)
                  const _Bubble(child: Text('2×')),
                ValueListenableBuilder<Duration?>(
                  valueListenable: _seekTo,
                  builder: (context, to, _) {
                    if (to == null) return const SizedBox.shrink();
                    final diff = to - _seekFrom;
                    return _Bubble(
                      detail: '${diff.isNegative ? '−' : '+'}${formatPlaybackTime(diff.abs())}',
                      child: Text('${formatPlaybackTime(to)} / ${formatPlaybackTime(_now.duration)}'),
                    );
                  },
                ),
                ValueListenableBuilder(
                  valueListenable: _levelShown,
                  builder: (context, l, _) => l == null
                      ? const SizedBox.shrink()
                      : _LevelBar(volume: l.volume, level: l.level),
                ),
                if (_locked && _lockHint) _unlock(),
                if (_panel != null && !_locked) _panelView(_panel!),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _unlock() => SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: FilledButton.icon(
              onPressed: () => _setLock(false),
              icon: const Icon(Icons.lock_rounded, size: 20),
              label: Text(t.t('tap_to_unlock')),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xD9141416),
                foregroundColor: Colors.white,
              ),
            ),
          ),
        ),
      );

  Widget _controls(Size size) {
    final compact = size.width < 560;
    void use(VoidCallback f) {
      widget.onInteraction();
      f();
    }

    final height = _qualities.where((q) => q.selected).firstOrNull?.height;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.3, 0.6, 1],
                colors: [Color(0x99000000), Color(0x26000000), Color(0x26000000), Color(0xB3000000)],
              ),
            ),
          ),
        ),
        SafeArea(
          minimum: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(
            children: [
              Row(
                children: [
                  _Icon(Icons.close_rounded, t.t('close'), widget.onBack),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                          ),
                        ),
                        if (widget.subtitle != null)
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                  ListenableBuilder(
                    listenable: widget.subtitles.session,
                    builder: (context, _) => _Icon(
                      widget.subtitles.isOn
                          ? Icons.closed_caption_rounded
                          : Icons.closed_caption_off_rounded,
                      t.t('subtitles'),
                      () => _open(_panel == _Panel.subtitles ? null : _Panel.subtitles),
                    ),
                  ),
                  if (_qualities.isNotEmpty || widget.onSources != null)
                    Tooltip(
                      message: t.t('quality'),
                      child: TextButton(
                        onPressed: () => _open(_panel == _Panel.quality ? null : _Panel.quality),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: height == null
                            ? Icon(Icons.hd_rounded, size: 25, semanticLabel: t.t('quality'))
                            : Text('${height}p', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  if (widget.onPip != null && !compact)
                    _Icon(Icons.picture_in_picture_alt_rounded, t.t('small_window'), widget.onPip!),
                  _Icon(Icons.more_vert_rounded, t.t('more'),
                      () => _open(_panel == _Panel.more ? null : _Panel.more)),
                ],
              ),
              const Spacer(),
              ValueListenableBuilder<PlaybackSnapshot>(
                valueListenable: widget.bridge.state,
                builder: (context, s, _) => Row(
                  children: [
                    const SizedBox(width: 8),
                    Text.rich(
                      TextSpan(
                        text: formatPlaybackTime(s.position),
                        children: [
                          TextSpan(
                            text: ' / ${s.duration > Duration.zero ? formatPlaybackTime(s.duration) : '--:--'}',
                            style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    if (widget.onNext != null)
                      compact
                          ? _Icon(Icons.skip_next_rounded, t.t('next_episode'), () => use(widget.onNext!))
                          : TextButton.icon(
                              onPressed: () => use(widget.onNext!),
                              icon: const Icon(Icons.skip_next_rounded),
                              label: Text(t.t('next_episode')),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 48),
                              ),
                            ),
                    _Icon(Icons.lock_outline_rounded, t.t('lock_controls'), () => _setLock(true)),
                    _Icon(
                      widget.fit == BoxFit.cover ? Icons.fit_screen_rounded : Icons.zoom_out_map_rounded,
                      t.t(widget.fit == BoxFit.cover ? 'fit_contain' : 'fit_cover'),
                      () => use(() => widget.onFitChanged(
                          widget.fit == BoxFit.cover ? BoxFit.contain : BoxFit.cover)),
                    ),
                    if (widget.onRotate != null)
                      _Icon(Icons.screen_rotation_rounded, t.t('rotate'), () => use(widget.onRotate!)),
                  ],
                ),
              ),
              _SeekBar(bridge: widget.bridge, onInteraction: widget.onInteraction),
            ],
          ),
        ),
        Center(
          child: ValueListenableBuilder<PlaybackSnapshot>(
            valueListenable: widget.bridge.state,
            builder: (context, s, _) => s.buffering && s.playing
                ? const SizedBox.shrink()
                : Semantics(
                    button: true,
                    label: t.t(s.playing ? 'pause' : 'play'),
                    child: InkResponse(
                      radius: 46,
                      onTap: () => use(widget.bridge.togglePlay),
                      child: SizedBox(
                        width: 84,
                        height: 84,
                        child: Icon(
                          s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 68,
                          color: Colors.white,
                          shadows: const [Shadow(blurRadius: 10, color: Colors.black54)],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- panels

  Widget _panelView(_Panel panel) => switch (panel) {
        _Panel.subtitles => SubtitlePanel(controls: widget.subtitles, text: t),
        _Panel.speed => PlayerPanel(
            title: t.t('playback_speed'),
            onBack: () => _open(_Panel.more),
            children: [
              for (final s in playbackSpeeds)
                PanelRow(
                  label: s == 1 ? t.t('normal') : '$s×',
                  selected: (_now.rate - s).abs() < 0.01,
                  onTap: () {
                    widget.bridge.setRate(s);
                    _open(null);
                  },
                ),
            ],
          ),
        _Panel.quality => _qualityPanel(),
        _Panel.more => _morePanel(),
      };

  Widget _qualityPanel() {
    final locked = _qualities.any((o) => o.selected);
    return PlayerPanel(
      title: t.t('quality'),
      children: [
        if (_qualities.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Text(t.t('quality_single'), style: const TextStyle(color: Colors.white70, height: 1.4)),
          )
        else ...[
          PanelRow(
            label: t.t('quality_auto'),
            detail: t.t('quality_auto_desc'),
            selected: !locked,
            onTap: () => _pickQuality(null),
          ),
          for (final o in _qualities)
            PanelRow(label: o.label, selected: o.selected, onTap: () => _pickQuality(o)),
        ],
        if (widget.onSources != null) ...[
          const Divider(color: Colors.white12, height: 14),
          PanelRow(
            icon: Icons.dns_rounded,
            label: t.t('quality_other_sources'),
            detail: widget.sourceLabel,
            onTap: () {
              _open(null);
              widget.onSources!();
            },
          ),
        ],
      ],
    );
  }

  Future<void> _pickQuality(QualityOption? o) async {
    _open(null);
    await widget.bridge.selectQuality(o);
    await _loadTracks();
  }

  Widget _morePanel() {
    void then(VoidCallback f) {
      _open(null);
      f();
    }

    return PlayerPanel(
      title: t.t('more'),
      children: [
        PanelRow(
          icon: Icons.speed_rounded,
          label: t.t('playback_speed'),
          value: _now.rate == 1 ? t.t('normal') : '${_now.rate}×',
          onTap: () => _open(_Panel.speed),
        ),
        if (widget.onPip != null)
          PanelRow(
            icon: Icons.picture_in_picture_alt_rounded,
            label: t.t('small_window'),
            onTap: () => then(widget.onPip!),
          ),
        if (widget.onSources != null)
          PanelRow(
            icon: Icons.dns_rounded,
            label: t.t('source'),
            value: widget.sourceLabel,
            onTap: () => then(widget.onSources!),
          ),
        if (widget.onExternal != null)
          PanelRow(
            icon: Icons.open_in_new_rounded,
            label: t.t('open_in_external_player'),
            onTap: () => then(widget.onExternal!),
          ),
        if (widget.onUseSitePlayer != null)
          PanelRow(
            icon: Icons.web_asset_rounded,
            label: t.t('use_site_player'),
            onTap: () => then(widget.onUseSitePlayer!),
          ),
        if (_audio.length > 1) ...[
          PanelHeading(t.t('audio')),
          for (final a in _audio)
            PanelRow(
              label: a.label,
              selected: a.selected,
              onTap: () async {
                _open(null);
                await widget.bridge.selectAudio(a);
                await _loadTracks();
              },
            ),
        ],
      ],
    );
  }
}

/// Thin rail with the buffered part. Dragging only moves the knob and shows
/// the time; the seek happens once, on release.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.bridge, required this.onInteraction});

  final PlaybackBridge bridge;
  final VoidCallback onInteraction;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _at;
  Timer? _release;

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  void _move(double x, double width) {
    widget.onInteraction();
    setState(() => _at = (x / width).clamp(0.0, 1.0));
  }

  void _drop() {
    final at = _at;
    if (at == null) return;
    widget.onInteraction();
    widget.bridge.seek(widget.bridge.state.value.duration * at);
    // Hold the knob until the engine reports the new position.
    _release?.cancel();
    _release = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _at = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ValueListenableBuilder<PlaybackSnapshot>(
      valueListenable: widget.bridge.state,
      builder: (context, s, _) {
        final total = s.duration.inMilliseconds;
        double part(Duration d) => total <= 0 ? 0 : (d.inMilliseconds / total).clamp(0.0, 1.0);
        final at = _at ?? part(s.position);
        return Semantics(
          slider: true,
          value: formatPlaybackTime(s.position),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: total <= 0 ? null : (d) => _move(d.localPosition.dx, box.maxWidth),
                onTapUp: (_) => _drop(),
                onHorizontalDragStart: total <= 0 ? null : (d) => _move(d.localPosition.dx, box.maxWidth),
                onHorizontalDragUpdate: total <= 0 ? null : (d) => _move(d.localPosition.dx, box.maxWidth),
                onHorizontalDragEnd: (_) => _drop(),
                child: SizedBox(
                  height: 34,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      CustomPaint(
                        size: Size(box.maxWidth, 34),
                        painter: _RailPainter(
                          played: at,
                          buffered: part(s.buffered),
                          accent: accent,
                          dragging: _at != null,
                        ),
                      ),
                      if (_at != null)
                        Positioned(
                          bottom: 30,
                          left: (at * box.maxWidth - 40).clamp(0.0, math.max(0.0, box.maxWidth - 80)),
                          width: 80,
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xD9141416),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                child: Text(
                                  formatPlaybackTime(s.duration * at),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.played,
    required this.buffered,
    required this.accent,
    required this.dragging,
  });

  final double played;
  final double buffered;
  final Color accent;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final h = dragging ? 6.0 : 4.0;
    final y = size.height / 2;
    void bar(double to, Color color) {
      if (to <= 0) return;
      canvas.drawRRect(
        RRect.fromLTRBR(0, y - h / 2, size.width * to, y + h / 2, Radius.circular(h / 2)),
        Paint()..color = color,
      );
    }

    bar(1, const Color(0x47FFFFFF));
    bar(buffered, const Color(0x66FFFFFF));
    bar(played, accent);
    canvas.drawCircle(Offset(size.width * played, y), dragging ? 9 : 7, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.played != played ||
      old.buffered != buffered ||
      old.accent != accent ||
      old.dragging != dragging;
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.bridge});
  final PlaybackBridge bridge;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ValueListenableBuilder<PlaybackSnapshot>(
          valueListenable: bridge.state,
          builder: (context, s, _) => s.buffering && s.playing
              ? const Center(
                  child: SizedBox(
                    width: 50,
                    height: 50,
                    child: CircularProgressIndicator(strokeWidth: 3.4, color: Colors.white),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      );
}

class _SkipWave extends StatelessWidget {
  const _SkipWave({required this.side, required this.label});
  final int side;
  final String label;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Align(
          alignment: side < 0 ? Alignment.centerLeft : Alignment.centerRight,
          child: FractionallySizedBox(
            widthFactor: 0.36,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: side < 0
                    ? const BorderRadius.horizontal(right: Radius.elliptical(160, 400))
                    : const BorderRadius.horizontal(left: Radius.elliptical(160, 400)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    side < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
                    color: Colors.white,
                    size: 32,
                  ),
                  const SizedBox(height: 4),
                  Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.child, this.detail});
  final Widget child;
  final String? detail;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Align(
          alignment: const Alignment(0, -0.55),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xC7141416),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DefaultTextStyle.merge(
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    child: child,
                  ),
                  if (detail != null)
                    Text(detail!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _LevelBar extends StatelessWidget {
  const _LevelBar({required this.volume, required this.level});
  final bool volume;
  final double level;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: SafeArea(
          minimum: const EdgeInsets.symmetric(horizontal: 28),
          child: Align(
            alignment: volume ? Alignment.centerRight : Alignment.centerLeft,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xC7141416),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      volume
                          ? (level == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded)
                          : Icons.light_mode_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 110,
                      width: 6,
                      child: RotatedBox(
                        quarterTurns: 3,
                        child: LinearProgressIndicator(
                          value: level,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(3),
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${(level * 100).round()}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _Icon extends StatelessWidget {
  const _Icon(this.icon, this.tooltip, this.onTap);
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(
          icon,
          color: Colors.white,
          size: 25,
          shadows: const [Shadow(blurRadius: 5, color: Colors.black45)],
        ),
      );
}
