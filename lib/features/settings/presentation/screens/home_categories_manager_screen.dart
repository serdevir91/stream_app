import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/theme_x.dart';

import '../../../../core/i18n/app_text.dart';
import '../../../../core/settings/app_settings.dart';
import '../../../../core/settings/app_settings_provider.dart';

class HomeCategoriesManagerScreen extends ConsumerWidget {
  const HomeCategoriesManagerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final text = ref.watch(appTextProvider);
    final activeCategories = settings.homeCategories;

    // Find all categories that are not currently active
    final availableCategories = defaultHomeCategories
        .where((cat) => !activeCategories.contains(cat))
        .toList();

    Future<void> updateCategories(List<String> nextCategories) async {
      final updatedSettings = settings.copyWith(homeCategories: nextCategories);
      await ref.read(appSettingsProvider.notifier).saveSettings(updatedSettings);
    }

    void onReorder(int oldIndex, int newIndex) {
      if (newIndex > oldIndex) {
        newIndex -= 1;
      }
      final updated = List<String>.from(activeCategories);
      final item = updated.removeAt(oldIndex);
      updated.insert(newIndex, item);
      updateCategories(updated);
    }

    void removeCategory(String category) {
      final updated = List<String>.from(activeCategories)..remove(category);
      updateCategories(updated);
    }

    void addCategory(String category) {
      final updated = List<String>.from(activeCategories)..add(category);
      updateCategories(updated);
    }

    Widget heading(String title, [String? note]) => SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                if (note != null) ...[
                  const SizedBox(height: 2),
                  Text(note, style: TextStyle(fontSize: 13, color: context.fgMuted)),
                ],
              ],
            ),
          ),
        );

    Widget row(String cat, {Key? key, Widget? leading, required Widget trailing}) => Padding(
          key: key,
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: context.card,
            borderRadius: BorderRadius.circular(16),
            child: ListTile(
              contentPadding: const EdgeInsets.only(left: 16, right: 6),
              leading: leading,
              title: Text(text.t(cat), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              trailing: trailing,
            ),
          ),
        );

    Widget note(String message) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted)),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(text.t('homepage_categories'))),
      body: CustomScrollView(
        slivers: [
          heading(text.t('active_categories'), text.t('drag_to_reorder')),
          if (activeCategories.isEmpty)
            note(text.t('no_active_categories'))
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverReorderableList(
                itemCount: activeCategories.length,
                // ignore: deprecated_member_use
                onReorder: onReorder,
                itemBuilder: (context, index) {
                  final cat = activeCategories[index];
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey(cat),
                    index: index,
                    child: row(
                      cat,
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: Icon(Icons.drag_indicator, color: context.fgFaint),
                      ),
                      trailing: IconButton(
                        tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                        icon: Icon(Icons.remove_circle_outline, color: context.fgMuted),
                        onPressed: () => removeCategory(cat),
                      ),
                    ),
                  );
                },
              ),
            ),
          heading(text.t('available_categories')),
          if (availableCategories.isEmpty)
            note(text.t('all_categories_active'))
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              sliver: SliverList.builder(
                itemCount: availableCategories.length,
                itemBuilder: (context, index) {
                  final cat = availableCategories[index];
                  return row(
                    cat,
                    trailing: IconButton(
                      tooltip: text.t('add'),
                      icon: Icon(Icons.add_circle, color: context.cs.primary),
                      onPressed: () => addCategory(cat),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
