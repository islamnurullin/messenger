import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../ui/widgets.dart';
import 'register_screen.dart';

/// Вход: имя пользователя и пароль. Та же логика, что в вебе: ошибки
/// показываем текстом из API, поле не очищаем.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  String? _error;
  bool _submitting = false;
  bool _obscure = true;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final username = _username.text.trim();
    if (username.isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Введите имя пользователя и пароль.');
      return;
    }
    setState(() {
      _error = null;
      _submitting = true;
    });
    try {
      await widget.controller.login(username, _password.text);
    } catch (err) {
      if (!mounted) return;
      setState(
        () => _error = err is ApiException
            ? err.message
            : 'Не удалось войти. Повторите попытку.',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.chat_bubble_outline,
                    size: 48,
                    color: Palette.accent,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Messenger',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 28),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: AutofillGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Вход',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Используйте имя пользователя и пароль, указанные при регистрации.',
                              style: mutedStyle(context),
                            ),
                            const SizedBox(height: 18),
                            LabeledField(
                              label: 'Имя пользователя',
                              controller: _username,
                              enabled: !_submitting,
                              autofillHints: const [AutofillHints.username],
                              textInputAction: TextInputAction.next,
                              onSubmitted: (_) => _passwordFocus.requestFocus(),
                            ),
                            const SizedBox(height: 14),
                            LabeledField(
                              label: 'Пароль',
                              controller: _password,
                              focusNode: _passwordFocus,
                              obscure: _obscure,
                              enabled: !_submitting,
                              autofillHints: const [AutofillHints.password],
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _submit(),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _submitting
                                    ? null
                                    : () =>
                                          setState(() => _obscure = !_obscure),
                                child: Text(
                                  _obscure
                                      ? 'Показать пароль'
                                      : 'Скрыть пароль',
                                ),
                              ),
                            ),
                            ErrorText(_error),
                            const SizedBox(height: 8),
                            FilledButton(
                              onPressed: _submitting ? null : _submit,
                              child: Text(_submitting ? 'Входим…' : 'Войти'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Нет учётной записи?', style: mutedStyle(context)),
                      TextButton(
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => RegisterScreen(
                                    controller: widget.controller,
                                  ),
                                ),
                              ),
                        child: const Text('Зарегистрироваться'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
