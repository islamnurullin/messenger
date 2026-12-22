import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messenger_mobile/core/cache.dart';
import 'package:messenger_mobile/core/models.dart';

Message _msg(int chatId, int id, int seq, String body, {int senderId = 13}) =>
    Message(
      id: id,
      seq: seq,
      sender: User(
        id: senderId,
        username: 'islam',
        displayName: 'Ислам',
        name: 'Ислам',
        bio: '',
      ),
      body: body,
      createdAt: '2026-12-22T09:${seq.toString().padLeft(2, '0')}:00Z',
    );

Chat _chat(int id, {int unread = 0, int lastSeq = 5}) => Chat(
  id: id,
  type: 'direct',
  title: '',
  lastSeq: lastSeq,
  unread: unread,
  lastReadSeq: lastSeq - unread,
  peer: const User(
    id: 14,
    username: 'alex',
    displayName: 'Алекс',
    name: 'Алекс',
    bio: '',
  ),
  memberCount: 2,
  createdAt: '2026-12-01T10:00:00Z',
  updatedAt: '2026-12-22T09:00:00Z',
);

void main() {
  late CacheDatabase db;

  setUp(() => db = CacheDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('профиль сохраняется и читается, clearAll его удаляет', () async {
    const user = User(
      id: 13,
      username: 'islam',
      displayName: 'Ислам',
      name: 'Ислам',
      bio: 'bio',
    );
    await db.saveProfile(user);
    final loaded = await db.loadProfile(13);
    expect(loaded, isNotNull);
    expect(loaded!.username, 'islam');
    expect(loaded.bio, 'bio');

    await db.clearAll();
    expect(await db.loadProfile(13), isNull);
  });

  test('чаты: replaceChats заменяет список, saveChat — upsert', () async {
    await db.replaceChats([_chat(1, unread: 2), _chat(2)]);
    var list = await db.loadChats();
    expect(list.map((c) => c.id), [1, 2]);
    expect(list.first.unread, 2);
    expect(list.first.peer?.username, 'alex');

    await db.saveChat(_chat(1, unread: 0, lastSeq: 9));
    list = await db.loadChats();
    expect(list.length, 2);
    final updated = list.firstWhere((c) => c.id == 1);
    expect(updated.unread, 0);
    expect(updated.lastSeq, 9);

    // Свежий список с сервера полностью замещает кэш.
    await db.replaceChats([_chat(3)]);
    list = await db.loadChats();
    expect(list.map((c) => c.id), [3]);
  });

  test('сообщения: порядок по seq, дедупликация и подрезка до keep', () async {
    final messages = List.generate(
      5,
      (i) => _msg(7, 100 + i, i + 1, 'm${i + 1}'),
    );
    await db.saveMessages(7, messages, keep: 3);
    final loaded = await db.loadMessages(7);
    expect(loaded.map((m) => m.seq), [3, 4, 5]);
    expect(loaded.first.body, 'm3');

    // Повторное сохранение тех же id не плодит дубли.
    await db.saveMessages(7, messages.sublist(2), keep: 3);
    expect((await db.loadMessages(7)).length, 3);
  });

  test('сообщения разных чатов не смешиваются', () async {
    await db.saveMessages(1, [_msg(1, 1, 1, 'a')]);
    await db.saveMessages(2, [_msg(2, 2, 1, 'b')]);
    expect((await db.loadMessages(1)).single.body, 'a');
    expect((await db.loadMessages(2)).single.body, 'b');
    // Новый id в том же чате с другим seq добавляется.
    await db.saveMessages(1, [_msg(1, 3, 2, 'a2')]);
    expect((await db.loadMessages(1)).map((m) => m.seq), [1, 2]);
  });

  test('hasMore и очистка чата', () async {
    await db.saveMessages(5, [_msg(5, 1, 1, 'x')]);
    await db.saveThreadState(5, hasMore: true);
    expect(await db.loadHasMore(5), isTrue);
    expect(await db.loadHasMore(6), isFalse); // нет записи — false

    await db.clearThread(5);
    expect(await db.loadMessages(5), isEmpty);
    expect(await db.loadHasMore(5), isFalse);
  });
}
