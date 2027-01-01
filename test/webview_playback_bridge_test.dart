import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_app/core/i18n/app_text.dart';
import 'package:stream_app/core/subtitles/online_subtitle_repository.dart';
import 'package:stream_app/core/subtitles/subtitle_engine.dart';
import 'package:stream_app/features/player/presentation/subtitles/subtitle_panel.dart';
import 'package:stream_app/features/player/presentation/subtitles/subtitle_session.dart';
import 'package:stream_app/features/player/presentation/widgets/player_controls.dart';
import 'package:stream_app/features/player/presentation/widgets/webview_playback_bridge.dart';

String _buildSrt(List<(int, int)> intervalsMs, {int shiftMs = 0}) {
  String fmt(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final h = (clamped ~/ 3600000).toString().padLeft(2, '0');
    final m = ((clamped % 3600000) ~/ 60000).toString().padLeft(2, '0');
    final s = ((clamped % 60000) ~/ 1000).toString().padLeft(2, '0');
    final rem = (clamped % 1000).toString().padLeft(3, '0');
    return '$h:$m:$s,$rem';
  }

  final buf = StringBuffer();
  for (var i = 0; i < intervalsMs.length; i++) {
    final (start, end) = intervalsMs[i];
    buf.writeln('${i + 1}');
    buf.writeln('${fmt(start + shiftMs)} --> ${fmt(end + shiftMs)}');
    buf.writeln('Line ${i + 1}');
    buf.writeln();
  }
  return buf.toString();
}

/// Non-periodic dialogue rhythm over ~15 minutes so cross-correlation has a
/// single sharp peak.
List<(int, int)> _sampleDialogue() {
  final out = <(int, int)>[];
  var t = 15000;
  for (var i = 0; i < 120; i++) {
    final dur = 1400 + ((i * 733 + i * i * 37) % 2600);
    out.add((t, t + dur));
    final gap = 1200 + ((i * 1997 + i * i * 113) % 7500);
    t += dur + gap;
  }
  return out;
}

