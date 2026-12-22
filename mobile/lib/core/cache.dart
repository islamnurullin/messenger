import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'models.dart';

part 'cache.g.dart';

/// Локальный кэш (SQLite через drift).
///
/// Кэшируем ровно то, что нужно, чтобы приложение открывалось без сети:
/// последний профиль, список чатов и последние сообщения каждого чата.
/// Правда — на сервере: после восстановления связи чаты перезапрашиваются,
/// а сообщения дедуплицируются по серверному id (как в вебе).
@DataClassName('CachedChat')
class CachedChats extends Table {
  IntColumn get id => integer()();
  TextColumn get type => text()();
  TextColumn get title => text()();
  IntColumn get lastSeq => integer()();
  IntColumn get unread => integer()();
  IntColumn get lastReadSeq => integer()();
  IntColumn get memberCount => integer()();
  TextColumn get peerJson => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CachedMessage')
class CachedMessages extends Table {
  IntColumn get id => integer()();
  IntColumn get chatId => integer()();
  IntColumn get seq => integer()();
  TextColumn get senderJson => text().nullable()();
  TextColumn get body => text()();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {chatId, seq},
  ];
}

@DataClassName('CachedThreadState')
class CachedThreadStates extends Table {
  IntColumn get chatId => integer()();
  BoolColumn get hasMore => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {chatId};
}

/// Профиль пользователя, последний раз подтверждённый сервером. Нужен, чтобы
/// после перезапуска без сети войти в приложение со своим списком чатов,
/// а не упереться в экран входа.
@DataClassName('CachedProfile')
class CachedProfiles extends Table {
  IntColumn get id => integer()();
  TextColumn get json => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [CachedChats, CachedMessages, CachedThreadStates, CachedProfiles],
)
class CacheDatabase extends _$CacheDatabase {
  CacheDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'messenger_cache'));

  @override
  int get schemaVersion => 1;

  Future<void> clearAll() async {
    await transaction(() async {
      await delete(cachedMessages).go();
      await delete(cachedThreadStates).go();
      await delete(cachedChats).go();
      await delete(cachedProfiles).go();
    });
  }

  Future<void> saveProfile(User user) async {
    await into(cachedProfiles).insertOnConflictUpdate(
      CachedProfile(id: user.id, json: jsonEncode(user.toJson())),
    );
  }

  Future<User?> loadProfile(int id) async {
    final row = await (select(
      cachedProfiles,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    try {
      return User.fromJson(jsonDecode(row.json) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveChats(List<Chat> chats) async {
    await batch((b) {
      b.insertAllOnConflictUpdate(cachedChats, chats.map(_chatCompanion));
    });
  }

  /// Заменяет локальный список серверным целиком: чаты, из которых вышли,
  /// не должны оставаться в кэше.
  Future<void> replaceChats(List<Chat> chats) async {
    await transaction(() async {
      await delete(cachedChats).go();
      await batch((b) {
        b.insertAllOnConflictUpdate(cachedChats, chats.map(_chatCompanion));
      });
    });
  }

  Future<void> saveChat(Chat chat) async {
    await into(cachedChats).insertOnConflictUpdate(_chatCompanion(chat));
  }

  Future<List<Chat>> loadChats() async {
    final rows = await (select(
      cachedChats,
    )..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).get();
    return rows.map(_chatFromRow).toList();
  }

  Future<Chat?> loadChat(int id) async {
    final row = await (select(
      cachedChats,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _chatFromRow(row);
  }

  /// Сохраняет сообщения чата. Храним не всю переписку, а хвост: последние
  /// [keep] сообщений — этого достаточно для мгновенного открытия чата.
  Future<void> saveMessages(
    int chatId,
    List<Message> messages, {
    int keep = 200,
  }) async {
    if (messages.isEmpty) return;
    await batch((b) {
      b.insertAllOnConflictUpdate(
        cachedMessages,
        messages.map(
          (m) => CachedMessage(
            id: m.id,
            chatId: chatId,
            seq: m.seq,
            senderJson: m.sender == null
                ? null
                : jsonEncode(m.sender!.toJson()),
            body: m.body,
            createdAt: m.createdAt,
          ),
        ),
      );
    });
    final all =
        await (select(cachedMessages)
              ..where((t) => t.chatId.equals(chatId))
              ..orderBy([(t) => OrderingTerm.desc(t.seq)]))
            .get();
    if (all.length > keep) {
      final drop = all.skip(keep).map((r) => r.id).toList();
      await (delete(cachedMessages)..where((t) => t.id.isIn(drop))).go();
    }
  }

  Future<List<Message>> loadMessages(int chatId, {int limit = 100}) async {
    final rows =
        await (select(cachedMessages)
              ..where((t) => t.chatId.equals(chatId))
              ..orderBy([(t) => OrderingTerm.desc(t.seq)])
              ..limit(limit))
            .get();
    return rows.reversed.map(_messageFromRow).toList();
  }

  Future<void> saveThreadState(int chatId, {required bool hasMore}) async {
    await into(cachedThreadStates).insertOnConflictUpdate(
      CachedThreadState(chatId: chatId, hasMore: hasMore),
    );
  }

  Future<bool> loadHasMore(int chatId) async {
    final row = await (select(
      cachedThreadStates,
    )..where((t) => t.chatId.equals(chatId))).getSingleOrNull();
    return row?.hasMore ?? false;
  }

  Future<void> clearThread(int chatId) async {
    await (delete(cachedMessages)..where((t) => t.chatId.equals(chatId))).go();
    await (delete(
      cachedThreadStates,
    )..where((t) => t.chatId.equals(chatId))).go();
  }

  Insertable<CachedChat> _chatCompanion(Chat chat) =>
      CachedChatsCompanion.insert(
        id: Value(chat.id),
        type: chat.type,
        title: chat.title,
        lastSeq: chat.lastSeq,
        unread: chat.unread,
        lastReadSeq: chat.lastReadSeq,
        memberCount: chat.memberCount,
        peerJson: Value(
          chat.peer == null ? null : jsonEncode(chat.peer!.toJson()),
        ),
        createdAt: chat.createdAt,
        updatedAt: chat.updatedAt,
      );

  Chat _chatFromRow(CachedChat row) => Chat(
    id: row.id,
    type: row.type,
    title: row.title,
    lastSeq: row.lastSeq,
    unread: row.unread,
    lastReadSeq: row.lastReadSeq,
    peer: row.peerJson == null
        ? null
        : User.fromJson(jsonDecode(row.peerJson!) as Map<String, dynamic>),
    memberCount: row.memberCount,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  Message _messageFromRow(CachedMessage row) => Message(
    id: row.id,
    seq: row.seq,
    sender: row.senderJson == null
        ? null
        : User.fromJson(jsonDecode(row.senderJson!) as Map<String, dynamic>),
    body: row.body,
    createdAt: row.createdAt,
  );
}
