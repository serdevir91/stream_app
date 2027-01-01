import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/app_text.dart';
import '../../../core/player/player_device.dart';
import '../../../core/settings/app_settings_provider.dart';
import '../../../core/subtitles/video_name.dart';
import '../../../core/theme/theme_x.dart';
import '../../player/presentation/screens/player_screen.dart';

/// Plays a file from the device or a direct link in the app's own player.
Future<void> showOpenVideoSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => const _OpenVideoSheet(),
    );

class _OpenVideoSheet extends ConsumerStatefulWidget {
  const _OpenVideoSheet();

  @override
  ConsumerState<_OpenVideoSheet> createState() => _OpenVideoSheetState();
}

class _OpenVideoSheetState extends ConsumerState<_OpenVideoSheet> {
  final _link = TextEditingController();
  bool _badLink = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    if (PlayerDevice.supported) {
      final video = await PlayerDevice.pickVideo();
      if (video != null && mounted) _play(video.uri, isFile: true, fileName: video.name);
      return;
    }
    final picked = await FilePicker.platform.pickFiles(type: FileType.video);
    final path = picked?.files.single.path;
    if (path == null || !File(path).existsSync() || !mounted) return;
    _play(path, isFile: true);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final value = data?.text?.trim();
    if (value == null || value.isEmpty || !mounted) return;
    setState(() {
      _link.text = value;
      _badLink = false;
    });
  }

  void _openLink() {
    final value = _link.text.trim();
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty || !(uri.isScheme('http') || uri.isScheme('https'))) {
      setState(() => _badLink = true);
      return;
    }
    _play(value, isFile: false);
  }

  void _play(String source, {required bool isFile, String? fileName}) {
    final name = VideoName.parse(fileName ?? source);
    final title = name.title.isEmpty ? Uri.parse(source).host : name.title;
    final route = MaterialPageRoute<void>(
      builder: (_) => DarkScope(
        child: PlayerScreen(
          mediaId: PlayerScreen.openedId(fileName ?? source),
          sourceName: fileName,
          title: name.isEpisode
              ? '$title · S${name.season} E${name.episode}'
              : title,
          type: 'movie',
          localVideoPath: isFile ? source : null,
          initialStreamUrl: isFile ? null : source,
          initialStreams: isFile
              ? null
              : [
                  {'url': source, 'provider': Uri.parse(source).host, 'is_direct_link': true},
                ],
          subtitleLanguage: ref.read(appSettingsProvider).subtitleLanguage,
        ),
      ),
    );
    Navigator.of(context).pushReplacement(route);
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text.t('open_video'),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5),
          ),
          const SizedBox(height: 4),
          Text(text.t('open_video_desc'), style: TextStyle(color: context.fgMuted, fontSize: 14)),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _pickFile,
            icon: const Icon(Icons.folder_open_rounded),
            label: Text(text.t('open_file')),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _link,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            onChanged: (_) => setState(() => _badLink = false),
            onSubmitted: (_) => _openLink(),
            decoration: InputDecoration(
              hintText: text.t('open_link_hint'),
              prefixIcon: const Icon(Icons.link_rounded),
              errorText: _badLink ? text.t('open_link_bad') : null,
              suffixIcon: IconButton(
                icon: const Icon(Icons.content_paste_rounded),
                tooltip: MaterialLocalizations.of(context).pasteButtonLabel,
                onPressed: _paste,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: _link.text.trim().isEmpty ? null : _openLink,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(text.t('open_link')),
          ),
        ],
      ),
    );
  }
}