void main() {
  group('WebViewPlaybackBridge', () {
    test('parses playback state, qualities, audio, subtitles and sends commands',
        () async {
      final sent = <(Map<String, dynamic>, bool)>[];
      SubtitleDocument? receivedRef;
      Duration? reportedPos;

      final bridge = WebViewPlaybackBridge(
        sendCommand: (cmd, {bool broadcast = false}) async {
          sent.add((cmd, broadcast));
        },
        onReferenceSubtitles: (doc) => receivedRef = doc,
        onStateReported: (pos, dur, playing) => reportedPos = pos,
      );

      expect(bridge.hasVideo.value, isFalse);

      var trackTicks = 0;
      bridge.tracksChanged.addListener(() => trackTicks++);

      final handled = bridge.handleMessage(
        jsonEncode({
          'type': 'state',
          'attached': true,
          'playing': true,
          'buffering': false,
          'currentTime': 125.5,
          'duration': 3600.0,
          'buffered': 240.0,
          'rate': 1.25,
          'width': 1920,
          'height': 1080,
          'qualities': [
            {'id': 'hls:0', 'height': 720, 'bitrate': 2500000, 'selected': false},
            {'id': 'hls:1', 'height': 1080, 'bitrate': 5000000, 'selected': true},
          ],
          'audioTracks': [
            {'id': 'hls:0', 'label': 'English', 'selected': true},
            {'id': 'hls:1', 'label': 'Turkish', 'selected': false},
          ],
          'subtitleTracks': [
            {'id': 'tt:0', 'label': 'English', 'language': 'en', 'selected': true},
          ],
        }),
      );

      expect(handled, isTrue);
      expect(bridge.hasVideo.value, isTrue);
      expect(trackTicks, 1);
      expect(reportedPos, const Duration(milliseconds: 125500));
      expect(bridge.state.value.playing, isTrue);
      expect(bridge.state.value.duration, const Duration(seconds: 3600));
      expect(bridge.state.value.rate, 1.25);
      expect(bridge.videoSize, const Size(1920, 1080));

      final qualities = await bridge.qualities();
      expect(qualities.map((q) => q.height).toList(), [1080, 720]);
      expect(qualities.first.selected, isTrue);

      final audio = await bridge.audioTracks();
      expect(audio.length, 2);
      expect(bridge.subtitleTracks.single.label, 'English');

      await bridge.pause();
      await bridge.play();
      await bridge.seek(const Duration(seconds: 90));
      await bridge.setRate(1.5);
      await bridge.selectQuality(qualities.last);
      await bridge.selectQuality(null);
      await bridge.selectAudio(audio.last);
      await bridge.selectSubtitleTrack('tt:0');
      await bridge.disablePageSubtitles();
      await bridge.setFit(BoxFit.cover);
      await bridge.useSitePlayer();
      await bridge.useAppPlayer();

      expect(sent.map((e) => e.$1['action']).toList(), [
        'pause',
        'play',
        'seek',
        'setRate',
        'selectQuality',
        'selectQuality',
        'selectAudio',
        'selectSubtitle',
        'disableSubtitles',
        'setFit',
        'useSitePlayer',
        'useAppPlayer',
      ]);
      expect(sent[4].$1['id'], 'hls:0');
      expect(sent[5].$1['id'], isNull);
      expect(sent[8].$2, isTrue); // disableSubtitles broadcasts
      expect(sent[10].$2, isTrue); // useSitePlayer broadcasts

      // Reference cues callback
      final cues = [
        for (var i = 0; i < 25; i++) [i * 2000, i * 2000 + 1200],
      ];
      expect(
        bridge.handleMessage(jsonEncode({'type': 'referenceCues', 'cues': cues})),
        isTrue,
      );
      expect(receivedRef, isNotNull);
      expect(receivedRef!.cues.length, 25);

      // Detach clears hasVideo
      bridge.handleMessage(jsonEncode({'type': 'detached'}));
      expect(bridge.hasVideo.value, isFalse);

      bridge.dispose();
    });
  });

  group('SubtitleSession.syncWithReference', () {
    test('aligns a shifted online subtitle against WebView reference cues',
        () async {
      final dialogue = _sampleDialogue();
      final refDoc = SubtitleDocument([
        for (final (s, e) in dialogue)
          SubtitleCue(
            start: Duration(milliseconds: s),
            end: Duration(milliseconds: e),
            text: 'ref',
          ),
      ]);
      // Online subtitle is 7.5 s early, so sync must shift it by +7.5 s.
      final shiftedBytes =
          Uint8List.fromList(utf8.encode(_buildSrt(dialogue, shiftMs: -7500)));

      final subResult = const OnlineSubtitleResult(
        url: 'https://example.test/tr.srt',
        label: 'Turkish',
        languageCode: 'tr',
        format: 'srt',
      );

      final session = SubtitleSession(
        search: (lang) async => lang == 'tr' ? [subResult] : const [],
        loader: (_) async => shiftedBytes,
      );

      // Start without a direct PlayingVideo (WebView mode), then receive reference cues.
      await session.start(['tr'], video: () async => null);
      expect(session.active, isNotNull);
      expect(session.phase, SyncPhase.idle);

      final ok = await session.syncWithReference(refDoc);
      expect(ok, isTrue);
      expect(session.phase, SyncPhase.synced);
      expect(session.hasExternalReference, isTrue);
      final shiftMs = session.active!.match!.offset.inMilliseconds;
      expect((shiftMs - 7500).abs(), lessThan(400));

      session.dispose();
    });
  });

  testWidgets('PlayerControls refreshes tracks and exposes Use site player',
      (tester) async {
    var sitePlayerTapped = false;
    final bridge = WebViewPlaybackBridge(
      sendCommand: (_, {bool broadcast = false}) async {},
    );
    bridge.handleMessage(
      jsonEncode({
        'type': 'state',
        'attached': true,
        'playing': true,
        'currentTime': 10,
        'duration': 600,
      }),
    );

    final session = SubtitleSession(search: (_) async => const []);
    addTearDown(() {
      bridge.dispose();
      session.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerControls(
            bridge: bridge,
            text: const AppText('tr'),
            title: 'Test Film',
            visible: true,
            onShow: () {},
            onHide: () {},
            onInteraction: () {},
            onBack: () {},
            fit: BoxFit.contain,
            onFitChanged: (_) {},
            onUseSitePlayer: () => sitePlayerTapped = true,
            subtitles: SubtitleControls(
              session: session,
              offset: 0,
              onOffset: (_) {},
              onOff: () {},
              onSelect: (_) {},
              onSync: ({required wholeFilm}) {},
              onFind: (_) {},
              onAddFile: () {},
              language: 'tr',
              canAutoSync: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Initially no quality icon until qualities arrive asynchronously.
    expect(find.byIcon(Icons.hd_rounded), findsNothing);

    bridge.handleMessage(
      jsonEncode({
        'type': 'state',
        'attached': true,
        'playing': true,
        'currentTime': 12,
        'duration': 600,
        'qualities': [
          {'id': 'hls:0', 'height': 1080, 'selected': false},
          {'id': 'hls:1', 'height': 720, 'selected': false},
        ],
      }),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.hd_rounded), findsOneWidget);

    // Open More panel and tap "Site oynatıcısını kullan".
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Site oynatıcısını kullan'), findsOneWidget);
    await tester.tap(find.text('Site oynatıcısını kullan'));
    await tester.pumpAndSettle();

    expect(sitePlayerTapped, isTrue);
  });
}
