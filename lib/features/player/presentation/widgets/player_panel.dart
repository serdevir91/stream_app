import 'package:flutter/material.dart';

/// Dark sheet drawn inside the player: on the right in landscape, at the
/// bottom in portrait, so the picture stays visible while choosing.
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.title,
    required this.children,
    this.onBack,
    this.footer,
  });

  final String title;
  final List<Widget> children;
  final VoidCallback? onBack;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height;
    return Align(
      alignment: wide ? Alignment.centerRight : Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: wide ? 360 : 520,
              maxHeight: wide ? size.height : size.height * 0.62,
            ),
            child: Material(
              color: const Color(0xF51A1C22),
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(onBack == null ? 18 : 6, 8, 12, 6),
                    child: Row(
                      children: [
                        if (onBack != null)
                          IconButton(
                            onPressed: onBack,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 10),
                      children: children,
                    ),
                  ),
                  ?footer,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of a [PlayerPanel].
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.label,
    this.detail,
    this.value,
    this.icon,
    this.selected,
    this.onTap,
    this.trailing,
  });

  final String label;
  final String? detail;
  final String? value;
  final IconData? icon;

  /// Null for a plain row, otherwise a check mark is shown or kept free.
  final bool? selected;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(
            children: [
              if (selected != null)
                SizedBox(
                  width: 28,
                  child: selected!
                      ? Icon(Icons.check_rounded, size: 20, color: accent)
                      : null,
                ),
              if (icon != null)
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Icon(icon, size: 21, color: Colors.white70),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        height: 1.25,
                        fontWeight: selected == true ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    if (detail != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          detail!,
                          style: const TextStyle(color: Colors.white60, fontSize: 12.5, height: 1.3),
                        ),
                      ),
                  ],
                ),
              ),
              if (value != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 13.5),
                  ),
                ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class PanelHeading extends StatelessWidget {
  const PanelHeading(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      );
}
