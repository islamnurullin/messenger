import 'dart:async';
import 'dart:convert';

import 'package:centrifuge/centrifuge.dart' as centrifuge;
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';

/// Событие нового сообщения из канала чата (`chat:<id>`).
class IncomingMessage {
  const IncomingMessage(this.chatId, this.message);

  final int chatId;
  final Message message;
}

/// Событие из личного канала пользователя (`user:<id>`): приходит, когда новое
/// сообщение появилось в любом чате, даже в не открытом.
class UserMessageEvent {
  const UserMessageEvent({
    required this.chatId,
    required this.seq,
    required this.body,
  });

  final int chatId;
  final int seq;
  final String body;
}

/// Одно websocket-соединение с Centrifugo на всё приложение.
///
/// Как и в вебе, realtime — ускорение, а не источник правды. Сообщение сначала
/// пишется в Postgres через REST, и только потом приходит сюда. При обрыве и
/// переподключении правильная стратегия — перезапросить историю, а не
/// досочинять её из событий (поэтому здесь есть [resync]).
class RealtimeClient {
  RealtimeClient(this._api);

  final ApiClient _api;

  centrifuge.Client? _client;
  final Map<String, centrifuge.Subscription> _subscriptions = {};
  bool _connecting = false;

  final _messages = StreamController<IncomingMessage>.broadcast();
  final _userEvents = StreamController<UserMessageEvent>.broadcast();
  final _resync = StreamController<void>.broadcast();
  final ValueNotifier<bool> connected = ValueNotifier(false);
  final ValueNotifier<String?> lastError = ValueNotifier(null);

  bool _everConnected = false;

  Stream<IncomingMessage> get messages => _messages.stream;
  Stream<UserMessageEvent> get userEvents => _userEvents.stream;
  Stream<void> get resync => _resync.stream;

  Future<bool> connect() async {
    if (_client != null) return true;
    if (_connecting) return false;
    _connecting = true;
    try {
      final initial = await _api.realtimeToken();
      final client = centrifuge.createClient(
        initial.wsUrl,
        centrifuge.ClientConfig(
          token: initial.token,
          // Токен живёт час, а приложение — сутками; SDK сам позовёт getToken,
          // когда токен истёк или соединение переподключается.
          getToken: (_) async => (await _api.realtimeToken()).token,
          minReconnectDelay: const Duration(milliseconds: 500),
          maxReconnectDelay: const Duration(seconds: 20),
        ),
      );
      _client = client;
      _everConnected = false;

      client.connected.listen((_) {
        connected.value = true;
        lastError.value = null;
        if (_everConnected) {
          // Переподключение: пока связи не было, сообщения могли прийти в
          // историю, не доехав сюда. Открытым чатам и списку — перечитать.
          _resync.add(null);
        }
        _everConnected = true;
      });
      client.disconnected.listen((_) {
        connected.value = false;
      });
      client.error.listen((event) {
        // Не показываем ошибку сразу: SDK сам переподключается, и мигающее
        // «нет связи» раздражает больше, чем помогает.
        lastError.value = event.error.toString();
      });

      client.connect();
      return true;
    } catch (e) {
      lastError.value = e.toString();
      _client = null;
      return false;
    } finally {
      _connecting = false;
    }
  }

  /// Подписка на канал. Токен выдаёт бэкенд — он же проверяет, что
  /// пользователь состоит в чате (allow_subscribe_for_client=false).
  /// Открыта ли уже подписка (при отправке события сюда мы не должны
  /// создавать вторую — SDK бросает исключение на дубль канала).
  bool hasSubscription(String channel) => _subscriptions.containsKey(channel);

  Future<void> subscribe(String channel) async {
    if (_subscriptions.containsKey(channel)) return;
    if (!await connect()) return;
    final client = _client;
    if (client == null) return;

    final subscription = client.newSubscription(
      channel,
      centrifuge.SubscriptionConfig(
        getToken: (_) => _api.subscriptionToken(channel),
      ),
    );

    subscription.publication.listen((event) {
      try {
        final data = jsonDecode(utf8.decode(event.data));
        if (data is! Map<String, dynamic>) return;
        if (data['type'] == 'message' &&
            data['message'] is Map<String, dynamic>) {
          final chatId = int.tryParse(channel.split(':').last);
          if (chatId == null) return;
          _messages.add(
            IncomingMessage(
              chatId,
              Message.fromJson(data['message'] as Map<String, dynamic>),
            ),
          );
          return;
        }

        // Личный канал пользователя: бэкенд пишет сюда о каждом новом
        // сообщении в любом чате — по нему показываем локальное уведомление,
        // когда сам чат не открыт.
        if (channel.startsWith('user:') && data['type'] == 'chat.message') {
          final chatId = (data['chat_id'] as num?)?.toInt();
          if (chatId == null) return;
          final message = data['message'];
          _userEvents.add(
            UserMessageEvent(
              chatId: chatId,
              seq: message is Map<String, dynamic>
                  ? (message['seq'] as num?)?.toInt() ?? 0
                  : 0,
              body: message is Map<String, dynamic>
                  ? message['body'] as String? ?? ''
                  : '',
            ),
          );
        }
      } catch (_) {
        // Бит-в-бит неизвестное событие игнорируем: историю всё равно
        // перезапросим по resync.
      }
    });

    subscription.unsubscribed.listen((_) {
      // Сервер отписал (например, пользователя убрали из чата) — забываем
      // подписку, чтобы её можно было создать заново при необходимости.
      _subscriptions.remove(channel);
    });

    _subscriptions[channel] = subscription;
    subscription.subscribe();
  }

  Future<void> unsubscribe(String channel) async {
    final subscription = _subscriptions.remove(channel);
    if (subscription == null) return;
    subscription.unsubscribe();
    final client = _client;
    if (client != null) {
      try {
        await client.removeSubscription(subscription);
      } catch (_) {
        // соединение уже закрыто — не страшно
      }
    }
  }

  /// Отписка от всех каналов чатов, личный канал пользователя остаётся.
  Future<void> leaveChats() async {
    final channels = _subscriptions.keys
        .where((c) => c.startsWith('chat:'))
        .toList();
    for (final channel in channels) {
      await unsubscribe(channel);
    }
  }

  Future<void> disconnect() async {
    for (final subscription in _subscriptions.values) {
      try {
        subscription.unsubscribe();
      } catch (_) {}
    }
    _subscriptions.clear();
    final client = _client;
    _client = null;
    connected.value = false;
    if (client != null) {
      try {
        await client.disconnect();
      } catch (_) {}
    }
  }

  /// Полное закрытие: выход из аккаунта или конец теста.
  Future<void> dispose() async {
    await disconnect();
    await _messages.close();
    await _userEvents.close();
    await _resync.close();
    connected.dispose();
    lastError.dispose();
  }
}
