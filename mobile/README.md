# Messenger Mobile

Мобильный клиент Messenger для Android на Flutter: вход и регистрация, список чатов
с непрочитанными, переписка в реальном времени, локальный кэш сообщений и локальные
уведомления. Тот же бэкенд и тот же контракт REST/WebSocket, что у веб- и
десктоп-клиента — отдельного API для мобильного нет.

## Что умеет

- Вход по логину и паролю, регистрация, автопродление JWT (`POST /api/auth/refresh`
  при ответе 401). Токены лежат не в файлах приложения, а в `flutter_secure_storage`
  (Android Keystore / EncryptedSharedPreferences).
- Список чатов: личные диалоги, группы, каналы; счётчик непрочитанных; создание
  личного чата и группы; обновление жестом «потянуть вниз».
- Переписка: история страницами по 50 с подгрузкой вверх при прокрутке, отправка
  с идемпотентным `client_msg_id` (UUID), доставка в реальном времени через
  Centrifugo (каналы `chat:<id>` и `user:<id>`), разделители дней, индикатор
  отсутствия связи.
- Локальный кэш на drift (SQLite): при открытии чат и лента показываются из кэша
  сразу, затем обновляются из сети; без сети доступна уже загруженная история и
  профиль последнего входа.
- Локальные уведомления о сообщениях в закрытых чатах (`flutter_local_notifications`,
  Android 13+ — запрос `POST_NOTIFICATIONS`); тап по уведомлению открывает нужный
  чат, в том числе при холодном старте. Пока открыт сам чат, уведомление не
  показывается и счётчик чата сбрасывается.
- Экран профиля: имя, описание, выход из аккаунта с подтверждением и очисткой
  кэша и токенов.

Чего нет (осознанно, см. PLAN.md): push-уведомлений через FCM в фоне (уведомление
приходит, только пока процесс жив и websocket подключён), поиска, вложений,
iOS-сборки.

## Запуск

Нужны Flutter 3.50+ (Dart 3.14+), Android SDK 36 и JDK 17+ — Android Studio
ставит всё сразу. Дальше:

```powershell
cd mobile
flutter pub get

# эмулятор Android: хост виден как 10.0.2.2
flutter run

# физическое устройство в той же сети: свой адрес хоста
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
```

Адрес API задаётся на этапе сборки через `--dart-define=API_BASE_URL=...`;
по умолчанию это `http://10.0.2.2:8000` (адрес хост-машины из эмулятора).
Для подключения к бэкенду должны работать `python manage.py runserver 0.0.0.0:8000`
и инфраструктура (`docker compose -f infra/docker-compose.yml up -d`) — бэкенд
слушает `127.0.0.1` по умолчанию и из сети/эмулятора будет недоступен.
Демо-аккаунты: `islam` / `demo12345` (см. корневой README).

Release-сборка:

```powershell
flutter build apk --release
# артефакт: build\app\outputs\flutter-apk\app-release.apk
```

> Сейчас release подписывается **debug-ключом** из `android/app/build.gradle.kts` —
> так удобно ставить сборку на устройство без настройки хранилища ключей, но для
> публикации в магазине нужен собственный keystore. Это учебный проект и в стор
> он не выкладывается.

## Как устроено

```
lib/
  main.dart            сборка зависимостей (API, кэш, токены, уведомления)
  app.dart             MaterialApp и разводящий экран по состоянию сессии
  theme.dart           тёмная тема
  core/
    api_client.dart    REST: вход, чаты, сообщения, профиль, токены realtime
    models.dart        User, Chat, Message, страницы истории
    realtime.dart      подключение к Centrifugo и подписки на каналы
    cache.dart         drift-база: чаты, сообщения, профиль (генериется cache.g.dart)
    notifications.dart локальные уведомления и обработка тапа
    token_store.dart   TokenStore: secure storage и память для тестов
    format.dart        форматирование даты/времени
  state/
    app_controller.dart  сессия, bootstrap, logout, уведомления, openChatRequests
    auth_state.dart      вход/регистрация/выход, профиль
    chats_state.dart     список чатов, названия, счётчик непрочитанных
    thread_state.dart    лента чата, отправка, догрузка истории
  screens/             login, register, chats, chat, profile
  ui/widgets.dart      общие мелкие виджеты
```

Навигация — стандартная: стек `Navigator` с именованными маршрутами; состояние —
`ChangeNotifier` без сторонних библиотек управления состоянием. Сервисы
(`ApiClient`, `CacheDatabase`, `TokenStore`, `NotificationService`, `RealtimeClient`)
передаются в `AppController` через конструктор, поэтому в тестах они подменяются
фейками; `RealtimeClient` по умолчанию строится поверх `ApiClient`.

Адрес API, токены и realtime-сокет — общие для всех клиентов:
- `API_BASE_URL` (сборка) + `/api/...`;
- токены: `/api/auth/login` → `access` (15 мин) и `refresh` (30 дней);
- realtime: `/api/realtime/token`, `/api/realtime/subscribe`, каналы
  `user:<user_id>` и `chat:<chat_id>` (конфиг Centrifugo в `infra/centrifugo`).

## Тесты и проверки

```powershell
flutter test           # 44 теста
flutter analyze        # без замечаний
dart format --set-exit-if-changed lib test
```

Тестами покрыты клиент API (ошибки, продление токена, повтор запроса, модели),
кэш, лента сообщений (дедупликация по id, догрузка, отправка), контроллер приложения
(уведомления, открытие чата по тапу, выход) и основные экраны на виджетах
(вход, список чатов, отправка, профиль). Настоящий SQLite в тестах — через
`sqflite_common_ffi`.

CI собирает Android APK на ubuntu-раннере (`android` job в `.github/workflows/ci.yml`):
`flutter analyze`, `flutter test`, `flutter build apk --release`.

## Границы

- Только Android (iOS не собирается и не настраивается).
- Уведомления локальные, без FCM: фоновой доставки нет.
- Вложения, реакции, поиск, редактирование сообщений отсутствуют — как и в веб-клиенте.
- Виртуальная прокрутка не реализована: лента держит загруженные страницы в списке.
