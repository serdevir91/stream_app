import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mini_player_provider.dart';
import '../../../../core/widgets/app_network_image.dart';
import '../../../../core/theme/theme_x.dart';

class MiniPlayer extends ConsumerWidget {
  final VoidCallback onTap;
  final VoidCallback onClose;

  const MiniPlayer({
    super.key,
    required this.onTap,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(miniPlayerProvider);
    if (!state.isActive) return const SizedBox.shrink();

    final isTv = state.type == 'tv' || state.type == 'series' || state.type == 'show';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 64,
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: context.cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.line),
        ),
        child: Row(
          children: [
            if (state.posterUrl != null)
              AppNetworkImage(
                state.posterUrl!,
                width: 48,
                height: 64,
                fit: BoxFit.cover,
                errorBuilder: (_, error, stackTrace) => Container(
                  width: 48,
                  height: 64,
                  color: context.cs.surfaceContainerHighest,
                  child: Icon(Icons.movie, color: context.fgFaint, size: 20),
                ),
              )
            else
              Container(
                width: 48,
                height: 64,
                color: context.cs.surfaceContainerHighest,
                child: Icon(Icons.movie, color: context.fgFaint, size: 20),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.fg,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (isTv)
                    Text(
                      'S${state.season}:E${state.episode}',
                      style: TextStyle(
                        color: context.fgMuted,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              onPressed: () {
                ref.read(miniPlayerProvider.notifier).setPlaying(!state.isPlaying);
              },
              icon: Icon(
                state.isPlaying ? Icons.pause : Icons.play_arrow,
                color: context.fg,
              ),
            ),
            IconButton(
              onPressed: () {
                ref.read(miniPlayerProvider.notifier).deactivate();
                onClose();
              },
              icon: Icon(Icons.close, color: context.fgMuted, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
