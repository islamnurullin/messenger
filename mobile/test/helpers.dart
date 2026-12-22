import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:messenger_mobile/core/api_client.dart';
import 'package:messenger_mobile/core/notifications.dart';
import 'package:messenger_mobile/core/realtime.dart';
import 'package:messenger_mobile/core/token_store.dart';

/// Ответы сервера для виджет- и юнит-тестов. Один обработчик на все тесты:
/// адрес API — http://test, токенов по умолчанию нет.
http.Response jsonResponse(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> userJson(int id, String username, {String? displayName}) =>
    {
      'id': id,
      'username': username,
      'display_name': displayName ?? username,
      'name': displayName ?? username,
      'bio': '',
      'avatar': null,
    };

Map<String, dynamic> authJson(int id, String username) => {
  'user': userJson(id, username),
  'access': 'access-$username',
  'refresh': 'refresh-$username',
};

Map<String, dynamic> chatJson(
  int id, {
  String type = 'direct',
  String title = '',
  int unread = 0,
  int lastSeq = 3,
  int lastReadSeq = 0,
  Map<String, dynamic>? peer,
}) => {
  'id': id,
  'type': type,
  'title': title,
  'last_seq': lastSeq,
  'unread': unread,
  'last_read_seq': lastReadSeq,
  'peer': peer,
  'member_count': 2,
  'created_at': '2026-12-01T10:00:00Z',
  'updated_at': '2026-12-22T09:00:00Z',
};

Map<String, dynamic> messageJson(
  int id,
  int seq,
  String body, {
  int sender = 14,
  String username = 'alex',
}) => {
  'id': id,
  'seq': seq,
  'sender': userJson(sender, username),
  'body': body,
  'created_at': '2026-12-22T09:00:0${seq % 10}Z',
};

Map<String, dynamic> pageJson(
  List<Map<String, dynamic>> messages, {
  bool hasMore = false,
}) => {
  'messages': messages,
  'has_more': hasMore,
  'oldest_seq': messages.isEmpty ? null : messages.first['seq'],
  'newest_seq': messages.isEmpty ? null : messages.last['seq'],
};

/// Подмена NotificationService: записывает вызовы, не трогая плагин.
class FakeNotifications extends NotificationService {
  FakeNotifications() : super();

  final shown = <({int chatId, String title, String body})>[];
  final cancelled = <int>[];
  int cancelAllCalls = 0;
  int permissionRequests = 0;
  void Function(int chatId)? _handler;

  @override
  void setOnOpenChat(void Function(int chatId)? handler) {
    _handler = handler;
  }

  Future<void> tap(int chatId) async => _handler?.call(chatId);

  @override
  Future<void> init() async {}

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<void> show({
    required int chatId,
    required String title,
    required String body,
    int? messageSeq,
  }) async {
    shown.add((chatId: chatId, title: title, body: body));
  }

  @override
  Future<void> cancel(int chatId) async => cancelled.add(chatId);

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }
}

/// Realtime без сети: тест сам отправляет события в [events].
class FakeRealtime extends RealtimeClient {
  FakeRealtime(super.api);

  final events = StreamController<UserMessageEvent>.broadcast();
  final subscribed = <String>[];
  final unsubscribed = <String>[];
  bool connectedToServer = false;

  @override
  Stream<UserMessageEvent> get userEvents => events.stream;

  @override
  Future<bool> connect() async {
    connectedToServer = true;
    return true;
  }

  @override
  Future<void> subscribe(String channel) async {
    subscribed.add(channel);
  }

  @override
  bool hasSubscription(String channel) => subscribed.contains(channel);

  @override
  Future<void> disconnect() async {
    connectedToServer = false;
  }

  @override
  Future<void> dispose() async {
    await events.close();
  }

  void emit(UserMessageEvent event) => events.add(event);
}

ApiClient testApi(MockClientHandler handler, {TokenStore? tokens}) {
  return ApiClient(
    baseUrl: 'http://test',
    tokens: tokens ?? MemoryTokenStore(),
    httpClient: MockClient(handler),
  );
}
