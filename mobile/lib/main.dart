import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/api_client.dart';
import 'core/cache.dart';
import 'core/notifications.dart';
import 'core/token_store.dart';
import 'state/app_controller.dart';

/// Точка сборки зависимостей: здесь (и только здесь) создаются настоящие
/// клиенты — API, SQLite-кэш, защищённое хранилище, уведомления. Экраны и
/// тесты получают уже собранный [AppController].
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MessengerApp(controller: buildController()));
}

AppController buildController() {
  final tokens = SecureTokenStore();
  return AppController(
    api: ApiClient(baseUrl: kApiBaseUrl, tokens: tokens),
    cache: openCache(),
    tokens: tokens,
    notifications: NotificationService(),
  );
}

/// На Android — база drift в каталоге приложений, на остальных платформах
/// (desktop-сборка для отладки, тесты на хосте) — файл SQLite через FFI.
CacheDatabase openCache() {
  final QueryExecutor executor;
  if (!kIsWeb && Platform.isAndroid) {
    executor = driftDatabase(name: 'messenger_cache');
  } else {
    final dir = Directory.systemTemp.createTempSync('messenger_cache_');
    executor = NativeDatabase.createInBackground(
      File('${dir.path}/cache.sqlite'),
    );
  }
  return CacheDatabase(executor);
}

CacheDatabase buildCacheForTests() => CacheDatabase(NativeDatabase.memory());
