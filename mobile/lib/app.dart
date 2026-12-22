import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'screens/chat_screen.dart';
import 'screens/chats_screen.dart';
import 'screens/login_screen.dart';
import 'state/app_controller.dart';
import 'theme.dart';

/// Корень приложения. Слушает сессию и показывает либо экран входа, либо
/// список чатов; навигация по чатам и профилю — обычный Navigator.push.
class MessengerApp extends StatefulWidget {
  const MessengerApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<MessengerApp> createState() => _MessengerAppState();
}

class _MessengerAppState extends State<MessengerApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<int>? _openChatSub;
  bool _bootstrapped = false;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (!_bootstrapped) {
      _bootstrapped = true;
      // bootstrap идемпотентен; ошибки загрузки сессии уже обрабатываются
      // внутри, здесь только страховка от необработанного Future.
      c.bootstrap().catchError((_) {});
    }
    _openChatSub = c.openChatRequests.listen(_openChat);
  }

  @override
  void dispose() {
    _openChatSub?.cancel();
    super.dispose();
  }

  void _openChat(int chatId) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null || !c.auth.isAuthenticated) return;
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(controller: c, chatId: chatId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Messenger',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      theme: buildMessengerTheme(),
      home: _AuthGate(controller: c, navigatorKey: _navigatorKey),
    );
  }
}

class _AuthGate extends StatefulWidget {
  const _AuthGate({required this.controller, required this.navigatorKey});

  final AppController controller;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  bool _wasAuthenticated = false;

  @override
  void initState() {
    super.initState();
    widget.controller.auth.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    widget.controller.auth.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    final isAuthenticated = widget.controller.auth.isAuthenticated;
    if (_wasAuthenticated && !isAuthenticated) {
      // Выход/истечение сессии: закрываем все экраны поверх шлюза, иначе
      // останется открытым чат уже разлогиненного пользователя.
      widget.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    final justLoggedIn = !_wasAuthenticated && isAuthenticated;
    _wasAuthenticated = isAuthenticated;
    if (justLoggedIn) {
      final pending = widget.controller.takePendingChat();
      if (pending != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.navigatorKey.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  ChatScreen(controller: widget.controller, chatId: pending),
            ),
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller.auth,
      builder: (context, _) {
        if (!controller.auth.ready) {
          return const _Splash();
        }
        if (!controller.auth.isAuthenticated) {
          return LoginScreen(controller: controller);
        }
        return ChatsScreen(controller: controller);
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline, size: 48, color: Palette.accent),
            SizedBox(height: 16),
            Text('Messenger'),
            SizedBox(height: 16),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
        ),
      ),
    );
  }
}
