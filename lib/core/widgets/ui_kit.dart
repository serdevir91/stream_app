import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';
import '../theme/theme_x.dart';
import 'app_network_image.dart';

/// Screen-size steps shared by every layout.
class Breakpoints {
  Breakpoints._();

  /// Width where the side rail replaces the bottom bar.
  static const double rail = 840;

  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= rail;

  /// Poster width for horizontal rails, by screen width.
  static double posterWidth(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w >= 1400) return 160;
    if (w >= 900) return 146;
    if (w >= 600) return 132;
    return 116;
  }
}

/// Picks a TMDB image size for the box it is drawn in, so a 116 px poster
/// does not download a 500 px file and a full-width hero is not blurry.
String tmdbSized(String? url, String size) {
  if (url == null || url.isEmpty) return '';
  final i = url.indexOf('/t/p/');
  if (i < 0) return url;
  final rest = url.substring(i + 5);
  final slash = rest.indexOf('/');
  if (slash < 0) return url;
  return '${url.substring(0, i + 5)}$size${rest.substring(slash)}';
}

/// Section title with an optional "see all" action.
/// Responsive grid for [PosterCard]s: poster 2:3 plus two text lines.
SliverGridDelegate posterGridDelegate(BuildContext context) {
  return PosterGridDelegate(
    maxTileWidth: Breakpoints.isWide(context) ? 170 : 130,
    textHeight: 46 * MediaQuery.textScalerOf(context).scale(1),
  );
}

/// Tile height follows the real tile width (2:3 poster) plus a fixed text
/// block, so titles never overflow whatever the column count.
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    required this.maxTileWidth,
    required this.textHeight,
    this.spacing = 12,
    this.runSpacing = 14,
  });

  final double maxTileWidth;
  final double textHeight;
  final double spacing;
  final double runSpacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final count = ((width + spacing) / (maxTileWidth + spacing)).ceil().clamp(2, 12);
    final tileWidth = (width - spacing * (count - 1)) / count;
    final tileHeight = tileWidth * 1.5 + textHeight;
    return SliverGridRegularTileLayout(
      crossAxisCount: count,
      mainAxisStride: tileHeight + runSpacing,
      crossAxisStride: tileWidth + spacing,
      childMainAxisExtent: tileHeight,
      childCrossAxisExtent: tileWidth,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PosterGridDelegate old) =>
      old.maxTileWidth != maxTileWidth ||
      old.textHeight != textHeight ||
      old.spacing != spacing ||
      old.runSpacing != runSpacing;
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.onMore, this.trailing});

  final String title;
  final VoidCallback? onMore;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
          ?trailing,
          if (onMore != null)
            Icon(Icons.chevron_right_rounded, color: context.fgMuted),
        ],
      ),
    );
    if (onMore == null) return row;
    return InkWell(onTap: onMore, child: row);
  }
}

/// Small rating badge: star plus one decimal.
class RatingBadge extends StatelessWidget {
  const RatingBadge(this.rating, {super.key});

  final double rating;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.star_rounded, size: 12, color: AppColors.star),
            const SizedBox(width: 2),
            Text(
              rating.toStringAsFixed(1),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Poster card: 2:3 image, rating badge, title below. One widget for every
/// grid and rail so they all look and scroll the same.
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.imageUrl,
    this.rating,
    this.subtitle,
    this.progress,
    this.width,
    this.onTap,
    this.onLongPress,
    this.badge,
  });

  final String title;
  final String? imageUrl;
  final double? rating;
  final String? subtitle;

  /// 0..1 watch progress drawn as a bar on the poster, or null.
  final double? progress;
  final double? width;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: PosterImage(
        title: title,
        url: imageUrl,
        rating: rating,
        progress: progress,
        badge: badge,
      ),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        poster,
        const SizedBox(height: 7),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: context.fgMuted),
            ),
          ),
      ],
    );
    return SizedBox(
      width: width,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: body,
      ),
    );
  }
}

/// The picture part of a poster: rounded, with rating, badge and progress.
class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.title,
    required this.url,
    this.rating,
    this.progress,
    this.badge,
  });

  final String title;
  final String? url;
  final double? rating;
  final double? progress;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppNetworkImage(
            tmdbSized(url, 'w342'),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _PosterFallback(title: title),
          ),
          if (rating != null && rating! > 0)
            Positioned(top: 7, left: 7, child: RatingBadge(rating!)),
          if (badge != null) Positioned(top: 7, right: 7, child: badge!),
          if (progress != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 3.5,
                backgroundColor: Colors.black54,
              ),
            ),
        ],
      ),
    );
  }
}

/// The one loud button: starts the film.
class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.expand = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool expand;

  /// Looking for the video: a spinner takes the icon's place.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: const BoxDecoration(gradient: AppColors.flame),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.fromLTRB(18, 8, 24, 8),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(5),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onEmber),
                    ),
                  )
                else
                  const Icon(Icons.play_arrow_rounded, color: AppColors.onEmber, size: 28),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.onEmber,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.cardHigh,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.fgMuted, fontSize: 12),
          ),
        ),
      ),
    );
  }
}

/// Horizontal row of items with a fixed item extent, so Flutter lays out
/// only the visible cards.
class MediaRail extends StatelessWidget {
  const MediaRail({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.itemWidth,
    required this.height,
    this.spacing = 12,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final double itemWidth;
  final double height;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: 16 - spacing / 2),
        itemExtent: itemWidth + spacing,
        itemCount: itemCount,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing / 2),
          child: RepaintBoundary(child: itemBuilder(context, index)),
        ),
      ),
    );
  }

  /// Rail height for poster cards of [width] with one or two text lines.
  static double posterHeight(double width, {bool subtitle = false}) =>
      width * 1.5 + 7 + 18 + (subtitle ? 17 : 0) + 4;
}

/// Loading placeholder shaped like a poster rail.
class PosterRailSkeleton extends StatelessWidget {
  const PosterRailSkeleton({super.key, required this.itemWidth});

  final double itemWidth;

  @override
  Widget build(BuildContext context) {
    return MediaRail(
      itemCount: 8,
      itemWidth: itemWidth,
      height: MediaRail.posterHeight(itemWidth),
      itemBuilder: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: itemWidth, height: itemWidth * 1.5),
          const SizedBox(height: 8),
          SkeletonBox(width: itemWidth * 0.7, height: 11, radius: 4),
        ],
      ),
    );
  }
}

/// Centered icon, message and optional action for empty and error states.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: context.fgFaint),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.fgMuted, fontSize: 14, height: 1.35),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Grouped settings card: a header and rounded tiles with dividers.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        tiles.add(Divider(height: 1, indent: 56, color: context.line));
      }
      tiles.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
              child: Text(
                title!,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          Material(
            color: context.card,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Column(children: tiles),
          ),
        ],
      ),
    );
  }
}
