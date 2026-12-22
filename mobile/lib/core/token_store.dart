import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранилище пары токенов.
///
/// В приложении — системное защищённое хранилище Android
/// (flutter_secure_storage: ключи в Android Keystore, данные в
/// EncryptedSharedPreferences). В тестах подменяется памятью.
abstract class TokenStore {
  Future<String?> get access;
  Future<String?> get refresh;
  Future<void> save(String access, String refresh);
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  static const _accessKey = 'messenger.access';
  static const _refreshKey = 'messenger.refresh';

  final FlutterSecureStorage _storage;

  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> get access => _storage.read(key: _accessKey);

  @override
  Future<String?> get refresh => _storage.read(key: _refreshKey);

  @override
  Future<void> save(String access, String refresh) async {
    await _storage.write(key: _accessKey, value: access);
    await _storage.write(key: _refreshKey, value: refresh);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}

/// Вариант для тестов и как аварийный запасной путь: память процесса.
class MemoryTokenStore implements TokenStore {
  String? _access;
  String? _refresh;

  @override
  Future<String?> get access async => _access;

  @override
  Future<String?> get refresh async => _refresh;

  @override
  Future<void> save(String access, String refresh) async {
    _access = access;
    _refresh = refresh;
  }

  @override
  Future<void> clear() async {
    _access = null;
    _refresh = null;
  }
}
