import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/cache.dart';
import '../core/notifications.dart';
import '../core/realtime.dart';
import '../core/token_store.dart';
import 'auth_state.dart';
import 'chats_state.dart';

/// Всё состояние приложения в одном месте: сессия, список чатов, realtime,
/// уведомления. Экраны не создают клиентов сами — они берут их у контроллера.
///
/// Здесь же оркестрация уведомлений: личный канал `user:<id>` приносит
/// событие о каждом новом сообщении в любом чате, независимо от того, открыт
/// ли этот чат. Уведомление показываем только для неоткрытого чата.
class AppController extends ChangeNotifier {
  AppController({
    required this.api,
    required this.cache,
    required this.tokens,
    required this.notifications,
    RealtimeClient? realtime,
  }) : realtime = realtime ?? RealtimeClient(api) {
    auth = AuthState(api: api, cache: cache, tokens: tokens);
    chats = ChatsState(api: api, cache: cache);
  }

  final ApiClient api;
  final CacheDatabase cache;
  final TokenStore tokens;
  final NotificationService notifications;

  late final AuthState auth;
  late final ChatsState chats;
  final RealtimeClient realtime;

  bool _bootstrapped = false;
  bool _disposed = false;
  int? _sessionUserId;
  int? _activeChatId;
  int? _pendingChatId;

  StreamSubscription<UserMessageEvent>? _userSub;
  StreamSubscription<void>? _resyncSub;
  final _openChatRequests = StreamController<int>.broadcast();
  Timer? _retryUserChannel;

  /// Запросы «открыть чат» из уведомлений. Навигация живёт в виджете
  /// приложения — контроллер только сообщает, какой чат нужен.
  Stream<int> get openChatRequests => _openChatRequests.stream;
  int? get activeChatId => _activeChatId;

  /// Чат из уведомления, если пользователь ещё не вошёл: после входа сразу
  /// откроем его.
  int? takePendingChat() {
    final pending = _pendingChatId;
    _pendingChatId = null;
    return pending;
  }

  Future<void>? _bootstrapFuture;

  Future<void> bootstrap() => _bootstrapFuture ??= _doBootstrap();

  Future<void> _doBootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    await _initNotifications();
    await auth.load();
    if (auth.isAuthenticated) {
      await _startSession();
    }
  }

  bool _notificationsInited = false;

  Future<void> _initNotifications() async {
    if (_notificationsInited) return;
    _notificationsInited = true;
    notifications.setOnOpenChat((chatId) => openChatFromNotification(chatId));
    try {
      await notifications.init();
    } catch (_) {
      // На платформах без плагина уведомлений (и в тестах) приложение должно
      // работать дальше — просто без уведомлений.
    }
  }

  Future<void> login(String username, String password) async {
    await _initNotifications();
    await auth.login(username.trim(), password);
    await _startSession();
  }

  Future<void> register(
    String username,
    String password,
    String displayName,
  ) async {
    await _initNotifications();
    await auth.register(username, password, displayName);
    await _startSession();
  }

  Future<void> logout() async {
    await _endSession();
    await auth.logout();
  }

  Future<void> updateProfile({String? displayName, String? bio}) =>
      auth.updateProfile(displayName: displayName, bio: bio);

  Future<void> _startSession() async {
    final user = auth.user;
    if (user == null) return;
    if (_sessionUserId == user.id) return;
    await _endSession();
    _sessionUserId = user.id;

    _userSub = realtime.userEvents.listen(_onUserEvent);
    _resyncSub = realtime.resync.listen((_) {
      if (!auth.isAuthenticated) return;
      // Пока связи не было, сервер мог не доставить уведомления. Список чатов
      // перечитываем целиком — он принесёт и счётчики непрочитанного.
      void load() async {
        try {
          await chats.load(force: true);
        } catch (_) {
          // повторим при следующем resync или по действию пользователя
        }
      }

      load();
    });

    await _subscribeUserChannel();
    // Разрешение на уведомления спрашиваем один раз при входе. Если система
    // его не даст, приложение продолжает работать без уведомлений.
    notifications.requestPermission().catchError((_) => false);
    // Не ждём: список чатов загрузится и без realtime; ошибку покажет экран.
    try {
      await chats.load(force: true);
    } catch (_) {
      // ошибка уже в chats.error
    }
  }

  Future<void> _subscribeUserChannel() async {
    final user = auth.user;
    if (user == null) return;
    final channel = 'user:${user.id}';
    if (realtime.hasSubscription(channel)) return;
    await realtime.subscribe(channel);
    if (!realtime.hasSubscription(channel)) {
      // Нет сети или токен не получился — попробуем ещё раз чуть позже.
      // Realtime-клиент сам переподключается, но только если его удалось
      // создать; при обрыве на самом старте повторяем подписку таймером.
      _retryUserChannel ??= Timer.periodic(
        const Duration(seconds: 5),
        (_) => _retrySubscribe(),
      );
    }
  }

  Future<void> _retrySubscribe() async {
    if (_disposed || !auth.isAuthenticated) return;
    final user = auth.user;
    if (user == null) return;
    if (realtime.hasSubscription('user:${user.id}')) {
      _retryUserChannel?.cancel();
      _retryUserChannel = null;
      return;
    }
    await realtime.subscribe('user:${user.id}');
    if (realtime.hasSubscription('user:${user.id}')) {
      _retryUserChannel?.cancel();
      _retryUserChannel = null;
    }
  }

  void _onUserEvent(UserMessageEvent event) {
    // Открытый чат уже прочитан экраном — уведомление и счётчик ему не нужны.
    if (event.chatId == _activeChatId) return;

    var chat = chats.byId(event.chatId);
    if (chat == null) {
      // Чат создан после загрузки списка (или список ещё грузится) —
      // обновим его целиком, заголовок уведомления возьмём со временем.
      void reload() async {
        try {
          await chats.load(force: true);
        } catch (_) {}
      }

      reload();
    } else {
      chat = chats.update(
        event.chatId,
        (c) => c.copyWith(unread: c.unread + 1),
      );
    }

    final title = chat == null ? 'Чат #${event.chatId}' : chatTitle(chat);
    final body = event.body.trim().isEmpty ? 'Новое сообщение' : event.body;
    notifications
        .show(chatId: event.chatId, title: title, body: body)
        .catchError((_) {});
  }

  /// Экран чата сообщает, какой чат сейчас на переднем плане.
  void setActiveChat(int? chatId) {
    _activeChatId = chatId;
    if (chatId != null) {
      notifications.cancel(chatId).catchError((_) {});
    }
  }

  void openChatFromNotification(int chatId) {
    if (!auth.isAuthenticated) {
      _pendingChatId = chatId;
      return;
    }
    if (_activeChatId == chatId) return;
    if (!_openChatRequests.isClosed) _openChatRequests.add(chatId);
  }

  Future<void> _endSession() async {
    _retryUserChannel?.cancel();
    _retryUserChannel = null;
    await _userSub?.cancel();
    _userSub = null;
    await _resyncSub?.cancel();
    _resyncSub = null;
    _sessionUserId = null;
    _activeChatId = null;
    await realtime.disconnect();
    chats.reset();
    notifications.cancelAll().catchError((_) {});
  }

  /// Вызывается при 401 после неудачного обновления токена.
  Future<void> expireSession() async {
    await _endSession();
    await auth.expire();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryUserChannel?.cancel();
    _userSub?.cancel();
    _resyncSub?.cancel();
    _openChatRequests.close();
    realtime.dispose();
    api.close();
    cache.close();
    super.dispose();
  }
}
