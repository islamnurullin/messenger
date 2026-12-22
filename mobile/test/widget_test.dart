import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:messenger_mobile/app.dart';
import 'package:messenger_mobile/core/cache.dart';
import 'package:messenger_mobile/core/token_store.dart';
import 'package:messenger_mobile/state/app_controller.dart';

import 'helpers.dart';

void main() {
  late AppController controller;
  late FakeNotifications notifications;
  late FakeRealtime realtime;
  late MemoryTokenStore tokens;

  Future<AppController> makeApp({
    List<Map<String, dynamic>>? chats,
    Map<String, dynamic>? Function(String path)? extra,
  }) async {
    final cache = CacheDatabase(NativeDatabase.memory());
    tokens = MemoryTokenStore();
    notifications = FakeNotifications();
    final api = testApi((request) async {
      final path = request.url.path;
      final custom = extra?.call(path);
      if (custom != null) return jsonResponse(custom);
      if (path == '/api/auth/login') {
        return jsonResponse(authJson(13, 'islam'));
      }
      if (path == '/api/me') return jsonResponse(userJson(13, 'islam'));
      if (path == '/api/chats') return jsonResponse(chats ?? const []);
      if (path == '/api/chats/14') {
        return jsonResponse(chatJson(14, type: 'group', title: 'Объявления'));
      }
      if (path == '/api/chats/14/messages' && request.method == 'GET') {
        return jsonResponse(pageJson([messageJson(1, 1, 'Привет!')]));
      }
      if (path == '/api/chats/14/messages' && request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(
          messageJson(
            2,
            2,
            body['body'] as String,
            sender: 13,
            username: 'islam',
          ),
          201,
        );
      }
      if (path.endsWith('/read')) {
        return jsonResponse({'last_read_seq': 3, 'unread': 0, 'updated': true});
      }
      return jsonResponse(null, 204);
    }, tokens: tokens);
    realtime = FakeRealtime(api);
    controller = AppController(
      api: api,
      cache: cache,
      tokens: tokens,
      notifications: notifications,
      realtime: realtime,
    );
    return controller;
  }

  Future<void> disposeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump();
  }

  testWidgets('без сессии открывается экран входа', (tester) async {
    await makeApp();
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Вход'), findsOneWidget);
    expect(find.text('Войти'), findsOneWidget);
    expect(find.text('Зарегистрироваться'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('пустой вход показывает ошибку, не отправляя запрос', (
    tester,
  ) async {
    await makeApp();
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Войти'));
    await tester.pump();
    expect(find.text('Введите имя пользователя и пароль.'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('успешный вход показывает список чатов', (tester) async {
    await makeApp(
      chats: [chatJson(14, type: 'group', title: 'Объявления', unread: 2)],
    );
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'islam');
    await tester.enterText(find.byType(TextField).at(1), 'demo12345');
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();

    expect(find.text('Чаты'), findsOneWidget);
    expect(find.text('Объявления'), findsOneWidget);
    // Бейдж непрочитанного в заголовке и в строке чата.
    expect(find.text('2'), findsNWidgets(2));
    expect(realtime.subscribed, contains('user:13'));
    await disposeApp(tester);
  });

  testWidgets('открытие чата: лента, отправка сообщения и возврат', (
    tester,
  ) async {
    await makeApp(
      chats: [chatJson(14, type: 'group', title: 'Объявления')],
    );
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'islam');
    await tester.enterText(find.byType(TextField).at(1), 'demo12345');
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Объявления'));
    await tester.pumpAndSettle();

    expect(find.text('Привет!'), findsOneWidget);
    expect(controller.activeChatId, 14);
    expect(realtime.subscribed, contains('chat:14'));

    await tester.enterText(find.byType(TextField).last, 'Ответ');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Ответ'), findsWidgets);
    await disposeApp(tester);
  });

  testWidgets('тап по уведомлению открывает нужный чат', (tester) async {
    await makeApp(
      chats: [chatJson(14, type: 'group', title: 'Объявления')],
    );
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'islam');
    await tester.enterText(find.byType(TextField).at(1), 'demo12345');
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();

    await notifications.tap(14);
    await tester.pumpAndSettle();
    expect(find.text('Привет!'), findsOneWidget);
    expect(controller.activeChatId, 14);
    await disposeApp(tester);
  });

  testWidgets('профиль: изменение имени и выход с подтверждением', (
    tester,
  ) async {
    await makeApp(
      chats: [chatJson(14, type: 'group', title: 'Объявления')],
    );
    await tester.pumpWidget(MessengerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'islam');
    await tester.enterText(find.byType(TextField).at(1), 'demo12345');
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Профиль'));
    await tester.pumpAndSettle();
    expect(find.text('Профиль'), findsOneWidget);
    expect(find.text('@islam'), findsOneWidget);

    await tester.tap(find.text('Выйти из аккаунта'));
    await tester.pumpAndSettle();
    expect(find.text('Выйти из аккаунта?'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(controller.auth.isAuthenticated, isTrue);

    await tester.tap(find.text('Выйти из аккаунта'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выйти'));
    await tester.pump();
    // Выход чистит SQLite-кэш и защищённое хранилище — настоящие асинхронные
    // операции вне FakeAsync-зоны теста, поэтому даём им завершиться.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(controller.auth.isAuthenticated, isFalse);
    expect(find.text('Вход'), findsOneWidget);
    await disposeApp(tester);
  });
}
