import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../../core/subtitles/audio_probe.dart';
import '../../../../core/subtitles/online_subtitle_repository.dart';
import '../../../../core/subtitles/subtitle_engine.dart';
import '../../../../core/subtitles/subtitle_sync.dart';

enum SubtitleOrigin { stream, online, file }

/// One subtitle the viewer can pick.
class SubtitleChoice {
  SubtitleChoice(this.subtitle, this.origin);

  final OnlineSubtitleResult subtitle;
  final SubtitleOrigin origin;

  /// Set once the file was compared with the sound of this video.
  SyncMatch? match;
  SubtitleDocument? _document;
}

enum SyncPhase {
  /// Nothing to time, or not looked at yet.
  idle,
  searching,

  /// Subtitle is on screen with its own times while the sound is checked.
  listening,

  /// Times were set from the sound.
  synced,

  /// The sound did not confirm any file; its own times are used.
  unverified,
}

/// What the probe needs to know about the video that is playing.
class PlayingVideo {
  const PlayingVideo({
    required this.url,
    required this.duration,
    this.headers,
    this.isLocal = false,
    this.metered = false,
  });

  final String url;
  final Duration duration;
  final Map<String, String>? headers;
  final bool isLocal;

  /// On mobile data only what the viewer asked for is heard.
  final bool metered;
}

typedef SubtitleSearch = Future<List<OnlineSubtitleResult>> Function(
  String language,
);
typedef SubtitleLoader = Future<List<int>> Function(OnlineSubtitleResult);

/// Finds subtitles for the playing video, shows the likeliest one at once,
/// then listens to the sound, keeps the file that really belongs to this
/// release and puts it in time.
class SubtitleSession extends ChangeNotifier {
  SubtitleSession({
    required this.search,
    SubtitleLoader? loader,
    AudioProbe Function(PlayingVideo video)? probe,
  })  : _load = loader ?? _download,
        _newProbe =
            probe ?? ((v) => AudioProbe(url: v.url, headers: v.headers));

  final SubtitleSearch search;
  final SubtitleLoader _load;
  final AudioProbe Function(PlayingVideo video) _newProbe;

  /// Up to this length the samples are most of the film anyway, so when they
  /// give no answer the rest is heard too.
  static const Duration _short = Duration(minutes: 30);

  /// How many files are compared with the sound.
  static const int _compared = 6;

  List<SubtitleChoice> _choices = const [];
  List<SubtitleChoice> get choices => _choices;

  SubtitleChoice? _active;
  SubtitleChoice? get active => _active;

  /// Cues of the active subtitle on the video's clock. Empty when off.
  SubtitleDocument get document => _document;
  SubtitleDocument _document = SubtitleDocument.empty;

  SyncPhase get phase => _phase;
  SyncPhase _phase = SyncPhase.idle;

  /// 0 to 1 while [SyncPhase.listening].
  double get progress => _progress;
  double _progress = 0;

  /// The whole film has been heard; another check would say the same.
  bool get heardAll => _film != null;

  bool get synced => _phase == SyncPhase.synced;

  List<SpeechWindow>? _samples;
  SpeechWindow? _film;
  SubtitleDocument? _externalReference;
  AudioProbe? _running;
  int _run = 0;
  bool _disposed = false;

  /// True when an external reference caption track (for example from a WebView
  /// `<video>` element) is available for timing alignment.
  bool get hasExternalReference =>
      _externalReference != null && _externalReference!.cues.length >= 20;

  /// Starts over for a new video or mirror.
  void reset() {
    _run++;
    _running?.cancel();
    _running = null;
    _choices = const [];
    _active = null;
    _document = SubtitleDocument.empty;
    _samples = null;
    _film = null;
    _externalReference = null;
    _phase = SyncPhase.idle;
    _progress = 0;
    _tell();
  }

  /// Subtitles that came with the stream, or a file next to the video.
  void addChoices(Iterable<SubtitleChoice> more) {
    final known = {for (final c in _choices) c.subtitle.url};
    _choices = [
      ..._choices,
      for (final c in more)
        if (known.add(c.subtitle.url)) c,
    ];
    _tell();
  }

  /// Searches [language] and lists what was found.
  Future<void> find(String language) async {
    final run = _run;
    final before = _phase;
    _set(SyncPhase.searching);
    List<OnlineSubtitleResult> found;
    try {
      found = await search(language);
    } catch (e) {
      debugPrint('Subtitle search failed: $e');
      found = const [];
    }
    if (_gone(run)) return;
    _phase = before;
    addChoices([for (final f in found) SubtitleChoice(f, SubtitleOrigin.online)]);
  }

