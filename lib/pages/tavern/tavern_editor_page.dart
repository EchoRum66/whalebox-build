import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'tavern_card_codec.dart';
import 'tavern_models.dart';
import 'tavern_png.dart';
import 'tavern_store.dart';
import 'tavern_world_book_page.dart';

/// 用系统文件选择器挑一张角色卡，返回原始字节与文件名。
///
/// 读取失败（无插件、取消、权限）统一返回 null，由调用方提示。
Future<({Uint8List bytes, String? name})?> pickCardFileBytes() async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>['png', 'json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    var bytes = picked.bytes;
    final path = picked.path;
    if (bytes == null && path != null) {
      bytes = await File(path).readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) {
      return null;
    }
    return (bytes: bytes, name: picked.name);
  } on Object {
    return null;
  }
}

/// 用系统选择器挑一张头像图片。
Future<Uint8List?> pickAvatarBytes() async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    if (picked.bytes != null && picked.bytes!.isNotEmpty) {
      return picked.bytes;
    }
    final path = picked.path;
    if (path == null) {
      return null;
    }
    return await File(path).readAsBytes();
  } on Object {
    return null;
  }
}

/// 角色卡编辑器：五个分区（基本 / 人设 / 开场 / 世界书 / 高级）。
class TavernEditorPage extends ConsumerStatefulWidget {
  const TavernEditorPage({super.key, this.card});

  final TavernCard? card;

  @override
  ConsumerState<TavernEditorPage> createState() => _TavernEditorPageState();
}

