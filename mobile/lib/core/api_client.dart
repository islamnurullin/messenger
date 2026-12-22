import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'token_store.dart';

/// Ошибка API с HTTP-статусом и человекочитаемым текстом.
///
/// Текст берётся из `error.message` / `error.details` бэкенда (см.
/// `apps/common/exceptions.py`), чтобы экран показал «Такое имя уже занято»,
/// а не «HTTP 400».
class ApiException implements Exception {
  ApiException(this.message, this.status);

  final String message;
  final int status;

  bool get isUnauthorized => status == 401;

  @override
  String toString() => message;
}

/// Адрес API.
///
/// Android-эмулятор видит хост-машину как 10.0.2.2, а физическое устройство —
/// по IP в локальной сети. Значение по умолчанию рассчитано на эмулятор;
/// для устройства адрес задаётся при сборке:
/// `flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000`.
const String kApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokens,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String baseUrl;
  final TokenStore tokens;
  final http.Client _http;

  Future<bool>? _refreshing;

  /// Последний известный access — чтобы не ходить в защищённое хранилище
  /// (оно медленное) на каждый запрос.
  String? _accessCache;

  void _rememberAccess(String? value) => _accessCache = value;

  Future<void> _loadAccess() async {
    _accessCache ??= await tokens.access;
  }

  /// Обновляет access по refresh. Параллельные 401 ждут один общий запрос:
  /// иначе десять запросов одновременно дёрнут refresh, и часть получит
  /// 401 повторно (в вебе это та же логика в api/client.ts).
  Future<bool> _refreshAccess() async {
    final refresh = await tokens.refresh;
    if (refresh == null || refresh.isEmpty) return false;

    _refreshing ??= () async {
      try {
        final response = await _http
            .post(
              Uri.parse('$baseUrl/api/auth/refresh'),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({'refresh': refresh}),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          await tokens.clear();
          _rememberAccess(null);
          return false;
        }
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final access = data['access'] as String;
        // Refresh-токен остаётся прежним — бэкенд его не ротирует.
        await tokens.save(access, refresh);
        _rememberAccess(access);
        return true;
      } catch (_) {
        return false;
      } finally {
        _refreshing = null;
      }
    }();

    return _refreshing!;
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool skipAuthRetry = false,
  }) async {
    await _loadAccess();

    Uri uri = Uri.parse('$baseUrl$path');
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(
        queryParameters: query.map((k, v) => MapEntry(k, v.toString())),
      );
    }

    Future<http.Response> doRequest() {
      // Берём поле каждый раз: после refresh в этом же вызове токен новый.
      final access = _accessCache;
      final headers = <String, String>{
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        if (access != null && access.isNotEmpty)
          'Authorization': 'Bearer $access',
      };
      final encoded = body == null ? null : jsonEncode(body);
      switch (method) {
        case 'GET':
          return _http.get(uri, headers: headers);
        case 'POST':
          return _http.post(uri, headers: headers, body: encoded);
        case 'PATCH':
          return _http.patch(uri, headers: headers, body: encoded);
        case 'DELETE':
          return _http.delete(uri, headers: headers, body: encoded);
        default:
          throw ArgumentError.value(method, 'method');
      }
    }

    Future<http.Response> send() async {
      try {
        return await doRequest().timeout(const Duration(seconds: 20));
      } on SocketException {
        throw ApiException('Нет соединения с сервером. Проверьте интернет.', 0);
      } on http.ClientException {
        // package:http пакует SocketException в ClientException.
        throw ApiException('Нет соединения с сервером. Проверьте интернет.', 0);
      } on TimeoutException {
        throw ApiException('Сервер не отвечает. Попробуйте ещё раз.', 0);
      }
    }

    var response = await send();

    if (response.statusCode == 401 && !skipAuthRetry) {
      final refresh = await tokens.refresh;
      if (refresh != null && refresh.isNotEmpty) {
        if (await _refreshAccess()) {
          response = await send();
        }
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(_parseError(response), response.statusCode);
    }
    if (response.statusCode == 204 || response.body.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  String _parseError(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      final error = body is Map<String, dynamic> ? body['error'] : null;
      if (error is Map<String, dynamic>) {
        final details = error['details'];
        // Ошибки полей приходят словарём {"username": ["занято"]} — показываем
        // первую, иначе пользователь видит общее «Ошибка запроса».
        if (details is Map<String, dynamic>) {
          for (final value in details.values) {
            if (value is List && value.isNotEmpty) {
              return value.first.toString();
            }
            if (value is String) return value;
          }
        } else if (details is List && details.isNotEmpty) {
          return details.first.toString();
        }
        final message = error['message'];
        if (message is String && message.isNotEmpty) return message;
      }
    } catch (_) {
      // не JSON — ниже отдадим HTTP-код
    }
    return 'Ошибка запроса (HTTP ${response.statusCode})';
  }

  // --- Авторизация ---

  Future<AuthResponse> login(String username, String password) async {
    final data = await _send(
      'POST',
      '/api/auth/login',
      body: {'username': username, 'password': password},
      skipAuthRetry: true,
    );
    return AuthResponse.fromJson(data as Map<String, dynamic>);
  }

  Future<AuthResponse> register({
    required String username,
    required String password,
    String displayName = '',
  }) async {
    final data = await _send(
      'POST',
      '/api/auth/register',
      body: {
        'username': username,
        'password': password,
        'display_name': displayName,
      },
      skipAuthRetry: true,
    );
    return AuthResponse.fromJson(data as Map<String, dynamic>);
  }

  Future<void> persistTokens(AuthResponse auth) async {
    await tokens.save(auth.access, auth.refresh);
    _rememberAccess(auth.access);
  }

  Future<void> forgetTokens() async {
    _rememberAccess(null);
    await tokens.clear();
  }

  Future<User> me() async {
    final data = await _send('GET', '/api/me');
    return User.fromJson(data as Map<String, dynamic>);
  }

  Future<User> updateMe({String? displayName, String? bio}) async {
    final data = await _send(
      'PATCH',
      '/api/me',
      body: {'display_name': ?displayName, 'bio': ?bio},
    );
    return User.fromJson(data as Map<String, dynamic>);
  }

  // --- Чаты и сообщения ---

  Future<List<Chat>> chats() async {
    final data = await _send('GET', '/api/chats');
    return (data as List<dynamic>)
        .map((e) => Chat.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Chat> createDirectChat(String username) async {
    final data = await _send(
      'POST',
      '/api/chats',
      body: {'type': 'direct', 'username': username},
    );
    return Chat.fromJson(data as Map<String, dynamic>);
  }

  Future<Chat> createGroupChat({
    required String title,
    required List<String> usernames,
  }) async {
    final data = await _send(
      'POST',
      '/api/chats',
      body: {'type': 'group', 'title': title, 'usernames': usernames},
    );
    return Chat.fromJson(data as Map<String, dynamic>);
  }

  Future<Chat> chat(int id) async {
    final data = await _send('GET', '/api/chats/$id');
    return Chat.fromJson(data as Map<String, dynamic>);
  }

  Future<List<ChatMember>> chatMembers(int id) async {
    final data = await _send('GET', '/api/chats/$id/members');
    return (data as List<dynamic>)
        .map((e) => ChatMember.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ChatMember> addChatMember(int id, String username) async {
    final data = await _send(
      'POST',
      '/api/chats/$id/members',
      body: {'username': username},
    );
    return ChatMember.fromJson(data as Map<String, dynamic>);
  }

  Future<MarkReadResult> markRead(int id, int lastReadSeq) async {
    final data = await _send(
      'POST',
      '/api/chats/$id/read',
      body: {'last_read_seq': lastReadSeq},
    );
    return MarkReadResult.fromJson(data as Map<String, dynamic>);
  }

  Future<MessagesPage> messages(int id, {int? before, int? limit}) async {
    final data = await _send(
      'GET',
      '/api/chats/$id/messages',
      query: {'before': ?before, 'limit': ?limit},
    );
    return MessagesPage.fromJson(data as Map<String, dynamic>);
  }

  /// Отправка. `clientMsgId` генерирует клиент: без него ретрай после обрыва
  /// связи оставит в переписке два одинаковых сообщения (бэкенд вернёт уже
  /// сохранённое по повторному id).
  Future<Message> sendMessage(int id, String body, String clientMsgId) async {
    final data = await _send(
      'POST',
      '/api/chats/$id/messages',
      body: {'body': body, 'client_msg_id': clientMsgId},
    );
    return Message.fromJson(data as Map<String, dynamic>);
  }

  // --- Realtime ---

  Future<RealtimeToken> realtimeToken() async {
    final data = await _send('POST', '/api/realtime/token');
    return RealtimeToken.fromJson(data as Map<String, dynamic>);
  }

  Future<String> subscriptionToken(String channel) async {
    final data = await _send(
      'POST',
      '/api/realtime/subscribe',
      body: {'channel': channel},
    );
    return (data as Map<String, dynamic>)['token'] as String;
  }

  void close() => _http.close();
}
