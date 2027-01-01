import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_x.dart';

/// Icon over a short label; the row under the play button.
class DetailsAction extends StatelessWidget {
  const DetailsAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Set when the action is on.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 26, color: color ?? context.fg),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color ?? context.fgMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Facts on one line: rating, kind, year, length.
class DetailsFacts extends StatelessWidget {
  const DetailsFacts({super.key, this.rating, required this.facts});

  final double? rating;
  final List<String> facts;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: context.fgMuted);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          if (rating != null && rating! > 0) ...[
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Icon(Icons.star_rounded, size: 18, color: AppColors.star),
            ),
            TextSpan(
              text: ' ${rating!.toStringAsFixed(1)}',
              style: TextStyle(color: context.fg, fontWeight: FontWeight.w800),
            ),
            const TextSpan(text: '   '),
          ],
          TextSpan(text: facts.join('  ·  ')),
        ],
      ),
    );
  }
}

/// Watched part of a title, with the time on the right.
class DetailsProgress extends StatelessWidget {
  const DetailsProgress({super.key, required this.value, required this.label, this.done = false});

  final double value;
  final String label;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final color = done ? AppColors.good : context.cs.primary;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 4,
              color: color,
              backgroundColor: context.line,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: done ? color : context.fgMuted,
          ),
        ),
      ],
    );
  }
}

/// Text tabs with a line under the open one.
class DetailsTabs extends StatelessWidget {
  const DetailsTabs({super.key, required this.labels, required this.index, required this.onSelect});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Semantics(
                selected: i == index,
                button: true,
                child: InkWell(
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.only(right: 24),
                    padding: const EdgeInsets.fromLTRB(0, 12, 0, 11),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 3,
                          color: i == index ? context.cs.primary : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: i == index ? context.fg : context.fgMuted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
