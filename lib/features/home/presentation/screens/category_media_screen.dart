import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../search/presentation/screens/media_details_screen.dart';
import '../providers/home_provider.dart';
import '../../../../core/widgets/ui_kit.dart';

class CategoryMediaScreen extends ConsumerWidget {
  final String categoryKey;
  final String title;
  final int crossAxisCount;

  const CategoryMediaScreen({
    super.key,
    required this.categoryKey,
    required this.title,
    this.crossAxisCount = 3,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appTextProvider);
    final mediaAsync = ref.watch(categoryMediaProvider(categoryKey));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
      ),
      body: mediaAsync.when(
        data: (items) {
          if (items.isEmpty) {
            return EmptyState(icon: Icons.movie_filter_outlined, message: text.t('no_data'));
          }
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            gridDelegate: posterGridDelegate(context),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return PosterCard(
                title: item.title,
                imageUrl: item.posterUrl,
                rating: item.rating,
                subtitle: text.t(item.type == 'tv' ? 'series' : 'movie'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DarkScope(child: MediaDetailsScreen(mediaItem: item)),
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => EmptyState(
          icon: Icons.wifi_off_rounded,
          message: '$err',
          actionLabel: text.t('try_again'),
          onAction: () => ref.invalidate(categoryMediaProvider(categoryKey)),
        ),
      ),
    );
  }
}
