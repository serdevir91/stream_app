import 'dart:math' as math;

/// One progress reading ready to save.
typedef ProgressSample = ({int pos, int dur, bool watched});

/// Turns a raw playback reading into what goes into watch history.
///
/// * [durationMs] <= 0 means the length is unknown. The row then stores an
///   estimate based on [runtimeMs]: direct streams never count as watched
///   from an estimate, embeds (which rarely report a length) do once past
///   [threshold] of the runtime.
/// * [finishing] is set when the viewer leaves for the next episode: past
///   70 % or within the last 5 minutes then counts as watched, because end
///   credits are usually skipped.
/// * Returns null when there is nothing worth saving yet.
ProgressSample? progressSample({
  required int positionMs,
  required int durationMs,
  required int runtimeMs,
  required double threshold,
  required bool isEmbed,
  bool finishing = false,
}) {
  var pos = positionMs;
  if (pos <= 0 || (isEmbed && pos < 5000)) return null;
  int dur;
  bool watched;
  if (durationMs > 0) {
    dur = durationMs;
    pos = math.min(pos, dur);
    watched = pos >= dur * threshold;
  } else if (isEmbed) {
    watched = pos >= runtimeMs * threshold;
    dur = math.max(runtimeMs, pos + 1000);
  } else {
    dur = math.max(runtimeMs, pos + 60000);
    watched = false;
  }
  if (finishing && !watched) {
    watched = pos >= dur * 0.7 || dur - pos <= 5 * 60 * 1000;
  }
  return (pos: pos, dur: dur, watched: watched);
}

/// A title marked watched stays watched: this session, or already in
/// history. Only the details screen's checkmark unmarks it.
bool keepWatched({
  required bool sampleWatched,
  required bool sessionWatched,
  required bool storedWatched,
}) =>
    sampleWatched || sessionWatched || storedWatched;
