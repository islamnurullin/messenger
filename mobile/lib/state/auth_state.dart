import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/cache.dart';
import '../core/models.dart';
import '../core/token_store.dart';

/// Состояние сессии: кто вошёл и можно ли уже строить маршруты.
///
/// Как и в веб-клиенте: сначала пробуем восстановить access по сохранённым
/// токенам (GET /api/me, при 401 клиент сам обновит access). Если сети нет,
/// но в локальном кэше есть последний профиль, впускаем в приложение —
/// правда всё равно на сервере, и данные подтянутся при связи.
class AuthState extends ChangeNotifier {
  AuthState({
    required this.api,
    required this.cache,
    required this.tokens,
    this.useOfflineProfile = true,
  });

  final ApiClient api;
  final CacheDatabase cache;
  final TokenStore tokens;
  final bool useOfflineProfile;

  User? _user;
  bool _ready = false;
  bool _loading = false;

  User? get user => _user;
  bool get ready => _ready;
  bool get loading => _loading;
  bool get isAuthenticated => _user != null;

  Future<void> load() async {
    if (_ready) return;
    _loading = true;
    notifyListeners();
    try {
      final access = await tokens.access;
      final refresh = await tokens.refresh;
      if (access == null && refresh == null) {
        _user = null;
        return;
      }
      // Профиль мог остаться в кэше от прошлого входа под этим же токеном.
      // Достаём его, только если сервер недоступен — иначе всё решает он.
      try {
        _user = await api.me();
        await cache.saveProfile(_user!);
      } on ApiException catch (e) {
        if (e.isUnauthorized) {
          _user = null;
          await tokens.clear();
        } else if (useOfflineProfile) {
          final cached = await _loadCachedProfile();
          if (cached != null) {
            _user = cached;
          } else {
            _user = null;
          }
        }
      }
    } finally {
      _loading = false;
      _ready = true;
      notifyListeners();
    }
  }

  Future<User?> _loadCachedProfile() async {
    // В кэше держим ровно один профиль: он полностью очищается при входе
    // другим пользователем и при выходе. Поэтому профиль из кэша заведомо
    // принадлежит владельцу сохранённых токенов.
    final rows = await cache.select(cache.cachedProfiles).get();
    if (rows.isEmpty) return null;
    try {
      return await cache.loadProfile(rows.first.id);
    } catch (_) {
      return null;
    }
  }

  Future<void> login(String username, String password) async {
    final result = await api.login(username.trim(), password);
    await _apply(result);
  }

  Future<void> register(
    String username,
    String password,
    String displayName,
  ) async {
    final result = await api.register(
      username: username.trim(),
      password: password,
      displayName: displayName.trim(),
    );
    await _apply(result);
  }

  Future<void> _apply(AuthResponse result) async {
    await api.persistTokens(result);
    _user = result.user;
    await cache.clearAll();
    await cache.saveProfile(result.user);
    _ready = true;
    notifyListeners();
  }

  Future<void> updateProfile({String? displayName, String? bio}) async {
    final next = await api.updateMe(displayName: displayName, bio: bio);
    _user = next;
    await cache.saveProfile(next);
    notifyListeners();
  }

  Future<void> logout() async {
    _user = null;
    await api.forgetTokens();
    await tokens.clear();
    await cache.clearAll();
    notifyListeners();
  }

  /// Выход из аккаунта без очистки кэша (например, сервер ответил 401 и
  /// обновить токен не удалось).
  Future<void> expire() async {
    _user = null;
    await api.forgetTokens();
    await tokens.clear();
    notifyListeners();
  }
}
