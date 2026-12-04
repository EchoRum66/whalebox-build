import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import 'tavern_card_codec.dart';
import '../../widgets/native_entry_button.dart';
import 'chat/tavern_chat_page.dart';
import 'tavern_editor_page.dart';
import 'tavern_models.dart';
import 'tavern_store.dart';
import 'tavern_world_book_page.dart';
import 'widgets/tavern_card_tile.dart';

/// 酒馆首页：角色卡网格 + 导入 / 新建 / 世界书入口。
class TavernPage extends ConsumerStatefulWidget {
  const TavernPage({super.key});

  @override
  ConsumerState<TavernPage> createState() => _TavernPageState();
}

class _TavernPageState extends ConsumerState<TavernPage> {
  bool _busy = false;

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openEditor([TavernCard? card]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TavernEditorPage(card: card),
      ),
    );
  }

  /// 进对话页。这是点卡片的主路径。
  void _openChat(TavernCard card) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TavernChatPage(card: card),
      ),
    );
  }

  Future<void> _importCard() async {
    final picked = await pickCardFileBytes();
    if (picked == null) {
      _snack('没有读到文件');
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      final card = await ref
          .read(tavernCardsProvider.notifier)
          .importBytes(picked.bytes, fileName: picked.name);
      _snack('已导入「${card.displayName}」');
    } on TavernStorageException catch (error) {
      _snack(error.message);
    } on Object catch (error) {
      _snack('导入失败：$error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _pickCardForWorldBook(List<TavernCard> cards) async {
    if (cards.isEmpty) {
      _snack('先新建一张角色卡，世界书要挂在角色卡上');
      return;
    }
    final selected = await showDialog<TavernCard>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('为哪张卡编辑世界书？'),
        children: <Widget>[
          for (final card in cards)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(card),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        card.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${card.worldBook?.entries.length ?? 0} 条',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<WorldBook>(
        builder: (context) => TavernWorldBookPage(
          initial: selected.worldBook,
          owner: selected,
        ),
      ),
    );
  }

  Future<void> _showCardActions(TavernCard card) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              title: Text(
                card.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline_outlined),
              title: const Text('开始对话'),
              onTap: () => Navigator.of(context).pop('chat'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑角色'),
              onTap: () => Navigator.of(context).pop('edit'),
            ),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('编辑世界书'),
              onTap: () => Navigator.of(context).pop('worldbook'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('删除'),
              onTap: () => Navigator.of(context).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) {
      return;
    }
    switch (action) {
      case 'chat':
        _openChat(card);
        break;
      case 'edit':
        _openEditor(card);
        break;
      case 'worldbook':
        await Navigator.of(context).push(
          MaterialPageRoute<WorldBook>(
            builder: (context) => TavernWorldBookPage(
              initial: card.worldBook,
              owner: card,
            ),
          ),
        );
        break;
      case 'delete':
        await _confirmDelete(card);
        break;
    }
  }

  Future<void> _confirmDelete(TavernCard card) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除角色卡'),
        content: Text('确定删除「${card.displayName}」？本机缓存的头像也会一起删除。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      await ref.read(tavernCardsProvider.notifier).delete(card.id);
      _snack('已删除「${card.displayName}」');
    } on TavernStorageException catch (error) {
      _snack(error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardsAsync = ref.watch(tavernCardsProvider);
    return Scaffold(
      // 酒馆属于「原生功能」：左上角挂与网页同款的入口按钮，点一下回网页。
      // 不做左下角悬浮按钮。
      appBar: AppBar(
        leading: WhaleEntryButton(
          onTap: () => Navigator.of(context).popUntil((route) => route.isFirst),
        ),
        title: const Text('酒馆'),
        actions: <Widget>[
          IconButton(
            onPressed: () => ref.read(tavernCardsProvider.notifier).reload(),
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              switch (value) {
                case 'import':
                  _importCard();
                case 'new':
                  _openEditor();
                case 'worldbook':
                  _pickCardForWorldBook(cardsAsync.value ?? const <TavernCard>[]);
              }
            },
            itemBuilder: (context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'import',
                child: ListTile(
                  leading: Icon(Icons.file_download_outlined),
                  title: Text('导入卡'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem<String>(
                value: 'new',
                child: ListTile(
                  leading: Icon(Icons.add),
                  title: Text('新建卡'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem<String>(
                value: 'worldbook',
                child: ListTile(
                  leading: Icon(Icons.menu_book_outlined),
                  title: Text('世界书'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: Stack(
        children: <Widget>[
          cardsAsync.when(
            data: (cards) => cards.isEmpty
                ? _emptyState(context)
                : _grid(context, cards),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stackTrace) => _errorState(context, error),
          ),
          if (_busy)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context, List<TavernCard> cards) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount =
            (constraints.maxWidth / 190).floor().clamp(1, 6);
        return RefreshIndicator(
          onRefresh: () => ref.read(tavernCardsProvider.notifier).reload(),
          child: GridView.builder(
            // 底部留出 110 给左下角「回网页」入口。
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 110),
            physics: const AlwaysScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            itemCount: cards.length,
            itemBuilder: (context, index) {
              final card = cards[index];
              return TavernCardTile(
                card: card,
                // 点卡片直接进对话（最常用的动作），编辑放长按菜单里。
                onTap: () => _openChat(card),
                onLongPress: () => _showCardActions(card),
              );
            },
          ),
        );
      },
    );
  }

  Widget _emptyState(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.local_bar_outlined, size: 56, color: colors.outline),
            const SizedBox(height: 16),
            Text(
              '酒馆还空着',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '导入一张 PNG / JSON 角色卡，或者从头捏一个角色。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add),
              label: const Text('新建角色'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorState(BuildContext context, Object error) {
    final theme = Theme.of(context);
    final message =
        error is TavernStorageException ? error.message : '$error';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.error_outline,
              size: 48,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => ref.read(tavernCardsProvider.notifier).reload(),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 导入按钮外部也可复用：直接把字节喂给列表。
Future<TavernCard?> importCardBytes(
  WidgetRef ref,
  Uint8List bytes, {
  String? fileName,
}) async {
  return ref
      .read(tavernCardsProvider.notifier)
      .importBytes(bytes, fileName: fileName);
}

/// 导出 PNG 卡时套用的默认尺寸。
const int kTavernCardPngWidth = 512;
const int kTavernCardPngHeight = 768;

/// 便捷：生成 PNG 卡字节（供外部入口复用）。
Uint8List buildPngCardBytes(TavernCard card, {Uint8List? avatarBytes}) {
  return TavernCardCodec.buildPng(
    card,
    avatarBytes: avatarBytes,
    width: kTavernCardPngWidth,
    height: kTavernCardPngHeight,
  );
}
