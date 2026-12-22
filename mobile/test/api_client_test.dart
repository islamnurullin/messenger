import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:messenger_mobile/core/api_client.dart';
import 'package:messenger_mobile/core/models.dart';
import 'package:messenger_mobile/core/token_store.dart';

import 'helpers.dart';

void main() {
  group('ApiClient', () {
    test('логин шлёт username/password и разбирает ответ', () async {
      late Map<String, dynamic> sent;
      final api = testApi((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/auth/login');
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(authJson(13, 'islam'));
      });
      final result = await api.login('islam', 'demo12345');
      expect(sent['username'], 'islam');
      expect(sent['password'], 'demo12345');
      expect(result.user.id, 13);
      expect(result.access, 'access-islam');
      expect(result.refresh, 'refresh-islam');
    });

    test('текст ошибки берётся из error.details (первое поле)', () async {
      final api = testApi((_) async {
        return jsonResponse({
          'error': {
            'message': 'Ошибка валидации',
            'details': {
              'username': ['Такое имя уже занято'],
            },
          },
        }, 400);
      });
      await expectLater(
        api.register(username: 'islam', password: 'demo12345'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.message, 'message', 'Такое имя уже занято')
              .having((e) => e.status, 'status', 400),
        ),
      );
    });

    test('сообщения: query before/limit и разбор has_more', () async {
      Uri? uri;
      final api = testApi((request) async {
        uri = request.url;
        return jsonResponse(pageJson([messageJson(2, 2, 'b')], hasMore: true));
      });
      final page = await api.messages(7, before: 5, limit: 2);
      expect(uri!.path, '/api/chats/7/messages');
      expect(uri!.queryParameters['before'], '5');
      expect(uri!.queryParameters['limit'], '2');
      expect(page.messages.single.body, 'b');
      expect(page.hasMore, isTrue);
    });

    test('sendMessage: body и client_msg_id в теле запроса', () async {
      late Map<String, dynamic> body;
      final api = testApi((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(messageJson(4, 4, body['body'] as String), 201);
      });
      final message = await api.sendMessage(7, 'привет', 'uuid-1');
      expect(body, {'body': 'привет', 'client_msg_id': 'uuid-1'});
      expect(message.id, 4);
    });

    test('401: обновляет access по refresh и повторяет запрос', () async {
      final tokens = MemoryTokenStore();
      await tokens.save('old', 'refresh-1');
      var calls = 0;
      String? seenAuth;
      final api = testApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          expect(jsonDecode(request.body)['refresh'], 'refresh-1');
          return jsonResponse({'access': 'new'});
        }
        calls++;
        if (calls == 1) {
          expect(request.headers['authorization'], 'Bearer old');
          return jsonResponse({
            'error': {'message': 'Unauthorized'},
          }, 401);
        }
        seenAuth = request.headers['authorization'];
        return jsonResponse([chatJson(1)]);
      }, tokens: tokens);

      final chats = await api.chats();
      expect(chats.single.id, 1);
      expect(seenAuth, 'Bearer new');
      expect(await tokens.access, 'new');
      // Refresh-токен не ротируется.
      expect(await tokens.refresh, 'refresh-1');
    });

    test('401 без refresh-токена — ApiException', () async {
      final api = testApi(
        (_) async => jsonResponse({
          'error': {'message': 'Не авторизован'},
        }, 401),
      );
      await expectLater(
        api.me(),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
    });

    test('неудачное обновление токена очищает хранилище', () async {
      final tokens = MemoryTokenStore();
      await tokens.save('old', 'refresh-1');
      final api = testApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          return jsonResponse({
            'error': {'message': 'Токен истёк'},
          }, 401);
        }
        return jsonResponse({
          'error': {'message': 'Не авторизован'},
        }, 401);
      }, tokens: tokens);
      await expectLater(api.me(), throwsA(isA<ApiException>()));
      expect(await tokens.access, isNull);
      expect(await tokens.refresh, isNull);
    });

    test(
      'сетевые ошибки превращаются в человекочитаемый ApiException',
      () async {
        final api = testApi(
          (_) async => throw http.ClientException('нет сети'),
        );
        await expectLater(
          api.chats(),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 0)),
        );
      },
    );

    test('updateMe не отправляет null-поля', () async {
      late Map<String, dynamic> body;
      final api = testApi((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(userJson(13, 'islam', displayName: 'Ислам'));
      });
      final user = await api.updateMe(displayName: 'Ислам');
      expect(body, {'display_name': 'Ислам'});
      expect(user.displayName, 'Ислам');
    });

    test('realtimeToken и subscriptionToken', () async {
      final api = testApi((request) async {
        if (request.url.path == '/api/realtime/token') {
          return jsonResponse({
            'token': 'jwt',
            'ws_url': 'ws://127.0.0.1:8000/connection/websocket',
          });
        }
        if (request.url.path == '/api/realtime/subscribe') {
          expect(jsonDecode(request.body), {'channel': 'user:13'});
          return jsonResponse({'token': 'sub-jwt'});
        }
        return jsonResponse(null, 404);
      });
      final token = await api.realtimeToken();
      expect(token.token, 'jwt');
      expect(token.wsUrl, startsWith('ws://'));
      expect(await api.subscriptionToken('user:13'), 'sub-jwt');
    });
  });

  group('Модели', () {
    test('Message.fromJson терпим к отсутствию sender/полей', () {
      final message = Message.fromJson({'id': 1, 'seq': 2, 'body': 'x'});
      expect(message.sender, isNull);
      expect(message.createdAt, '');
    });

    test('Chat.copyWith сохраняет неизменные поля', () {
      final chat = Chat.fromJson(
        chatJson(
          1,
          unread: 2,
          peer: userJson(14, 'alex', displayName: 'Алекс'),
        ),
      );
      final next = chat.copyWith(unread: 0, lastReadSeq: 3);
      expect(next.unread, 0);
      expect(next.lastReadSeq, 3);
      expect(next.peer?.displayName, 'Алекс');
      expect(next.id, 1);
    });

    test('User.toJson/fromJson — круговое преобразование', () {
      final user = User.fromJson(userJson(13, 'islam', displayName: 'Ислам'));
      final again = User.fromJson(user.toJson());
      expect(again.id, 13);
      expect(again.displayName, 'Ислам');
      expect(again.name, 'Ислам');
    });
  });
}
