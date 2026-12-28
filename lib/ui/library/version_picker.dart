import 'package:flutter/material.dart';

import '../../core/model/piece.dart';

/// Choose which version of the same song to open or practise.
Future<String?> showVersionPicker(
  BuildContext context, {
  required List<Piece> versions,
  required String currentId,
}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('选择版本', style: Theme.of(c).textTheme.titleLarge),
            ),
            for (final p in versions)
              Builder(builder: (c) {
                final selected = p.id == currentId;
                final label = p.versionLabel?.trim();
                final title = label == null || label.isEmpty ? p.title : label;
                final details = [
                  if (p.title != title) p.title,
                  '已练 ${(p.progress * 100).round()}%',
                ].join(' · ');
                return ListTile(
                  selected: selected,
                  leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                  title: Text(title),
                  subtitle: Text(details),
                  onTap: () => Navigator.pop(c, p.id),
                );
              }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}
