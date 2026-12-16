import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/i18n/app_text.dart';
import 'playback_bridge.dart';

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

/// Video fit modes cycled by the aspect button.
const videoFits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];

/// Overlay for direct (non-embed) playback: gestures, top bar, center
/// buttons, seek bar and bottom actions. It listens to [bridge] itself, so
/// position ticks rebuild only the seek bar, never the video surface.
class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.bridge,
    required this.text,
    required this.title,
    required this.visible,
    required this.onToggleVisible,
    required this.onInteraction,
    required this.onBack,
    required this.fit,
    required this.onFitChanged,
    this.subtitle,
    this.sourceLabel,
    this.onSources,
    this.onSubtitles,
    this.onExternal,
    this.onRotate,
    this.onNext,
  });

  final PlaybackBridge bridge;
  final AppText text;
  final String title;
  final String? subtitle;
  final String? sourceLabel;
  final bool visible;
  final VoidCallback onToggleVisible;

  /// Called on any control use so the screen can re-arm its auto-hide.
  final VoidCallback onInteraction;
  final VoidCallback onBack;
  final BoxFit fit;
  final ValueChanged<BoxFit> onFitChanged;
  final VoidCallback? onSources;
  final VoidCallback? onSubtitles;
  final VoidCallback? onExternal;
  final VoidCallback? onRotate;
  final VoidCallback? onNext;

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  bool _locked = false;
  bool _showLockHint = false;
  Timer? _lockHintTimer;

  // Double-tap seek feedback: side (-1 left, 1 right) and accumulated secs.
  int _seekSide = 0;
  int _seekAccum = 0;
  Timer? _seekFeedbackTimer;

  // Long-press 2x boost.
  double? _rateBeforeBoost;

  @override
  void dispose() {
    _lockHintTimer?.cancel();
    _seekFeedbackTimer?.cancel();
    super.dispose();
  }

  AppText get t => widget.text;

  void _onTap() {
    if (_locked) {
      setState(() => _showLockHint = !_showLockHint);
      _lockHintTimer?.cancel();
      if (_showLockHint) {
        _lockHintTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _showLockHint = false);
        });
      }
      return;
    }
    widget.onToggleVisible();
  }

  void _onDoubleTapDown(TapDownDetails d, double width) {
    if (_locked) return;
    final side = d.localPosition.dx < width / 2 ? -1 : 1;
    if (d.localPosition.dx > width * 0.38 && d.localPosition.dx < width * 0.62) {
      // Middle third: play / pause.
      widget.bridge.togglePlay();
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _seekAccum = side == _seekSide ? _seekAccum + 10 : 10;
      _seekSide = side;
    });
    widget.bridge.seekBy(Duration(seconds: 10 * side));
    _seekFeedbackTimer?.cancel();
    _seekFeedbackTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekSide = 0);
    });
  }

  void _onLongPressStart() {
    if (_locked) return;
    final s = widget.bridge.state.value;
    if (!s.playing) return;
    HapticFeedback.mediumImpact();
    _rateBeforeBoost = s.rate;
    widget.bridge.setRate(2.0);
    setState(() {});
  }

  void _onLongPressEnd() {
    final r = _rateBeforeBoost;
    if (r == null) return;
    _rateBeforeBoost = null;
    widget.bridge.setRate(r);
    setState(() {});
  }

  void _toggleLock() {
    HapticFeedback.selectionClick();
    setState(() {
      _locked = !_locked;
      _showLockHint = _locked;
    });
    _lockHintTimer?.cancel();
    if (_locked) {
      _lockHintTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _showLockHint = false);
      });
    }
    widget.onInteraction();
  }

  Future<void> _showSpeedSheet() async {
    widget.onInteraction();
    final current = widget.bridge.state.value.rate;
    final picked = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: const Color(0xFF16161B),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SheetTitle(t.t('playback_speed')),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in playbackSpeeds)
                    ChoiceChip(
                      label: Text(s == 1.0 ? t.t('normal') : '${s}x'),
                      selected: (current - s).abs() < 0.01,
                      onSelected: (_) => Navigator.pop(c, s),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) await widget.bridge.setRate(picked);
  }

  Future<void> _showQualitySheet() async {
    widget.onInteraction();
    final options = await widget.bridge.qualities();
    if (!mounted) return;
    final anySelected = options.any((o) => o.selected);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF16161B),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _SheetTitle(t.t('quality')),
            ),
            if (options.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Text(
                  t.t('quality_single'),
                  style: const TextStyle(color: Colors.white70, height: 1.35),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    _QualityTile(
                      label: t.t('quality_auto'),
                      detail: t.t('quality_auto_desc'),
                      selected: !anySelected,
                      onTap: () {
                        Navigator.pop(c);
                        widget.bridge.selectQuality(null);
                      },
                    ),
                    for (final o in options)
                      _QualityTile(
                        label: o.label,
                        selected: o.selected,
                        onTap: () {
                          Navigator.pop(c);
                          widget.bridge.selectQuality(o);
                        },
                      ),
                  ],
                ),
              ),
            if (widget.onSources != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(c);
                    widget.onSources!();
                  },
                  icon: const Icon(Icons.dns_rounded, size: 18),
                  label: Text(t.t('quality_other_sources')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _cycleFit() {
    widget.onInteraction();
    final i = videoFits.indexOf(widget.fit);
    widget.onFitChanged(videoFits[(i + 1) % videoFits.length]);
  }

  String _fitLabel(BoxFit fit) => switch (fit) {
        BoxFit.cover => t.t('fit_cover'),
        BoxFit.fill => t.t('fit_fill'),
        _ => t.t('fit_contain'),
      };

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 520;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Gesture layer under the controls.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _onTap,
              onDoubleTapDown: (d) => _onDoubleTapDown(d, width),
              onDoubleTap: () {},
              onLongPressStart: (_) => _onLongPressStart(),
              onLongPressEnd: (_) => _onLongPressEnd(),
              onLongPressCancel: _onLongPressEnd,
            ),
            if (_seekSide != 0) _SeekFeedback(side: _seekSide, seconds: _seekAccum),
            if (_rateBeforeBoost != null)
              const Positioned(
                top: 24,
                left: 0,
                right: 0,
                child: Center(child: _Pill(icon: Icons.fast_forward_rounded, label: '2x')),
              ),
            if (_locked)
              AnimatedOpacity(
                opacity: _showLockHint ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_showLockHint,
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: _RoundButton(
                          icon: Icons.lock_rounded,
                          tooltip: t.t('unlock'),
                          onTap: _toggleLock,
                          size: 52,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              IgnorePointer(
                ignoring: !widget.visible,
                child: AnimatedOpacity(
                  opacity: widget.visible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: _buildControls(compact),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildControls(bool compact) {
    final bridge = widget.bridge;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Scrims keep white text readable on bright frames.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.22, 0.62, 1],
                colors: [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
              ),
            ),
          ),
        ),
        // Top bar.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.subtitle != null)
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                  if (widget.onSources != null && widget.sourceLabel != null && !compact)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: ActionChip(
                        avatar: const Icon(Icons.dns_rounded, size: 16, color: Colors.white70),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(widget.sourceLabel!, overflow: TextOverflow.ellipsis),
                        ),
                        labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                        side: BorderSide.none,
                        onPressed: () {
                          widget.onInteraction();
                          widget.onSources!();
                        },
                      ),
                    ),
                  if (widget.onSources != null && (widget.sourceLabel == null || compact))
                    _TopIcon(Icons.dns_rounded, t.t('sources'), () {
                      widget.onInteraction();
                      widget.onSources!();
                    }),
                  if (widget.onSubtitles != null)
                    _TopIcon(Icons.closed_caption_rounded, t.t('subtitles'), () {
                      widget.onInteraction();
                      widget.onSubtitles!();
                    }),
                  _TopIcon(Icons.hd_rounded, t.t('quality'), _showQualitySheet),
                  if (widget.onExternal != null)
                    _TopIcon(Icons.open_in_new_rounded, t.t('open_in_external_player'), () {
                      widget.onInteraction();
                      widget.onExternal!();
                    }),
                ],
              ),
            ),
          ),
        ),
        // Center buttons.
        Center(
          child: ValueListenableBuilder<PlaybackSnapshot>(
            valueListenable: bridge.state,
            builder: (context, s, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RoundButton(
                  icon: Icons.replay_10_rounded,
                  onTap: () {
                    widget.onInteraction();
                    bridge.seekBy(const Duration(seconds: -10));
                  },
                ),
                SizedBox(width: compact ? 28 : 48),
                SizedBox(
                  width: 72,
                  height: 72,
                  child: s.buffering && !s.playing
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
                        )
                      : _RoundButton(
                          icon: s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 72,
                          onTap: () {
                            widget.onInteraction();
                            bridge.togglePlay();
                          },
                        ),
                ),
                SizedBox(width: compact ? 28 : 48),
                _RoundButton(
                  icon: Icons.forward_10_rounded,
                  onTap: () {
                    widget.onInteraction();
                    bridge.seekBy(const Duration(seconds: 10));
                  },
                ),
              ],
            ),
          ),
        ),
        // Bottom: seek bar and actions.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SeekBar(bridge: bridge, onInteraction: widget.onInteraction),
                  Row(
                    children: [
                      _BottomAction(
                        icon: Icons.lock_open_rounded,
                        label: compact ? null : t.t('lock_controls'),
                        onTap: _toggleLock,
                      ),
                      ValueListenableBuilder<PlaybackSnapshot>(
                        valueListenable: bridge.state,
                        builder: (context, s, _) => _BottomAction(
                          icon: Icons.speed_rounded,
                          label: s.rate == 1.0 ? (compact ? null : t.t('playback_speed')) : '${s.rate}x',
                          onTap: _showSpeedSheet,
                        ),
                      ),
                      _BottomAction(
                        icon: Icons.aspect_ratio_rounded,
                        label: compact ? null : _fitLabel(widget.fit),
                        onTap: _cycleFit,
                      ),
                      if (widget.onRotate != null)
                        _BottomAction(
                          icon: Icons.screen_rotation_rounded,
                          onTap: () {
                            widget.onInteraction();
                            widget.onRotate!();
                          },
                        ),
                      const Spacer(),
                      if (widget.onNext != null)
                        FilledButton.icon(
                          onPressed: () {
                            widget.onInteraction();
                            widget.onNext!();
                          },
                          icon: const Icon(Icons.skip_next_rounded),
                          label: Text(t.t('next_episode')),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            minimumSize: const Size(0, 38),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Seek bar with buffered range. While dragging it only moves the thumb and
/// shows the target time; the seek happens once, on release.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.bridge, required this.onInteraction});

  final PlaybackBridge bridge;
  final VoidCallback onInteraction;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragMs;
  bool _showRemaining = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlaybackSnapshot>(
      valueListenable: widget.bridge.state,
      builder: (context, s, _) {
        final durMs = s.duration.inMilliseconds.toDouble();
        final max = durMs > 0 ? durMs : 1.0;
        final posMs = (_dragMs ?? s.position.inMilliseconds.toDouble()).clamp(0.0, max);
        final bufMs = s.buffered.inMilliseconds.toDouble().clamp(0.0, max);
        final pos = Duration(milliseconds: posMs.round());
        final right = _showRemaining ? s.duration - pos : s.duration;
        final accent = Theme.of(context).colorScheme.primary;

        return Row(
          children: [
            SizedBox(
              width: 54,
              child: Text(
                formatPlaybackTime(pos),
                style: const TextStyle(color: Colors.white, fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white24,
                  secondaryActiveTrackColor: Colors.white54,
                  thumbColor: accent,
                  overlayColor: accent.withValues(alpha: 0.2),
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: _dragMs != null ? 9 : 7),
                  showValueIndicator: ShowValueIndicator.never,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: Slider(
                  value: posMs,
                  max: max,
                  secondaryTrackValue: bufMs,
                  onChangeStart: (v) {
                    widget.onInteraction();
                    setState(() => _dragMs = v);
                  },
                  onChanged: durMs <= 0 ? null : (v) => setState(() => _dragMs = v),
                  onChangeEnd: (v) {
                    widget.onInteraction();
                    widget.bridge.seek(Duration(milliseconds: v.round()));
                    // Keep the thumb where it was dropped until the engine
                    // reports the new position.
                    Future.delayed(const Duration(milliseconds: 400), () {
                      if (mounted) setState(() => _dragMs = null);
                    });
                  },
                ),
              ),
            ),
            GestureDetector(
              onTap: () => setState(() => _showRemaining = !_showRemaining),
              child: SizedBox(
                width: 64,
                child: Text(
                  durMs > 0 ? formatPlaybackTime(_showRemaining ? -right : right) : '--:--',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SeekFeedback extends StatelessWidget {
  const _SeekFeedback({required this.side, required this.seconds});

  final int side;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: side < 0 ? Alignment.centerLeft : Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: 0.34,
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: side < 0
                  ? const BorderRadius.horizontal(right: Radius.circular(400))
                  : const BorderRadius.horizontal(left: Radius.circular(400)),
            ),
            // Above the center buttons, so the label never covers them.
            child: Align(
              alignment: const Alignment(0, -0.3),
              child: _Pill(
                icon: side < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
                label: '${side < 0 ? '-' : '+'}$seconds s',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap, this.size = 52, this.tooltip});

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.black.withValues(alpha: 0.35),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: Colors.white, size: size * 0.56),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _TopIcon extends StatelessWidget {
  const _TopIcon(this.icon, this.tooltip, this.onTap);
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, color: Colors.white, size: 24),
    );
  }
}

class _BottomAction extends StatelessWidget {
  const _BottomAction({required this.icon, required this.onTap, this.label});
  final IconData icon;
  final String? label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      label: label == null ? const SizedBox.shrink() : Text(label!),
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        padding: EdgeInsets.symmetric(horizontal: label == null ? 6 : 10),
        minimumSize: const Size(40, 38),
      ),
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({required this.label, required this.selected, required this.onTap, this.detail});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Icon(
        selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
        color: selected ? Theme.of(context).colorScheme.primary : Colors.white54,
      ),
      title: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      subtitle: detail == null ? null : Text(detail!, style: const TextStyle(color: Colors.white54, fontSize: 12)),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 4),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
      ),
    );
  }
}
