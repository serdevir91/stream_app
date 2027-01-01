import 'package:flutter/material.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings.dart';
import '../../../../core/subtitles/subtitle_prefs.dart';
import '../widgets/player_panel.dart';
import 'subtitle_session.dart';

/// A subtitle track inside the video file, drawn by the engine itself.
class EmbeddedTrack {
  const EmbeddedTrack({required this.label, required this.selected, required this.onSelect});
  final String label;
  final bool selected;
  final VoidCallback onSelect;
}

/// What the player screen offers the subtitle panel.
class SubtitleControls {
  const SubtitleControls({
    required this.session,
    required this.offset,
    required this.onOffset,
    required this.onOff,
    required this.onSelect,
    required this.onSync,
    required this.onFind,
    required this.onAddFile,
    required this.language,
    this.canSearch = true,
    this.canAutoSync = true,
    this.embedded = const [],
  });

  final SubtitleSession session;

  /// Manual correction in seconds, positive is later.
  final double offset;
  final ValueChanged<double> onOffset;
  final VoidCallback onOff;
  final ValueChanged<SubtitleChoice> onSelect;
  final void Function({required bool wholeFilm}) onSync;
  final ValueChanged<String> onFind;
  final VoidCallback onAddFile;
  final String language;
  final bool canSearch;
  final bool canAutoSync;
  final List<EmbeddedTrack> embedded;

  bool get isOn => session.active != null || embedded.any((t) => t.selected);
}

class SubtitlePanel extends StatefulWidget {
  const SubtitlePanel({super.key, required this.controls, required this.text});

  final SubtitleControls controls;
  final AppText text;

  @override
  State<SubtitlePanel> createState() => _SubtitlePanelState();
}

class _SubtitlePanelState extends State<SubtitlePanel> {
  bool _languages = false;

  AppText get t => widget.text;

  @override
  Widget build(BuildContext context) {
    final c = widget.controls;
    return ListenableBuilder(
      listenable: c.session,
      builder: (context, _) => _languages ? _languageList(c) : _main(c),
    );
  }

  Widget _languageList(SubtitleControls c) => PlayerPanel(
        title: t.t('sub_other_language'),
        onBack: () => setState(() => _languages = false),
        children: [
          for (final e in supportedSubtitleLanguages.entries)
            PanelRow(
              label: e.value,
              onTap: () {
                setState(() => _languages = false);
                c.onFind(e.key);
              },
            ),
        ],
      );

