import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import 'tavern_models.dart';
import 'tavern_store.dart';

/// 世界书编辑页：条目增删改、启停、插入顺序（拖拽 + 数字）。
///
/// [owner] 非空时保存会直接写回该角色卡；为空时把结果通过 `Navigator.pop`
/// 返回给调用方（角色卡编辑器用它接收草稿）。
class TavernWorldBookPage extends ConsumerStatefulWidget {
  const TavernWorldBookPage({super.key, this.initial, this.owner});

  final WorldBook? initial;
  final TavernCard? owner;

  @override
  ConsumerState<TavernWorldBookPage> createState() =>
      _TavernWorldBookPageState();
}

class _TavernWorldBookPageState extends ConsumerState<TavernWorldBookPage> {
  late final TextEditingController _nameController;
  final List<_EntryDraft> _drafts = <_EntryDraft>[];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final book = widget.initial;
    _nameController = TextEditingController(text: book?.name ?? '');
    if (book != null) {
      for (final entry in book.entries) {
        _drafts.add(_EntryDraft(entry));
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _addEntry() {
    setState(() {
      _drafts.add(
        _EntryDraft(WorldEntry(insertionOrder: 100.0 + _drafts.length)),
      );
    });
  }

  void _removeEntry(int index) {
    final draft = _drafts.removeAt(index);
    draft.dispose();
    setState(() {});
  }

  void _reorder(int oldIndex, int newIndex) {
    // onReorderItem 的 newIndex 已经按「先移除再插入」调整过。
    setState(() {
      final draft = _drafts.removeAt(oldIndex);
      _drafts.insert(newIndex.clamp(0, _drafts.length), draft);
    });
  }

  WorldBook _collect() {
    return WorldBook(
      name: _nameController.text.trim(),
      entries: _drafts.map((draft) => draft.toEntry()).toList(),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final book = _collect();
    final owner = widget.owner;
    try {
      if (owner != null) {
        await ref
            .read(tavernCardsProvider.notifier)
            .updateCard(owner.copyWith(worldBook: book));
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('世界书已保存到角色卡')),
        );
        Navigator.of(context).pop(book);
      } else {
        Navigator.of(context).pop(book);
      }
    } on TavernStorageException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.owner == null ? '世界书' : '世界书 · ${widget.owner!.displayName}'),
        actions: <Widget>[
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中' : '保存'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: '世界书名称',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '共 ${_drafts.length} 条条目，长按拖动可调整顺序',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _addEntry,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加条目'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _drafts.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.menu_book_outlined,
                          size: 44,
                          color: colors.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '还没有条目。世界书会在对话中按关键词插入设定。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    itemCount: _drafts.length,
                    onReorderItem: _reorder,
                    itemBuilder: (context, index) {
                      final draft = _drafts[index];
                      return _EntryCard(
                        key: ObjectKey(draft),
                        draft: draft,
                        index: index,
                        onDelete: () => _removeEntry(index),
                        onChanged: () => setState(() {}),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    super.key,
    required this.draft,
    required this.index,
    required this.onDelete,
    required this.onChanged,
  });

  final _EntryDraft draft;
  final int index;
  final VoidCallback onDelete;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '条目 ${index + 1}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.primary,
                  ),
                ),
                const Spacer(),
                Text(
                  draft.enabled ? '启用' : '停用',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Switch(
                  value: draft.enabled,
                  onChanged: (value) {
                    draft.enabled = value;
                    onChanged();
                  },
                ),
                IconButton(
                  onPressed: onDelete,
                  tooltip: '删除条目',
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            TextField(
              controller: draft.keys,
              decoration: const InputDecoration(
                labelText: '关键词（英文逗号分隔）',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: draft.secondaryKeys,
              decoration: const InputDecoration(
                labelText: '次要关键词（可选）',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: draft.content,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: '条目内容',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: draft.order,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '插入顺序',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '数字越小越靠前',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryDraft {
  _EntryDraft(WorldEntry entry)
      : enabled = entry.enabled,
        keys = TextEditingController(text: entry.keys.join(', ')),
        secondaryKeys =
            TextEditingController(text: entry.secondaryKeys.join(', ')),
        content = TextEditingController(text: entry.content),
        order = TextEditingController(
          text: entry.insertionOrder == entry.insertionOrder.roundToDouble()
              ? entry.insertionOrder.toInt().toString()
              : entry.insertionOrder.toString(),
        );

  final TextEditingController keys;
  final TextEditingController secondaryKeys;
  final TextEditingController content;
  final TextEditingController order;
  bool enabled;

  WorldEntry toEntry() {
    final parsedOrder = double.tryParse(order.text.trim());
    return WorldEntry(
      keys: _split(keys.text),
      secondaryKeys: _split(secondaryKeys.text),
      content: content.text,
      enabled: enabled,
      insertionOrder: parsedOrder ?? 100,
    );
  }

  static List<String> _split(String raw) {
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,，]'))) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        out.add(trimmed);
      }
    }
    return out;
  }

  void dispose() {
    keys.dispose();
    secondaryKeys.dispose();
    content.dispose();
    order.dispose();
  }
}
