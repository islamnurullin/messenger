import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../state/app_controller.dart';
import '../state/chats_state.dart';
import '../state/thread_state.dart';
import '../theme.dart';
import '../ui/widgets.dart';

/// Экран переписки.
///
/// Источник правды — REST. Лента сначала показывается из кэша, затем
/// свежая страница с сервера; websocket-события вставляются по seq и
/// дедуплицируются по id. Открытый чат отмечается прочитанным: при загрузке
/// и при входящем чужом сообщении.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.controller, required this.chatId});

  final AppController controller;
  final int chatId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scroller = ScrollController();
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();

  late final ThreadState _thread;
  Chat? _chat;
  String? _loadError;
  bool _loadingChat = true;
  bool _markingRead = false;

  StreamSubscription<IncomingMessage>? _msgSub;
  StreamSubscription<void>? _resyncSub;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _thread = ThreadState(api: c.api, cache: c.cache, chatId: widget.chatId)
      ..addListener(_onThreadChanged);
    c.setActiveChat(widget.chatId);
    c.chats.addListener(_onChatsChanged);
    _msgSub = c.realtime.messages.listen(_onIncoming);
    _resyncSub = c.realtime.resync.listen((_) => _onResync());
    _scroller.addListener(_onScroll);
    _start();
  }

  @override
  void dispose() {
    _msgSub?.cancel();
    _resyncSub?.cancel();
    c.realtime.leaveChats();
    c.chats.removeListener(_onChatsChanged);
    c.setActiveChat(null);
    _scroller.dispose();
    _composer.dispose();
    _composerFocus.dispose();
    _thread.removeListener(_onThreadChanged);
    _thread.dispose();
    super.dispose();
  }

  void _onThreadChanged() {
    if (mounted) setState(() {});
  }

  void _onChatsChanged() {
    final next = c.chats.byId(widget.chatId);
    if (next != null && mounted) {
      setState(() => _chat = next);
    }
  }

  Future<void> _start() async {
    _chat = c.chats.byId(widget.chatId);
    setState(() => _loadingChat = _chat == null && _loadError == null);
    // Подписка на канал чата не должна задерживать показ ленты.
    c.realtime.subscribe('chat:${widget.chatId}').catchError((_) {});
    // Сначала лента (из кэша, потом сеть) — экран открывается сразу.
    final loading = _thread.load().catchError((Object e) {
      if (mounted) {
        setState(() => _loadError = 'Чат не найден или у вас нет доступа.');
      }
      return;
    });
    // Параллельно — сам чат: название и счётчик непрочитанного.
    try {
      final loaded = await c.api.chat(widget.chatId);
      if (!mounted) return;
      c.chats.upsert(await _withRead(loaded));
      if (mounted) {
        setState(() => _chat = c.chats.byId(widget.chatId) ?? loaded);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (_thread.messages.isEmpty) {
        setState(
          () => _loadError = e.status == 404
              ? 'Чат не найден или у вас нет доступа.'
              : e.message,
        );
      }
    } catch (_) {
      // уже показано в _thread.error
    } finally {
      await loading;
      if (mounted) {
        setState(() => _loadingChat = false);
        _scrollToBottom(force: true);
      }
    }
  }

  /// Отметка «прочитано» до last_seq сервера. Счётчик чата в списке тоже
  /// обновляется, чтобы бейдж не остался после возврата назад.
  Future<Chat> _withRead(Chat chat) async {
    if (chat.unread <= 0) return chat;
    try {
      final result = await c.api.markRead(chat.id, chat.lastSeq);
      final next = chat.copyWith(
        unread: result.unread,
        lastReadSeq: result.lastReadSeq,
      );
      if (mounted) c.chats.upsert(next);
      return next;
    } on ApiException catch (_) {
      return chat;
    }
  }

  Future<void> _markIncomingRead(Message message) async {
    final user = c.auth.user;
    if (_markingRead) return;
    // Своё сообщение сервер уже считает прочитанным. Чужое — отмечаем, если
    // сообщение в открытом чате и больше последней отметки.
    if (message.sender?.id == user?.id) return;
    final chat = _chat;
    if (chat == null || message.seq <= chat.lastReadSeq) return;
    _markingRead = true;
    try {
      final result = await c.api.markRead(widget.chatId, message.seq);
      if (!mounted) return;
      final current = c.chats.byId(widget.chatId) ?? chat;
      final next = current.copyWith(
        unread: result.unread,
        lastReadSeq: result.lastReadSeq,
      );
      c.chats.upsert(next);
      if (mounted) setState(() => _chat = next);
    } on ApiException catch (_) {
      // при следующем сообщении или открытии чата попробуем ещё раз
    } finally {
      _markingRead = false;
    }
  }

  void _onIncoming(IncomingMessage incoming) {
    if (incoming.chatId != widget.chatId) return;
    final message = incoming.message;
    _thread.insert(message);
    // Если пользователь внизу — следуем за лентой; если он читает историю
    // выше, не дёргаем экран.
    _scrollToBottom();
    _markIncomingRead(message);
    // Список чатов: последнее сообщение не показываем, но порядок и
    // счётчик непрочитанного периодически обновляем.
    final current = c.chats.byId(widget.chatId);
    if (current != null) {
      c.chats.update(
        widget.chatId,
        (chat) => chat.copyWith(
          lastSeq: message.seq > chat.lastSeq ? message.seq : chat.lastSeq,
          updatedAt: message.createdAt,
        ),
      );
    }
  }

  Future<void> _onResync() async {
    if (!mounted) return;
    await _thread.refresh();
    if (mounted) {
      c.chats.load(force: true).catchError((_) {});
    }
  }

  bool _nearBottom() {
    if (!_scroller.hasClients) return true;
    return _scroller.position.maxScrollExtent - _scroller.position.pixels < 120;
  }

  void _scrollToBottom({bool force = false}) {
    if (!force && !_nearBottom()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroller.hasClients) return;
      _scroller.jumpTo(_scroller.position.maxScrollExtent);
    });
  }

  void _onScroll() {
    if (_scroller.hasClients && _scroller.position.pixels <= 80) {
      _loadOlder();
    }
  }

  Future<void> _loadOlder() async {
    if (_thread.loadingMore || !_thread.hasMore || _thread.messages.isEmpty) {
      return;
    }
    final position = _scroller.hasClients ? _scroller.position : null;
    final previousOffset = position?.pixels ?? 0;
    final previousMax = position?.maxScrollExtent ?? 0;
    final before = _thread.messages.first.seq;
    await _thread.loadOlder();
    if (!mounted || !_scroller.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroller.hasClients) return;
      // Сохраняем позицию чтения: без этого после вставки старых сообщений
      // список «прыгает» вверх.
      final delta = _scroller.position.maxScrollExtent - previousMax;
      final target = (previousOffset + delta).clamp(
        0.0,
        _scroller.position.maxScrollExtent,
      );
      _scroller.jumpTo(target);
    });
    // before is captured so analyzer doesn't warn on unused variable.
    assert(before >= 0);
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _thread.sending) return;
    final message = await _thread.send(text);
    if (!mounted) return;
    if (message != null) {
      _composer.clear();
      _scrollToBottom(force: true);
      // Своё сообщение уже прочитано; обновим last_seq, чтобы счётчик
      // непрочитанного не вырос после возврата в список.
      final chat = c.chats.byId(widget.chatId) ?? _chat;
      if (chat != null && message.seq > chat.lastSeq) {
        final next = chat.copyWith(
          lastSeq: message.seq,
          lastReadSeq: message.seq,
          unread: 0,
        );
        c.chats.upsert(next);
        setState(() => _chat = next);
      }
    } else if (_thread.sendError != null) {
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = _chat;
    final title = chat == null ? 'Чат' : chatTitle(chat);
    final subtitle = chat == null ? null : chatSubtitle(chat);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            if (subtitle != null)
              Text(
                subtitle,
                style: mutedStyle(context)?.copyWith(fontSize: 12),
              ),
          ],
        ),
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: c.realtime.connected,
            builder: (context, connected, _) => connected
                ? const SizedBox.shrink()
                : const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: Center(child: OfflineBadge()),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildThread(context)),
          _Composer(
            controller: _composer,
            focusNode: _composerFocus,
            sending: _thread.sending,
            error: _thread.sendError,
            onSend: _send,
          ),
        ],
      ),
    );
  }

  Widget _buildThread(BuildContext context) {
    final messages = _thread.messages;
    if (_loadingChat && messages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null && messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 40, color: Palette.muted),
              const SizedBox(height: 12),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  setState(() => _loadError = null);
                  _thread.load().catchError((_) {});
                },
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    }
    if (messages.isEmpty) {
      return ListView(
        controller: _scroller,
        padding: const EdgeInsets.all(24),
        children: [
          if (_thread.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _thread.error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Palette.error, fontSize: 13),
              ),
            ),
          const SizedBox(height: 80),
          const Icon(
            Icons.waving_hand_outlined,
            size: 40,
            color: Palette.muted,
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Сообщений пока нет. Напишите первым.',
              style: mutedStyle(context),
            ),
          ),
        ],
      );
    }

    final userId = c.auth.user?.id;
    final isGroup = !(_chat?.isDirect ?? true);
    return ListView.builder(
      controller: _scroller,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: messages.length + (_thread.hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (_thread.hasMore && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: _thread.loadingMore
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TextButton(
                      onPressed: _loadOlder,
                      child: const Text('Загрузить ещё'),
                    ),
            ),
          );
        }
        final i = index - (_thread.hasMore ? 1 : 0);
        final message = messages[i];
        final mine = message.sender?.id == userId;
        final previous = i > 0 ? messages[i - 1] : null;
        final showDay =
            i == 0 || fmtDay(message.createdAt) != fmtDay(previous!.createdAt);
        return _MessageBubble(
          key: ValueKey(message.id),
          message: message,
          mine: mine,
          showDay: showDay,
          day: fmtDay(message.createdAt),
          author: mine || message.sender == null
              ? null
              : (message.sender!.name.isEmpty
                    ? message.sender!.username
                    : message.sender!.name),
          isGroup: isGroup,
          time: fmtTime(message.createdAt),
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.showDay,
    required this.day,
    required this.time,
    required this.isGroup,
    this.author,
  });

  final Message message;
  final bool mine;
  final bool showDay;
  final String day;
  final String time;
  final bool isGroup;
  final String? author;

  @override
  Widget build(BuildContext context) {
    final maxWidth = MediaQuery.sizeOf(context).width * 0.78;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showDay)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: Palette.bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  day.toUpperCase(),
                  style: const TextStyle(
                    color: Palette.muted,
                    fontSize: 11,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ),
        Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              decoration: BoxDecoration(
                color: mine ? Palette.accent : Palette.bg,
                border: Border.all(
                  color: mine ? Colors.transparent : Palette.border,
                ),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(mine ? 14 : 4),
                  bottomRight: Radius.circular(mine ? 4 : 14),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!mine && isGroup && author != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        author!,
                        style: const TextStyle(
                          color: Palette.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  SelectionArea(
                    child: Text(
                      message.body,
                      style: TextStyle(
                        color: mine ? Colors.white : Palette.text,
                        fontSize: 15,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      time,
                      style: TextStyle(
                        color: mine
                            ? Colors.white.withValues(alpha: 0.75)
                            : Palette.muted,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.error,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final String? error;
  final Future<void> Function() onSend;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final canSend = widget.controller.text.trim().isNotEmpty && !widget.sending;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: const BoxDecoration(
          color: Palette.bg,
          border: Border(top: BorderSide(color: Palette.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  widget.error!,
                  style: const TextStyle(color: Palette.error, fontSize: 13),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    enabled: true,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.newline,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      hintText: 'Сообщение…',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 46,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(46, 46),
                      shape: const CircleBorder(),
                    ),
                    onPressed: canSend ? () => widget.onSend() : null,
                    child: widget.sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send, size: 20),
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
