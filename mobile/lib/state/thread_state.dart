import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/cache.dart';
import '../core/models.dart';

/// Лента одного чата.
///
/// Держит сообщения в памяти по возрастанию seq и умеет догружать историю
/// назад. Ключевое правило то же, что в вебе: **все вставки идут по seq**, а
/// не по порядку прихода. Событие из websocket может прийти раньше ответа
/// REST (или наоборот), и наивный `add` показал бы сообщения не по порядку.
///
/// При открытии чат сначала показывается из локального кэша, затем
/// заменяется свежей страницей с сервера. Без сети остаётся кэш, а экран
/// помечает ленту как «нет связи».
class ThreadState extends ChangeNotifier {
  ThreadState({
    required this.api,
    required this.cache,
    required this.chatId,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final ApiClient api;
  final CacheDatabase cache;
  final int chatId;
  final Uuid _uuid;

  List<Message> _messages = [];
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _loading = true;
  bool _loadedFromNetwork = false;
  String? _error;
  bool _sending = false;
  String? _sendError;
  bool _disposed = false;

  List<Message> get messages => List.unmodifiable(_messages);
  bool get hasMore => _hasMore;
  bool get loadingMore => _loadingMore;
  bool get loading => _loading;
  bool get loadedFromNetwork => _loadedFromNetwork;
  String? get error => _error;
  bool get sending => _sending;
  String? get sendError => _sendError;

  Future<void> load() async {
    _loading = true;
    _error = null;
    notifyListeners();
    // 1. То, что уже есть локально: чат открывается мгновенно.
    try {
      final cached = await cache.loadMessages(chatId);
      if (cached.isNotEmpty) {
        _messages = cached;
        _hasMore = await cache.loadHasMore(chatId);
        _notify();
      }
    } catch (_) {
      // кэш — оптимизация, его ошибка не должна мешать сетевой загрузке
    }
    // 2. Свежая страница с сервера. Сливаем с тем, что уже показано: в кэше
    // могут быть более старые сообщения, которых нет в последней странице.
    try {
      final page = await api.messages(chatId);
      for (final message in page.messages) {
        _insert(message);
      }
      _hasMore = page.hasMore;
      _loading = false;
      _loadedFromNetwork = true;
      _error = null;
      await _persist();
      _notify();
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      _notify();
      if (e.isUnauthorized) rethrow;
    }
  }

  /// Перечитать последнюю страницу (после переподключения realtime).
  Future<void> refresh() async {
    if (_disposed) return;
    try {
      final page = await api.messages(chatId);
      if (page.messages.isEmpty && _messages.isNotEmpty) {
        // На сервере истории нет (сообщения удалены или чат другой версии) —
        // не затираем только что показанное пустотой при гонке.
        return;
      }
      // Сливаем, а не заменяем: между началом запроса и ответом могло прийти
      // websocket-событие, которого в этой странице ещё нет.
      for (final message in page.messages) {
        _insert(message);
      }
      _hasMore = page.hasMore;
      _loadedFromNetwork = true;
      _error = null;
      await _persist();
      _notify();
    } on ApiException catch (e) {
      _error = e.message;
      _notify();
    }
  }

  /// Вставка сообщения с сохранением порядка по seq и дедупликацией по id.
  void insert(Message message) {
    final changed = _insert(message);
    if (!changed) return;
    notifyListeners();
    _persist();
  }

  bool _insert(Message message) {
    if (_messages.any((m) => m.id == message.id)) return false;
    var low = 0;
    var high = _messages.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_messages[mid].seq < message.seq) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    _messages = [
      ..._messages.sublist(0, low),
      message,
      ..._messages.sublist(low),
    ];
    return true;
  }

  Future<void> loadOlder() async {
    if (!_hasMore || _loadingMore || _messages.isEmpty) return;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await api.messages(chatId, before: _messages.first.seq);
      final existing = _messages.map((m) => m.id).toSet();
      final fresh = page.messages
          .where((m) => !existing.contains(m.id))
          .toList();
      _messages = [...fresh, ..._messages];
      _hasMore = page.hasMore;
      _error = null;
      await _persist();
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      _loadingMore = false;
      _notify();
    }
  }

  /// Отправляет текст. Возвращает отправленное сообщение или null при ошибке.
  ///
  /// В отличие от веба, здесь текст остаётся в DraftStore экрана до успеха:
  /// состояние ленты не обязано знать о поле ввода.
  Future<Message?> send(String body) async {
    final text = body.trim();
    if (text.isEmpty || _sending) return null;
    _sending = true;
    _sendError = null;
    _notify();
    try {
      final message = await api.sendMessage(chatId, text, _uuid.v4());
      _insert(message);
      _sendError = null;
      await _persist();
      return message;
    } on ApiException catch (e) {
      _sendError = e.message;
      return null;
    } finally {
      _sending = false;
      _notify();
    }
  }

  void clearSendError() {
    if (_sendError == null) return;
    _sendError = null;
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      await cache.saveMessages(
        chatId,
        _messages.take(_messages.length).toList(),
      );
      await cache.saveThreadState(chatId, hasMore: _hasMore);
    } catch (_) {
      // кэш — только оптимизация
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