  /// Shows [choice] with the best times known for it.
  Future<bool> select(SubtitleChoice choice) async {
    final run = _run;
    final doc = await _documentOf(choice);
    if (_gone(run) || doc == null) return false;
    _active = choice;
    _apply(choice, doc);
    return true;
  }

  void turnOff() {
    _run++;
    _running?.cancel();
    _running = null;
    _active = null;
    _document = SubtitleDocument.empty;
    _phase = SyncPhase.idle;
    _tell();
  }

  /// The automatic path: show the best guess for the first of [languages]
  /// that has any file, then let the sound decide.
  Future<void> start(
    List<String> languages, {
    required Future<PlayingVideo?> Function() video,
    bool autoSync = true,
  }) async {
    final run = _run;
    for (final language in languages) {
      var mine = _inLanguage(language);
      if (mine.isEmpty) {
        await find(language);
        if (_gone(run)) return;
        mine = _inLanguage(language);
      }
      for (final c in mine.take(_compared)) {
        if (await select(c)) break;
        if (_gone(run)) return;
      }
      if (_active != null) break;
    }
    if (_active == null || !autoSync) return;
    final playing = await video();
    if (_gone(run)) return;
    final bool matched;
    if (playing != null) {
      matched = await sync(playing);
    } else if (_externalReference != null && _externalReference!.cues.length >= 20) {
      matched = await syncWithReference(_externalReference!);
    } else {
      return;
    }
    // A file found by name alone that the sound speaks against is most likely
    // another film's. Showing nothing is better; it stays in the list.
    final shown = _active;
    if (!matched && shown != null && shown.subtitle.byName && (shown.match?.unlikely ?? false)) {
      turnOff();
    }
  }

  /// Stores a reference caption timeline from the playing video (for example a
  /// WebView `<video>`'s text track) and aligns the active subtitle against it.
  Future<bool> syncWithReference(
    SubtitleDocument reference, {
    bool onlyActive = false,
  }) async {
    if (reference.cues.length < 20) return false;
    _externalReference = reference;
    final start = _active;
    if (start == null) return false;
    final run = ++_run;
    _running?.cancel();
    _running = null;

    final language = start.subtitle.languageCode;
    final rivals = onlyActive
        ? [start]
        : [
            start,
            ..._inLanguage(language).where((c) => !identical(c, start)),
          ].take(_compared).toList();
    _progress = 0.5;
    _set(SyncPhase.listening);

    final docs = await Future.wait(rivals.map(_documentOf));
    if (_gone(run)) return false;
    final files = [
      for (var i = 0; i < rivals.length; i++)
        if (docs[i] != null) (choice: rivals[i], doc: docs[i]!),
    ];
    final matched = await _pick(
      files,
      [SubtitleSync.fromDocument(reference)],
      pieces: true,
      run: run,
    );
    if (_gone(run)) return false;
    _set(matched ? SyncPhase.synced : SyncPhase.unverified);
    return matched;
  }

  /// Compares the files with the sound of [video]. [wholeFilm] listens to
  /// everything, which also repairs subtitles of another cut; it is automatic
  /// for files on the device, where it costs no data. With [onlyActive] the
  /// viewer's own pick stays.
  Future<bool> sync(
    PlayingVideo video, {
    bool wholeFilm = false,
    bool onlyActive = false,
  }) async {
    final start = _active;
    if (start == null || video.duration < const Duration(minutes: 3)) {
      return false;
    }
    final run = ++_run;
    _running?.cancel();
    final language = start.subtitle.languageCode;
    final rivals = onlyActive
        ? [start]
        : [
            start,
            ..._inLanguage(language).where((c) => !identical(c, start)),
          ].take(_compared).toList();
    _progress = 0;
    _set(SyncPhase.listening);

    final docs = await Future.wait(rivals.map(_documentOf));
    if (_gone(run)) return false;
    final files = [
      for (var i = 0; i < rivals.length; i++)
        if (docs[i] != null) (choice: rivals[i], doc: docs[i]!),
    ];

    final probe = _running = _newProbe(video);
    void report(double p) {
      if (_gone(run)) return;
      _progress = p;
      _tell();
    }

    var matched = false;
    try {
      if (!wholeFilm && !video.isLocal) {
        final heard =
            _samples ??= await probe.samples(video.duration, onProgress: report);
        if (_gone(run)) return false;
        if (heard.isEmpty) {
          _samples = null;
        } else {
          matched = await _pick(files, heard, pieces: false, run: run);
          if (_gone(run)) return false;
        }
      }
      if (wholeFilm || video.isLocal || (!matched && !video.metered && video.duration <= _short)) {
        final film =
            _film ??= await probe.wholeFilm(video.duration, onProgress: report);
        if (_gone(run)) return false;
        if (film != null) {
          matched = await _pick(files, [film], pieces: true, run: run);
        }
      }
    } catch (e) {
      debugPrint('Subtitle sync failed: $e');
    }
    if (_gone(run)) return false;
    _running = null;
    // A subtitle the service sent with the video is still a good clock when
    // the sound gives no answer.
    if (!matched) matched = await _pickByReference(files, run);
    if (_gone(run)) return false;
    _set(matched ? SyncPhase.synced : SyncPhase.unverified);
    return matched;
  }