  Widget _main(SubtitleControls c) {
    final s = c.session;
    final groups = <String, List<SubtitleChoice>>{};
    for (final choice in s.choices) {
      groups.putIfAbsent(shortLanguage(choice.subtitle.languageCode), () => []).add(choice);
    }
    final order = groups.keys.toList()
      ..sort((a, b) {
        int rank(String l) => sameLanguage(l, c.language) ? 0 : (l == 'en' ? 1 : 2);
        return rank(a).compareTo(rank(b));
      });
    return PlayerPanel(
      title: t.t('subtitles'),
      children: [
        if (s.active != null) ...[
          _status(c),
          _nudge(c),
          _size(),
          const Divider(color: Colors.white12, height: 18),
        ],
        PanelRow(label: t.t('off'), selected: !c.isOn, onTap: c.onOff),
        if (c.embedded.isNotEmpty) PanelHeading(t.t('sub_in_video')),
        for (final e in c.embedded)
          PanelRow(label: e.label, selected: e.selected, onTap: e.onSelect),
        for (final language in order) ...[
          PanelHeading(supportedSubtitleLanguages[language] ?? language.toUpperCase()),
          for (final choice in groups[language]!)
            PanelRow(
              label: _name(choice),
              detail: _detail(choice),
              selected: identical(choice, s.active),
              onTap: () => c.onSelect(choice),
            ),
        ],
        if (s.phase == SyncPhase.searching)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Text(t.t('sub_searching'), style: const TextStyle(color: Colors.white70)),
              ],
            ),
          )
        else if (s.choices.isEmpty && c.embedded.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
            child: Text(
              t.t(c.canSearch ? 'sub_none_found' : 'sub_none_local'),
              style: const TextStyle(color: Colors.white60, height: 1.35),
            ),
          ),
        const Divider(color: Colors.white12, height: 18),
        if (c.canSearch)
          PanelRow(
            icon: Icons.translate_rounded,
            label: t.t('sub_other_language'),
            onTap: () => setState(() => _languages = true),
          ),
        PanelRow(
          icon: Icons.upload_file_rounded,
          label: t.t('sub_add_file'),
          onTap: c.onAddFile,
        ),
      ],
    );
  }

  Widget _status(SubtitleControls c) {
    final s = c.session;
    final accent = Theme.of(context).colorScheme.primary;
    final (icon, title, detail) = switch (s.phase) {
      SyncPhase.listening => (
          null,
          t.t('sub_listening').replaceAll('{param}', '${(s.progress * 100).round()}'),
          t.t('sub_listening_desc'),
        ),
      SyncPhase.synced => (
          Icons.check_circle_rounded,
          t.t('sub_synced'),
          _moved(s),
        ),
      SyncPhase.unverified => (
          Icons.help_outline_rounded,
          t.t('sub_unverified'),
          t.t('sub_unverified_desc'),
        ),
      _ => (Icons.schedule_rounded, t.t('sub_not_timed'), t.t('sub_not_timed_desc')),
    };
    final busy = s.phase == SyncPhase.listening;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (busy)
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          value: s.progress > 0 ? s.progress : null,
                        ),
                      ),
                    )
                  else
                    Icon(
                      icon,
                      size: 22,
                      color: s.phase == SyncPhase.synced ? accent : Colors.white70,
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                        const SizedBox(height: 2),
                        Text(detail, style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35)),
                      ],
                    ),
                  ),
                ],
              ),
              if (!busy && c.canAutoSync)
                Wrap(
                  spacing: 4,
                  children: [
                    if (s.phase != SyncPhase.synced)
                      _action(t.t('sub_sync_now'), () => c.onSync(wholeFilm: false)),
                    if (!s.heardAll)
                      _action(t.t('sub_sync_precise'), () => c.onSync(wholeFilm: true)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(String label, VoidCallback onTap) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 40),
        ),
        child: Text(label),
      );

  /// "moved by 7.3 s" or "3 cuts repaired".
  String _moved(SubtitleSession s) {
    final m = s.active?.match;
    if (m == null || m.segments.isEmpty) return t.t('sub_synced_desc');
    // Steps under a second are drift, not a cut.
    var cuts = 0;
    for (var i = 1; i < m.segments.length; i++) {
      final d = m.segments[i].offset - m.segments[i - 1].offset;
      if (d.inMilliseconds.abs() >= 800) cuts++;
    }
    if (cuts > 0) return t.t('sub_synced_cuts').replaceAll('{param}', '$cuts');
    final sec = m.offset.inMilliseconds / 1000;
    if (sec.abs() < 0.3 && m.scale == 1) return t.t('sub_synced_desc');
    return t.t('sub_synced_shift').replaceAll('{param}', '${sec > 0 ? '+' : ''}${sec.toStringAsFixed(1)}');
  }

  Widget _nudge(SubtitleControls c) {
    Widget step(String label, double by) => Expanded(
          child: TextButton(
            onPressed: () => c.onOffset(c.offset + by),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 44),
            ),
            child: Text(label),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          Row(
            children: [
              step('−0.5', -0.5),
              step('−0.1', -0.1),
              Expanded(
                flex: 2,
                child: TextButton(
                  onPressed: c.offset == 0 ? null : () => c.onOffset(0),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white,
                    minimumSize: const Size(0, 44),
                  ),
                  child: Text(
                    '${c.offset > 0 ? '+' : ''}${c.offset.toStringAsFixed(1)} s',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
              step('+0.1', 0.1),
              step('+0.5', 0.5),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(t.t('sub_earlier'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
              Text(t.t('sub_later'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _size() => Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 12, 0),
        child: Row(
          children: [
            Expanded(child: Text(t.t('sub_size'), style: const TextStyle(color: Colors.white, fontSize: 14))),
            ValueListenableBuilder<double>(
              valueListenable: SubtitlePrefs.textScale,
              builder: (context, now, _) => Row(
                children: [
                  for (final (scale, px) in const [(0.8, 13.0), (1.0, 16.0), (1.3, 20.0), (1.6, 24.0)])
                    IconButton(
                      tooltip: '${(scale * 100).round()}%',
                      onPressed: () => SubtitlePrefs.setTextScale(scale),
                      icon: Text(
                        'A',
                        style: TextStyle(
                          fontSize: px,
                          fontWeight: FontWeight.w700,
                          color: (now - scale).abs() < 0.05
                              ? Theme.of(context).colorScheme.primary
                              : Colors.white60,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );

  String _name(SubtitleChoice c) {
    final release = c.subtitle.releaseName;
    final name = release != null && release.isNotEmpty ? release : c.subtitle.label;
    return name.isEmpty ? t.t('subtitles') : name.replaceAll(RegExp(r'\.(srt|vtt|ass)$'), '');
  }

  String? _detail(SubtitleChoice c) {
    final m = c.match;
    if (m != null) return t.t(m.reliable ? 'sub_fits' : 'sub_no_fit');
    return switch (c.origin) {
      SubtitleOrigin.stream => t.t('sub_from_stream'),
      SubtitleOrigin.file => t.t('sub_from_file'),
      SubtitleOrigin.online => null,
    };
  }
}
