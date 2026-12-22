import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messenger_mobile/core/cache.dart';
import 'package:messenger_mobile/core/realtime.dart';
import 'package:messenger_mobile/core/token_store.dart';
import 'package:messenger_mobile/state/app_controller.dart';

import 'helpers.dart';

void main() {
  late CacheDatabase cache;
  late MemoryTokenStore tokens;
  late FakeNotifications notifications;
  late FakeRealtime realtime;
  late AppController controller;

  Future<void> setUpController({
    List<Map<String, dynamic>>? chats,
    Map<String, dynamic>? Function(String path)? extra,
  }) async {
    cache = CacheDatabase(NativeDatabase.memory());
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
      if (path == '/api/chats/14/messages') {
        return jsonResponse(pageJson([messageJson(1, 1, 'привет')]));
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
  }

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  test('вход поднимает сессию, список чатов и подписку user:<id>', () async {
    await setUpController(chats: [chatJson(1, title: 'Общие')]);
    await controller.login('islam', 'demo12345');
    expect(controller.auth.isAuthenticated, isTrue);
    expect(controller.auth.user!.id, 13);
    expect(controller.chats.items.single.title, 'Общие');
    expect(realtime.subscribed, contains('user:13'));
    expect(notifications.permissionRequests, 1);
  });

  test(
    'событие user-канала для неоткрытого чата → уведомление и unread+1',
    () async {
      await setUpController(
        chats: [
          chatJson(
            14,
            title: 'Объявления',
            peer: userJson(14, 'alex', displayName: 'Алекс'),
          ),
        ],
      );
      await controller.login('islam', 'demo12345');
      realtime.emit(
        const UserMessageEvent(chatId: 14, seq: 5, body: 'Новое сообщение'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifications.shown.length, 1);
      expect(notifications.shown.single.chatId, 14);
      expect(notifications.shown.single.title, 'Алекс');
      expect(notifications.shown.single.body, 'Новое сообщение');
      expect(controller.chats.byId(14)!.unread, 1);
    },
  );

  test('открытый чат не показывает уведомление', () async {
    await setUpController(chats: [chatJson(14, title: 'Объявления')]);
    await controller.login('islam', 'demo12345');
    controller.setActiveChat(14);
    realtime.emit(const UserMessageEvent(chatId: 14, seq: 5, body: 'привет'));
    await Future<void>.delayed(Duration.zero);
    expect(notifications.shown, isEmpty);
    expect(notifications.cancelled, contains(14));
  });

  test(
    'чат не из списка: заголовок «Чат #id», список перечитывается',
    () async {
      await setUpController(chats: const []);
      await controller.login('islam', 'demo12345');
      realtime.emit(const UserMessageEvent(chatId: 99, seq: 1, body: ''));
      await Future<void>.delayed(Duration.zero);
      expect(notifications.shown.single.title, 'Чат #99');
      expect(notifications.shown.single.body, 'Новое сообщение');
    },
  );

  test(
    'тап по уведомлению шлёт openChatRequests (или копится до входа)',
    () async {
      await setUpController(chats: [chatJson(14)]);
      final opened = <int>[];
      final sub = controller.openChatRequests.listen(opened.add);
      // До входа — запрос откладывается.
      controller.openChatFromNotification(14);
      expect(opened, isEmpty);
      await controller.login('islam', 'demo12345');
      // После входа отложенный чат не теряется.
      expect(controller.takePendingChat(), 14);
      expect(controller.takePendingChat(), isNull);

      await notifications.tap(14);
      await Future<void>.delayed(Duration.zero);
      expect(opened, [14]);

      // Тот же чат уже активен — повторно не открываем.
      controller.setActiveChat(14);
      await notifications.tap(14);
      await Future<void>.delayed(Duration.zero);
      expect(opened, [14]);
      await sub.cancel();
    },
  );

  test('выход отключает realtime и очищает кэш', () async {
    await setUpController(chats: [chatJson(1)]);
    await controller.login('islam', 'demo12345');
    await controller.logout();
    expect(controller.auth.isAuthenticated, isFalse);
    expect(controller.chats.items, isEmpty);
    expect(realtime.connectedToServer, isFalse);
    expect(await cache.loadChats(), isEmpty);
    expect(await tokens.access, isNull);
  });

  test('bootstrap восстанавливает сессию по сохранённым токенам', () async {
    await setUpController(chats: [chatJson(1)]);
    await tokens.save('access', 'refresh');
    await controller.bootstrap();
    expect(controller.auth.isAuthenticated, isTrue);
    expect(controller.chats.items.single.id, 1);
  });
}