  Future<bool> _pick(
    List<({SubtitleChoice choice, SubtitleDocument doc})> files,
    List<SpeechWindow> heard, {
    required bool pieces,
    required int run,
  }) async {
    if (files.isEmpty) return false;
    final matches = await SubtitleSync.matchAll(
      heard,
      [for (final f in files) f.doc],
      pieces: pieces,
    );
    if (_gone(run)) return false;
    var best = -1;
    for (var i = 0; i < files.length; i++) {
      files[i].choice.match = matches[i];
      if (!matches[i].reliable) continue;
      if (best < 0 || matches[i].score > matches[best].score) best = i;
    }
    if (best < 0) return false;
    // Near-equal files: stay with the one already on screen.
    final on = files.indexWhere((f) => identical(f.choice, _active));
    if (on >= 0 &&
        matches[on].reliable &&
        matches[best].score - matches[on].score < 0.015) {
      best = on;
    }
    _active = files[best].choice;
    _document = matches[best].retime(files[best].doc);
    return true;
  }

  Future<bool> _pickByReference(
    List<({SubtitleChoice choice, SubtitleDocument doc})> files,
    int run,
  ) async {
    for (final c in _choices) {
      if (c.origin != SubtitleOrigin.stream || identical(c, _active)) continue;
      final doc = await _documentOf(c);
      if (_gone(run)) return false;
      if (doc == null || doc.cues.length < 30) continue;
      return _pick(files, [SubtitleSync.fromDocument(doc)],
          pieces: true, run: run);
    }
    return false;
  }

  void _apply(SubtitleChoice choice, SubtitleDocument doc) {
    final match = choice.match;
    final known = match != null && match.reliable;
    _document = known ? match.retime(doc) : doc;
    if (_phase != SyncPhase.listening) {
      _phase = known
          ? SyncPhase.synced
          : (match == null ? SyncPhase.idle : SyncPhase.unverified);
    }
    _tell();
  }

  List<SubtitleChoice> _inLanguage(String language) => [
        for (final c in _choices)
          if (sameLanguage(c.subtitle.languageCode, language)) c,
      ];

  Future<SubtitleDocument?> _documentOf(SubtitleChoice choice) async {
    final known = choice._document;
    if (known != null) return known.isEmpty ? null : known;
    try {
      final bytes = await _load(choice.subtitle);
      final doc =
          SubtitleEngine.parseBytes(bytes, format: choice.subtitle.format);
      choice._document = doc;
      return doc.isEmpty ? null : doc;
    } catch (e) {
      debugPrint('Subtitle load failed: $e');
      return null;
    }
  }

  static Future<List<int>> _download(OnlineSubtitleResult subtitle) async {
    if (subtitle.url.startsWith('http')) {
      final response = await Dio().get<List<int>>(
        subtitle.url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      return response.data ?? const [];
    }
    final path = subtitle.url.startsWith('file://')
        ? Uri.parse(subtitle.url).toFilePath()
        : subtitle.url;
    return File(path).readAsBytes();
  }

  bool _gone(int run) => _disposed || run != _run;

  void _set(SyncPhase phase) {
    _phase = phase;
    _tell();
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _running?.cancel();
    super.dispose();
  }
}

const Map<String, String> _threeLetter = {
  'tur': 'tr',
  'eng': 'en',
  'spa': 'es',
  'ger': 'de',
  'deu': 'de',
  'fre': 'fr',
  'fra': 'fr',
  'ita': 'it',
  'por': 'pt',
  'rus': 'ru',
  'ara': 'ar',
  'per': 'fa',
  'fas': 'fa',
  'turkish': 'tr',
  'english': 'en',
};

/// 'tr', 'tur', 'tr-TR' and 'Turkish' are the same language.
bool sameLanguage(String a, String b) => shortLanguage(a) == shortLanguage(b);

String shortLanguage(String value) {
  final v = value.trim().toLowerCase();
  final known = _threeLetter[v];
  if (known != null) return known;
  return v.split(RegExp(r'[-_]')).first;
}
