import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/cache.dart';
import '../core/models.dart';

/// Список чатов и счётчики непрочитанного.
///
/// Сценарий без сети: показываем то, что лежит в кэше, и держим ошибку
/// загрузки, чтобы экран мог сказать «нет связи». Как только сервер
/// ответил, кэш заменяется его списком — он источник правды.
class ChatsState extends ChangeNotifier {
  ChatsState({required this.api, required this.cache});

  final ApiClient api;
  final CacheDatabase cache;

  List<Chat> _items = [];
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  bool _offlineFromCache = false;

  List<Chat> get items => List.unmodifiable(_items);
  bool get loading => _loading;
  bool get loaded => _loaded;
  String? get error => _error;
  bool get offlineFromCache => _offlineFromCache;

  int get totalUnread => _items.fold(0, (sum, chat) => sum + chat.unread);

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    if (_loading) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final fresh = await api.chats();
      _items = fresh;
      _loaded = true;
      _offlineFromCache = false;
      await cache.replaceChats(fresh);
    } on ApiException catch (e) {
      _error = e.message;
      if (_items.isEmpty) {
        final cached = await cache.loadChats();
        if (cached.isNotEmpty) {
          _items = cached;
          _offlineFromCache = true;
        }
      }
      if (e.isUnauthorized) rethrow;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Подставляет свежие данные чата в список, не перезапрашивая весь список.
  void upsert(Chat chat) {
    final index = _items.indexWhere((c) => c.id == chat.id);
    if (index == -1) {
      _items = [chat, ..._items];
    } else {
      _items = [..._items]..[index] = chat;
    }
    notifyListeners();
    _persist(chat);
  }

  /// Обновляет чат на месте, если он уже в списке. Возвращает обновлённую
  /// версию, чтобы экран чата мог держать синхронное состояние.
  Chat? update(int chatId, Chat Function(Chat chat) change) {
    final index = _items.indexWhere((c) => c.id == chatId);
    if (index == -1) return null;
    final next = change(_items[index]);
    _items = [..._items]..[index] = next;
    notifyListeners();
    _persist(next);
    return next;
  }

  Chat? byId(int id) {
    for (final chat in _items) {
      if (chat.id == id) return chat;
    }
    return null;
  }

  void reset() {
    _items = [];
    _loaded = false;
    _error = null;
    _offlineFromCache = false;
    notifyListeners();
  }

  Future<void> _persist(Chat chat) async {
    // Ошибка записи кэша не должна ломать UI: свежие данные уже на экране,
    // а без кэша приложение просто загрузится из сети в следующий раз.
    try {
      await cache.saveChat(chat);
    } catch (_) {
      // намеренно тихо
    }
  }
}

String chatTitle(Chat chat) {
  if (chat.isDirect) return chat.peer?.name ?? 'Диалог';
  return chat.title.trim().isEmpty ? 'Без названия' : chat.title;
}

String chatSubtitle(Chat chat) {
  if (chat.isDirect) return '@${chat.peer?.username ?? '—'}';
  final noun = chat.type == 'channel' ? 'подписчик' : 'участник';
  final few = '$nounа';
  final many = '$nounов';
  return '${chat.memberCount} ${_plural(chat.memberCount, noun, few, many)}';
}

String _plural(int n, String one, String few, String many) {
  final mod100 = n % 100;
  final mod10 = n % 10;
  if (mod10 == 1 && mod100 != 11) return one;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
  return many;
}
