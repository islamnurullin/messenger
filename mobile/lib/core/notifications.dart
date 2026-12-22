import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Локальные уведомления о новых сообщениях.
///
/// Важно: это не push. Уведомление показывается только пока процесс жив и
/// websocket подключён (как требование MVP в SPEC.md). Для фоновой доставки
/// нужен FCM и серверная интеграция — их в объёме этого этапа нет.
///
/// Тап по уведомлению открывает чат: payload — это chatId. Ответ приходит либо
/// в onDidReceiveNotificationResponse (процесс уже работал), либо через
/// getNotificationAppLaunchDetails (приложение запустили с нуля).
class NotificationService {
  NotificationService([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const _channelId = 'messages';
  static const _channelName = 'Новые сообщения';
  static const _channelDescription = 'Сообщения из чатов Messenger';

  final FlutterLocalNotificationsPlugin _plugin;

  bool _initialized = false;
  void Function(int chatId)? _onOpenChat;
  int? _pendingChatId;

  /// Тап, случившийся до того, как UI подписался (например, холодный старт по
  /// уведомлению), доставляется сразу при установке обработчика.
  void setOnOpenChat(void Function(int chatId)? handler) {
    _onOpenChat = handler;
    final pending = _pendingChatId;
    if (handler != null && pending != null) {
      _pendingChatId = null;
      handler(pending);
    }
  }

  void _deliverChat(int chatId) {
    final handler = _onOpenChat;
    if (handler != null) {
      handler(chatId);
    } else {
      _pendingChatId = chatId;
    }
  }

  /// Инициализация плагина и обработка запуска по тапу на уведомление.
  Future<void> init() async {
    if (_initialized) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        final chatId = int.tryParse(response.payload ?? '');
        if (chatId != null) _deliverChat(chatId);
      },
    );
    _initialized = true;

    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp ?? false) {
      final chatId = int.tryParse(details?.notificationResponse?.payload ?? '');
      if (chatId != null) _deliverChat(chatId);
    }
  }

  /// Android 13+ требует явного разрешения POST_NOTIFICATIONS.
  Future<bool> requestPermission() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return false;
    final granted = await android.requestNotificationsPermission();
    return granted ?? false;
  }

  Future<void> show({
    required int chatId,
    required String title,
    required String body,
    int? messageSeq,
  }) async {
    if (!_initialized) return;
    // Один id на чат: новое сообщение в том же чате заменяет предыдущее
    // уведомление, а не копит их десятками.
    final id = chatId & 0x7fffffff;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          groupKey: 'messenger_messages',
        ),
      ),
      payload: '$chatId',
    );
  }

  Future<void> cancel(int chatId) => _plugin.cancel(id: chatId & 0x7fffffff);

  Future<void> cancelAll() => _plugin.cancelAll();
}
