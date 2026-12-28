import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/model/piece.dart';
import '../widgets/common.dart';

/// Edit which pieces are versions of the same song and label each version.
/// Returns true when the library was changed.
Future<bool> showVersionGroupSheet(BuildContext context, String pieceId) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => VersionGroupSheet(pieceId: pieceId),
  );
  return saved == true;
}

class VersionGroupSheet extends StatefulWidget {
  final String pieceId;
  const VersionGroupSheet({super.key, required this.pieceId});

  @override
  State<VersionGroupSheet> createState() => _VersionGroupSheetState();
}

class _VersionGroupSheetState extends State<VersionGroupSheet> {
  late final AppState _app;
  late final TextEditingController _title;
  late final List<Piece> _members;
  late final List<Piece> _others;
  late final Set<String> _selected;
  final Map<String, TextEditingController> _labels = {};
  late final bool _hadGroup;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    final piece = _app.library.byId(widget.pieceId);
    final group = piece == null ? <Piece>[] : _app.library.versionsOf(piece);
    final memberIds = {for (final p in group) p.id};
    _members = [
      ?piece,
      for (final p in group)
        if (p.id != piece?.id) p,
    ];
    _others = [
      for (final p in _app.library.pieces)
        if (!memberIds.contains(p.id)) p,
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    _title = TextEditingController(text: piece?.versionGroupTitle ?? piece?.title ?? '');
    _hadGroup = piece?.versionGroupId != null && group.length > 1;
    _selected = {for (final p in group) p.id};
    if (_selected.isEmpty && piece != null) _selected.add(piece.id);
    var versionNumber = 1;
    for (final p in [..._members, ..._others]) {
      _labels[p.id] = TextEditingController(
        text: p.versionLabel ?? _suggestLabel(p.title, versionNumber++),
      );
    }
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _labels.values) {
      c.dispose();
    }
    super.dispose();
  }

  static String _suggestLabel(String title, int ordinal) {
    final t = title.toLowerCase();
    if (RegExp(r'简单|新手|简化|入门|基础|easy|beginner|simple').hasMatch(t)) return '简单版';
    if (RegExp(r'原版|复杂|进阶|高级|困难|original|advanced|hard').hasMatch(t)) return '原版';
    return '版本 $ordinal';
  }

  bool get _canSave => _selected.isNotEmpty && (_hadGroup || _selected.length >= 2);

  Future<void> _save() async {
    final repo = _app.library;
    final labels = <String, String>{};
    for (final id in _selected) {
      final p = repo.byId(id);
      final typed = _labels[id]?.text.trim() ?? '';
      labels[id] = typed.isEmpty ? (p?.versionLabel ?? p?.title ?? '版本') : typed;
    }
    final current = repo.byId(widget.pieceId);
    await repo.saveVersionGroup(
      groupId: current?.versionGroupId,
      title: _title.text,
      labels: labels,
    );
    if (mounted) Navigator.pop(context, true);
  }

  Widget _memberRow(Piece p) {
    final isCurrent = p.id == widget.pieceId;
    final checked = _selected.contains(p.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isCurrent)
            const Padding(
              padding: EdgeInsets.only(top: 10, right: 4),
              child: Icon(Icons.menu_book_outlined, size: 20),
            )
          else
            Checkbox(
              value: checked,
              onChanged: (v) => setState(() {
                if (v == true) {
                  _selected.add(p.id);
                } else {
                  _selected.remove(p.id);
                }
              }),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      p.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  if (isCurrent)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        '当前',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                ]),
                if (checked)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TextField(
                      controller: _labels[p.id],
                      decoration: const InputDecoration(
                        labelText: '版本名称',
                        hintText: '例如：原版 / 简单版',
                        isDense: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(children: [
                Expanded(child: Text('同一首歌的版本', style: t.titleLarge)),
                IconButton(tooltip: '关闭', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                children: [
                  Text(
                    '把同一首歌的简单版、原版等放在一张卡片里，之后可以一键切换。每个版本的练习进度和设置会分别保留。',
                    style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _title,
                    decoration: const InputDecoration(
                      labelText: '歌曲名',
                      hintText: '显示在曲库卡片上',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SectionTitle('这首歌的版本'),
                  for (final p in _members) _memberRow(p),
                  if (_members.length == 1 && _selected.length == 1)
                    Text(
                      '从下方选择至少一首其他曲目，才能组成同一首歌的多个版本。',
                      style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  const SectionTitle('从曲库添加其他曲目'),
                  if (_others.isEmpty)
                    Text(
                      '曲库中还没有其他曲目。先把同类乐谱导入曲库，再回来合并。',
                      style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    )
                  else
                    for (final p in _others) ...[
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _selected.contains(p.id),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _selected.add(p.id);
                          } else {
                            _selected.remove(p.id);
                          }
                        }),
                        title: Text(p.title),
                        subtitle: Text(
                          p.versionGroupId != null
                              ? '目前属于另一首歌的版本组；保存后会移到这里'
                              : '导入于 ${formatDate(p.importedAt)}',
                        ),
                      ),
                      if (_selected.contains(p.id))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 0, 12),
                          child: TextField(
                            controller: _labels[p.id],
                            decoration: const InputDecoration(
                              labelText: '版本名称',
                              hintText: '例如：原版 / 简单版',
                              isDense: true,
                            ),
                          ),
                        ),
                    ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Row(children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _canSave ? _save : null,
                    icon: const Icon(Icons.check),
                    label: const Text('保存'),
                  ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
