import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../state/app_controller.dart';
import '../state/chats_state.dart';
import '../theme.dart';
import '../ui/widgets.dart';
import 'chat_screen.dart';
import 'profile_screen.dart';

/// Список чатов: аватарка-буква, название, подпись (имя собеседника или
/// число участников), счётчик непрочитанного. Данные — из [ChatsState]:
/// сервер, а при его недоступности — локальный кэш.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // Список уже мог начать грузиться в контроллере; load() идемпотентен.
    c.chats.load(force: true).catchError((_) {});
  }

  Future<void> _refresh() async {
    try {
      await c.chats.load(force: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _newChat() async {
    final created = await showModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Palette.elevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _NewChatSheet(controller: c),
    );
    if (!mounted || created == null) return;
    c.chats.upsert(created);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(controller: c, chatId: created.id),
      ),
    );
    // Возвращаясь из чата, список мог поменяться (прочитано, новое сообщение).
    c.chats.load(force: true).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: c.chats,
          builder: (context, _) {
            final total = c.chats.totalUnread;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Чаты'),
                if (total > 0) ...[
                  const SizedBox(width: 10),
                  _UnreadBadge(total),
                ],
              ],
            );
          },
        ),
        actions: [
          IconButton(
            tooltip: 'Профиль',
            icon: const Icon(Icons.person_outline),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ProfileScreen(controller: c),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Новый чат',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: _newChat,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: c.chats,
        builder: (context, _) {
          final chats = c.chats;
          return RefreshIndicator(
            onRefresh: _refresh,
            color: Palette.accent,
            backgroundColor: Palette.elevated,
            child: _buildBody(context, chats),
          );
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, ChatsState chats) {
    final items = chats.items;
    final children = <Widget>[];

    if (chats.offlineFromCache) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              const OfflineBadge(),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Показаны сохранённые чаты. Обновим, когда появится связь.',
                  style: mutedStyle(context),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (chats.error != null && items.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            chats.error!,
            style: const TextStyle(color: Palette.error, fontSize: 13),
          ),
        ),
      );
    }

    if (chats.loading && items.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (items.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          child: Column(
            children: [
              const Icon(Icons.forum_outlined, size: 48, color: Palette.muted),
              const SizedBox(height: 12),
              const Text('Пока ни одного чата.'),
              const SizedBox(height: 4),
              Text(
                'Создайте диалог по имени пользователя или соберите группу.',
                textAlign: TextAlign.center,
                style: mutedStyle(context),
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: _newChat,
                icon: const Icon(Icons.add),
                label: const Text('Новый чат'),
              ),
            ],
          ),
        ),
      );
    } else {
      children.addAll(
        items.map((chat) {
          final unread = chat.unread;
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Material(
              color: Palette.elevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Palette.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                leading: LetterAvatar(chatTitle(chat)),
                title: Text(
                  chatTitle(chat),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  chatSubtitle(chat),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mutedStyle(context),
                ),
                trailing: unread > 0 ? _UnreadBadge(unread) : null,
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ChatScreen(controller: c, chatId: chat.id),
                    ),
                  );
                  if (!mounted) return;
                  c.chats.load(force: true).catchError((_) {});
                },
              ),
            ),
          );
        }),
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Palette.accent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
    );
  }
}

/// Нижняя панель «Новый чат»: вкладки «Личный» и «Группа», как в вебе.
class _NewChatSheet extends StatefulWidget {
  const _NewChatSheet({required this.controller});

  final AppController controller;

  @override
  State<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<_NewChatSheet> {
  String _mode = 'direct';
  final _peer = TextEditingController();
  final _title = TextEditingController();
  final _members = TextEditingController();
  String? _error;
  bool _creating = false;

  @override
  void dispose() {
    _peer.dispose();
    _title.dispose();
    _members.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_creating) return;
    final api = widget.controller.api;
    setState(() {
      _error = null;
      _creating = true;
    });
    try {
      final chat = _mode == 'direct'
          ? await api.createDirectChat(_peer.text.trim())
          : await api.createGroupChat(
              title: _title.text.trim(),
              usernames: _members.text
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList(),
            );
      if (!mounted) return;
      Navigator.of(context).pop(chat);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _error = err is ApiException ? err.message : 'Не удалось создать чат.';
        _creating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Новый чат',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Закрыть',
                  icon: const Icon(Icons.close),
                  onPressed: _creating
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _ModeTab(
                  label: 'Личный',
                  active: _mode == 'direct',
                  onTap: _creating
                      ? null
                      : () => setState(() => _mode = 'direct'),
                ),
                const SizedBox(width: 8),
                _ModeTab(
                  label: 'Группа',
                  active: _mode == 'group',
                  onTap: _creating
                      ? null
                      : () => setState(() => _mode = 'group'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (_mode == 'direct') ...[
              LabeledField(
                label: 'Имя пользователя',
                controller: _peer,
                hint: 'например, alice',
                enabled: !_creating,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 8),
              Text(
                'Если диалог уже есть, откроется существующий — дублей не будет.',
                style: mutedStyle(context),
              ),
            ] else ...[
              LabeledField(
                label: 'Название',
                controller: _title,
                hint: 'Учёба',
                enabled: !_creating,
              ),
              const SizedBox(height: 14),
              LabeledField(
                label: 'Участники',
                controller: _members,
                hint: 'alice, bob',
                enabled: !_creating,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 8),
              Text(
                'Через запятую. Себя добавлять не нужно — вы станете владельцем.',
                style: mutedStyle(context),
              ),
            ],
            ErrorText(_error),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _creating ? null : _create,
              child: Text(_creating ? 'Создаём…' : 'Создать'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({required this.label, required this.active, this.onTap});

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? Palette.bg : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: active ? Palette.accent : Palette.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: active ? Palette.text : Palette.muted,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}
