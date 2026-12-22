import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:messenger_mobile/core/api_client.dart';
import 'package:messenger_mobile/core/cache.dart';
import 'package:messenger_mobile/core/models.dart';
import 'package:messenger_mobile/core/token_store.dart';
import 'package:messenger_mobile/state/thread_state.dart';

Map<String, dynamic> _user(int id, String username) => {
  'id': id,
  'username': username,
  'display_name': username,
  'name': username,
  'bio': '',
  'avatar': null,
};

Map<String, dynamic> _msgJson(
  int id,
  int seq,
  String body, {
  int sender = 13,
}) => {
  'id': id,
  'seq': seq,
  'sender': _user(sender, sender == 13 ? 'islam' : 'alex'),
  'body': body,
  'created_at': '2026-12-22T09:00:0${seq}Z',
};

Message _message(int id, int seq, String body, {int sender = 14}) => Message(
  id: id,
  seq: seq,
  sender: User.fromJson(_user(sender, sender == 13 ? 'islam' : 'alex')),
  body: body,
  createdAt: '2026-12-22T09:00:00Z',
);

void main() {
  late CacheDatabase cache;

  setUp(() async {
    cache = CacheDatabase(NativeDatabase.memory());
    await cache.saveThreadState(7, hasMore: true);
  });
  tearDown(() => cache.close());

  ApiClient apiWith(MockClientHandler handler) {
    final tokens = MemoryTokenStore();
    return ApiClient(
      baseUrl: 'http://test',
      tokens: tokens,
      httpClient: MockClient(handler),
    );
  }

  test('загрузка: кэш показывается сразу, затем серверная страница', () async {
    await cache.saveMessages(7, [
      _message(1, 1, 'старое'),
      _message(2, 2, 'ещё'),
    ]);

    // Держим ответ сервера, пока не проверим, что кэш уже на экране.
    final gate = Completer<void>();
    final client = apiWith((request) async {
      expect(request.url.path, '/api/chats/7/messages');
      await gate.future;
      return http.Response(
        jsonEncode({
          'messages': [_msgJson(2, 2, 'ещё'), _msgJson(3, 3, 'новое')],
          'has_more': true,
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final thread = ThreadState(api: client, cache: cache, chatId: 7);
    final loading = thread.load();
    // Даём кэшу прочитаться, но сеть ещё висит.
    for (var i = 0; i < 10 && thread.messages.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(thread.messages.map((m) => m.seq), [1, 2]);
    expect(thread.loadedFromNetwork, isFalse);
    gate.complete();
    await loading;
    expect(thread.loadedFromNetwork, isTrue);
    expect(thread.messages.map((m) => m.body), ['старое', 'ещё', 'новое']);
    expect(thread.hasMore, isTrue);
  });

  test('события вставляются по seq и дедуплицируются по id', () async {
    final client = apiWith((_) async => http.Response('{}', 500));
    final thread = ThreadState(api: client, cache: cache, chatId: 7);
    thread.insert(_message(5, 5, 'пять'));
    thread.insert(_message(3, 3, 'три'));
    thread.insert(_message(4, 4, 'четыре'));
    thread.insert(_message(5, 5, 'пять')); // дубль по id
    expect(thread.messages.map((m) => m.seq), [3, 4, 5]);
    expect(thread.messages.map((m) => m.body), ['три', 'четыре', 'пять']);
  });

  test(
    'loadOlder запрашивает before=seq первого и ставит старые в начало',
    () async {
      await cache.saveMessages(7, [_message(5, 5, 'пять')]);
      Uri? seen;
      final client = apiWith((request) async {
        seen = request.url;
        if (request.url.queryParameters['before'] != null) {
          return http.Response(
            jsonEncode({
              'messages': [_msgJson(3, 3, 'три'), _msgJson(4, 4, 'четыре')],
              'has_more': false,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'messages': [_msgJson(5, 5, 'пять')],
            'has_more': true,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final thread = ThreadState(api: client, cache: cache, chatId: 7);
      await thread.load();
      expect(thread.hasMore, isTrue);
      await thread.loadOlder();
      expect(seen?.queryParameters['before'], '5');
      expect(thread.messages.map((m) => m.seq), [3, 4, 5]);
      expect(thread.hasMore, isFalse);
    },
  );

  test('send: тело и client_msg_id, успех добавляет сообщение', () async {
    Map<String, dynamic>? body;
    final client = apiWith((request) async {
      expect(request.method, 'POST');
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode(_msgJson(10, 10, body!['body'] as String)),
        201,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final thread = ThreadState(api: client, cache: cache, chatId: 7);
    final sent = await thread.send('  привет  ');
    expect(sent, isNotNull);
    expect(body!['body'], 'привет');
    expect(body!['client_msg_id'], isNotEmpty);
    expect(thread.messages.single.seq, 10);
    expect(thread.sendError, isNull);
  });

  test(
    'send: ошибка сервера сохраняет текст в sendError и не добавляет сообщение',
    () async {
      final client = apiWith((_) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'Слишком часто'},
          }),
          429,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final thread = ThreadState(api: client, cache: cache, chatId: 7);
      final sent = await thread.send('привет');
      expect(sent, isNull);
      expect(thread.sendError, 'Слишком часто');
      expect(thread.messages, isEmpty);
      thread.clearSendError();
      expect(thread.sendError, isNull);
    },
  );

  test('send: пустой текст и пробелы игнорируются', () async {
    var calls = 0;
    final client = apiWith((_) async {
      calls++;
      return http.Response('{}', 500);
    });
    final thread = ThreadState(api: client, cache: cache, chatId: 7);
    expect(await thread.send('   '), isNull);
    expect(calls, 0);
  });

  test(
    'refresh после переподключения доливает пропущенные сообщения',
    () async {
      final client = apiWith((_) async {
        return http.Response(
          jsonEncode({
            'messages': [_msgJson(1, 1, 'a'), _msgJson(2, 2, 'b')],
            'has_more': false,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final thread = ThreadState(api: client, cache: cache, chatId: 7);
      await thread.load();
      thread.insert(_message(3, 3, 'пришло по ws'));
      await thread.refresh();
      expect(thread.messages.map((m) => m.seq), [1, 2, 3]);
    },
  );
}