class _TavernEditorPageState extends ConsumerState<TavernEditorPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  late final TextEditingController _name;
  late final TextEditingController _creator;
  late final TextEditingController _version;
  late final TextEditingController _tags;
  late final TextEditingController _description;
  late final TextEditingController _personality;
  late final TextEditingController _scenario;
  late final TextEditingController _firstMessage;
  late final TextEditingController _alternateGreetings;
  late final TextEditingController _messageExample;
  late final TextEditingController _creatorNotes;
  late final TextEditingController _systemPrompt;
  late final TextEditingController _postHistory;

  TavernCard? _savedCard;
  WorldBook? _worldBook;
  Uint8List? _avatarBytes;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _name = TextEditingController();
    _creator = TextEditingController();
    _version = TextEditingController();
    _tags = TextEditingController();
    _description = TextEditingController();
    _personality = TextEditingController();
    _scenario = TextEditingController();
    _firstMessage = TextEditingController();
    _alternateGreetings = TextEditingController();
    _messageExample = TextEditingController();
    _creatorNotes = TextEditingController();
    _systemPrompt = TextEditingController();
    _postHistory = TextEditingController();
    _fillFrom(widget.card);
  }

  @override
  void dispose() {
    _tabController.dispose();
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  List<TextEditingController> get _controllers => <TextEditingController>[
        _name,
        _creator,
        _version,
        _tags,
        _description,
        _personality,
        _scenario,
        _firstMessage,
        _alternateGreetings,
        _messageExample,
        _creatorNotes,
        _systemPrompt,
        _postHistory,
      ];

  void _fillFrom(TavernCard? card) {
    if (card == null) {
      return;
    }
    _savedCard = card;
    _name.text = card.name;
    _creator.text = card.creator;
    _version.text = card.characterVersion;
    _tags.text = card.tags.join(', ');
    _description.text = card.description;
    _personality.text = card.personality;
    _scenario.text = card.scenario;
    _firstMessage.text = card.firstMessage;
    _alternateGreetings.text = card.alternateGreetings.join('\n---\n');
    _messageExample.text = card.messageExample;
    _creatorNotes.text = card.creatorNotes;
    _systemPrompt.text = card.systemPrompt;
    _postHistory.text = card.postHistoryInstructions;
    _worldBook = card.worldBook;
  }

  List<String> _splitByComma(String raw) {
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,，]'))) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        out.add(trimmed);
      }
    }
    return out;
  }

  List<String> _splitGreetings(String raw) {
    final out = <String>[];
    for (final part in raw.split(RegExp(r'\n---+\n'))) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        out.add(trimmed);
      }
    }
    return out;
  }

  TavernCard _composeCard() {
    final base = _savedCard ??
        TavernCard(
          createdAt: DateTime.now().millisecondsSinceEpoch,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
    return base.copyWith(
      name: _name.text.trim(),
      creator: _creator.text.trim(),
      characterVersion: _version.text.trim(),
      tags: _splitByComma(_tags.text),
      description: _description.text.trim(),
      personality: _personality.text.trim(),
      scenario: _scenario.text.trim(),
      firstMessage: _firstMessage.text.trim(),
      alternateGreetings: _splitGreetings(_alternateGreetings.text),
      messageExample: _messageExample.text.trim(),
      creatorNotes: _creatorNotes.text.trim(),
      systemPrompt: _systemPrompt.text.trim(),
      postHistoryInstructions: _postHistory.text.trim(),
      worldBook: _worldBook,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    // 必须把 SnackBar 抬到底部工具栏**上方**。
    //
    // 踩过的坑：主题里 SnackBar 是 floating，它会浮在 Scaffold 底部，
    // 而这个页面的工具栏（保存 / 导出 JSON / 导出 PNG / 分享）就贴在那儿。
    // 结果「世界书已更新到编辑器」这条提示正好盖住「保存」按钮，用户
    // 在提示消失前点的每一次保存/导出都被 SnackBar 吃掉——表现为按钮
    // 完全没反应、`_busy` 也不变。这种「点了没反应」极难从现象反推，
    // 所以这里显式留出工具栏的高度。
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 132),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<TavernCard?> _persist() async {
    setState(() => _busy = true);
    try {
      final draft = _composeCard();
      final saved = await ref
          .read(tavernCardsProvider.notifier)
          .create(draft, avatarBytes: _avatarBytes);
      _avatarBytes = null;
      _savedCard = saved;
      return saved;
    } on TavernStorageException catch (error) {
      _showMessage(error.message);
      return null;
    } on Object catch (error) {
      _showMessage('保存失败：$error');
      return null;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _onSave() async {
    final saved = await _persist();
    if (saved == null) {
      return;
    }
    _showMessage('已保存「${saved.displayName}」');
  }

  Future<void> _onExportJson() async {
    final card = await _persist();
    if (card == null) {
      return;
    }
    try {
      final dir = await getTemporaryDirectory();
      final name = TavernCardCodec.suggestedFileName(card, extension: 'json');
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(
        TavernCardCodec.encodeJsonBytes(card),
        flush: true,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path, mimeType: 'application/json')],
          text: '角色卡：${card.displayName}（JSON）',
          subject: card.displayName,
        ),
      );
    } on Object catch (error) {
      _showMessage('导出 JSON 失败：$error');
    }
  }

  /// 组装 PNG 卡字节；头像不是 PNG 时退回渐变底图。
  Future<Uint8List?> _buildPngBytes(TavernCard card) async {
    Uint8List? avatar = _avatarBytes;
    avatar ??= await ref.read(tavernStoreProvider).readAvatar(card.avatarPath);
    final usable = avatar != null && isPngBytes(avatar) ? avatar : null;
    return TavernCardCodec.buildPng(card, avatarBytes: usable);
  }

  Future<void> _onExportPng({bool share = false}) async {
    final card = await _persist();
    if (card == null) {
      return;
    }
    try {
      final bytes = await _buildPngBytes(card);
      if (bytes == null) {
        _showMessage('生成 PNG 卡失败：没有可用的图像数据');
        return;
      }
      final dir = await getTemporaryDirectory();
      final name = TavernCardCodec.suggestedFileName(card, extension: 'png');
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path, mimeType: 'image/png')],
          text: share ? '分享角色卡：${card.displayName}' : '导出角色卡：${card.displayName}',
          subject: card.displayName,
        ),
      );
    } on Object catch (error) {
      _showMessage('导出 PNG 卡失败：$error');
    }
  }

  Future<void> _onImportIntoEditor() async {
    final picked = await pickCardFileBytes();
    if (picked == null) {
      _showMessage('没有读到文件');
      return;
    }
    final card = TavernCardCodec.decodeAny(
      picked.bytes,
      fileName: picked.name,
    );
    if (card == null) {
      _showMessage('无法识别：不是标准 JSON，也没有 PNG 卡数据');
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _avatarBytes = isPngBytes(picked.bytes) ? picked.bytes : null;
      _fillFrom(card.copyWith(id: '', avatarPath: null));
    });
    _showMessage('已载入「${card.displayName}」，保存后入库');
  }

  Future<void> _onPickAvatar() async {
    final bytes = await pickAvatarBytes();
    if (bytes == null) {
      _showMessage('没有选到头像');
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _avatarBytes = bytes);
    _showMessage(isPngBytes(bytes) ? '头像已选择' : '头像已选择（非 PNG，导出卡片时会用渐变底图）');
  }

  Future<void> _openWorldBook() async {
    final current = _worldBook;
    final result = await Navigator.of(context).push<WorldBook>(
      MaterialPageRoute<WorldBook>(
        builder: (context) => TavernWorldBookPage(initial: current),
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    setState(() => _worldBook = result);
    _showMessage('世界书已更新到编辑器，保存角色卡后生效');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final card = _savedCard;
    return Scaffold(
      appBar: AppBar(
        title: Text(card == null ? '新建角色' : '编辑角色'),
        actions: <Widget>[
          IconButton(
            onPressed: _busy ? null : _onImportIntoEditor,
            tooltip: '导入卡片',
            icon: const Icon(Icons.file_open_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          onTap: (index) => setState(() {}),
          tabs: const <Widget>[
            Tab(text: '基本'),
            Tab(text: '人设'),
            Tab(text: '开场'),
            Tab(text: '世界书'),
            Tab(text: '高级'),
          ],
        ),
      ),
      // 工具栏刻意放在 body 里，而不是 Scaffold.bottomNavigationBar。
      //
      // 踩过的坑：放在 bottomNavigationBar、外面再套一层 SafeArea 时，
      // 按钮看得到、点不到——AppBar 的导入按钮能弹出文件选择器，底部这四个
      // 按钮却完全不响应（点下去 `_busy` 都不变，说明事件根本没到达）。
      // 挪进 body 的 Column 之后，hit test 由 body 负责，问题消失。
      body: Column(
        children: <Widget>[
          Expanded(
            child: IndexedStack(
              index: _tabController.index,
              children: <Widget>[
                _basicTab(theme, colors),
                _personaTab(),
                _openingTab(),
                _worldBookTab(theme, colors),
                _advancedTab(theme, colors),
              ],
            ),
          ),
          _bottomToolbar(colors),
        ],
      ),
    );
  }

  /// 底部工具栏（保存 / 导出 JSON / 导出 PNG / 分享）。
  Widget _bottomToolbar(ColorScheme colors) {
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Container(
        // 撑满宽度：不加这个，Material 只包住 Wrap 的内容宽度，
        // 底栏会变成屏幕中间一块悬浮的色块。
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.outlineVariant, width: 0.6),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: _busy ? null : _onSave,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(_busy ? '保存中' : '保存'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _onExportJson,
                  icon: const Icon(Icons.data_object, size: 18),
                  label: const Text('导出 JSON'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _onExportPng,
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: const Text('导出 PNG 卡'),
                ),
                IconButton(
                  onPressed: _busy ? null : () => _onExportPng(share: true),
                  tooltip: '分享 PNG 卡',
                  icon: const Icon(Icons.share_outlined),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _basicTab(ThemeData theme, ColorScheme colors) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildAvatarPicker(theme, colors),
        const SizedBox(height: 16),
        _field('角色名', _name, hint: '会显示在卡片和对话里'),
        const SizedBox(height: 12),
        _field('作者', _creator),
        const SizedBox(height: 12),
        _field('版本', _version, hint: '例如 1.0'),
        const SizedBox(height: 12),
        _field('标签', _tags, hint: '英文逗号分隔，例如 奇幻, 冒险'),
      ],
    );
  }

  Widget _personaTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _field(
          '简介',
          _description,
          minLines: 5,
          maxLines: 12,
          hint: '卡片的对外描述，也会作为背景提供给模型',
        ),
        const SizedBox(height: 12),
        _field('性格', _personality, minLines: 3, maxLines: 8),
        const SizedBox(height: 12),
        _field('场景', _scenario, minLines: 3, maxLines: 8),
      ],
    );
  }

  Widget _openingTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _field('开场白', _firstMessage, minLines: 6, maxLines: 14),
        const SizedBox(height: 12),
        _field(
          '备选开场白',
          _alternateGreetings,
          minLines: 5,
          maxLines: 14,
          hint: '多条之间用单独一行 --- 分隔',
        ),
        const SizedBox(height: 12),
        _field(
          '对话示例',
          _messageExample,
          minLines: 5,
          maxLines: 14,
          hint: '用 {{char}} / {{user}} 占位',
        ),
      ],
    );
  }

  Widget _worldBookTab(ThemeData theme, ColorScheme colors) {
    final book = _worldBook;
    final count = book?.entries.length ?? 0;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  book == null || book.name.isEmpty ? '尚未绑定世界书' : book.name,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  count == 0 ? '还没有条目，去添加一些设定吧' : '共 $count 条条目',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: _openWorldBook,
                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                  label: Text(count == 0 ? '新建世界书' : '编辑世界书'),
                ),
                if (book != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () {
                        setState(() => _worldBook = null);
                        _showMessage('已解绑世界书，保存后生效');
                      },
                      child: const Text('解除绑定'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _advancedTab(ThemeData theme, ColorScheme colors) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _field('作者备注', _creatorNotes, minLines: 3, maxLines: 8),
        const SizedBox(height: 12),
        _field(
          '系统提示词',
          _systemPrompt,
          minLines: 4,
          maxLines: 10,
          hint: '留空则使用模型默认系统提示',
        ),
        const SizedBox(height: 12),
        _field(
          '历史后指令',
          _postHistory,
          minLines: 3,
          maxLines: 8,
          hint: '插入在对话历史之后',
        ),
        const SizedBox(height: 16),
        Text(
          cardIdentifierHint(_savedCard),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildAvatarPicker(ThemeData theme, ColorScheme colors) {
    final bytes = _avatarBytes;
    final path = _savedCard?.avatarPath;
    Widget preview;
    if (bytes != null) {
      preview = Image.memory(
        bytes,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) =>
            const Icon(Icons.broken_image_outlined),
      );
    } else if (path != null && File(path).existsSync()) {
      preview = Image.file(
        File(path),
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) =>
            const Icon(Icons.broken_image_outlined),
      );
    } else {
      preview = Icon(
        Icons.person_outline,
        size: 32,
        color: colors.onSurfaceVariant,
      );
    }
    return Row(
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 72,
            height: 72,
            color: colors.surfaceContainerHighest,
            child: preview,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('头像', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                '建议使用 PNG，导出 PNG 卡时会直接作为底图',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              OutlinedButton(
                onPressed: _onPickAvatar,
                child: const Text('选择图片'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    int minLines = 1,
    int maxLines = 1,
    String? hint,
  }) {
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        alignLabelWithHint: minLines > 1,
        border: const OutlineInputBorder(),
      ),
    );
  }
}

/// 高级分区底部的一行元信息。
String cardIdentifierHint(TavernCard? card) {
  if (card == null) {
    return '尚未保存。保存后会写入本地库，并获得一个卡片 ID。';
  }
  return '卡片 ID：${card.id}\n最后更新：${_formatTime(card.updatedAt)}';
}

String _formatTime(int millis) {
  if (millis <= 0) {
    return '未知';
  }
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}


