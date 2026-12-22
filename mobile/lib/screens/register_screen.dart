import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../ui/widgets.dart';

/// Регистрация. Правила имени те же, что в RegisterSerializer бэкенда и в
/// веб-форме: от 3 до 32 символов, латиница, цифры, подчёркивание.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  static final _usernameRe = RegExp(r'^[A-Za-z0-9_]{3,32}$');

  final _username = TextEditingController();
  final _displayName = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _username.dispose();
    _displayName.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? get _usernameError {
    final value = _username.text.trim();
    if (value.isEmpty) return null;
    if (!_usernameRe.hasMatch(value)) {
      return 'От 3 до 32 символов: латиница, цифры, подчёркивание';
    }
    return null;
  }

  String? get _confirmError {
    if (_confirm.text.isEmpty || _confirm.text == _password.text) return null;
    return 'Пароли не совпадают';
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _error = null);
    final username = _username.text.trim();
    if (username.isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Заполните обязательные поля.');
      return;
    }
    if (_usernameError != null) return;
    if (_confirm.text != _password.text) {
      setState(() => _error = 'Пароли не совпадают');
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.controller.register(
        username,
        _password.text,
        _displayName.text.trim(),
      );
      if (!mounted) return;
      // Регистрация сразу авторизует — возвращаемся к шлюзу, который покажет
      // список чатов.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (err) {
      if (!mounted) return;
      setState(
        () => _error = err is ApiException
            ? err.message
            : 'Не удалось зарегистрироваться. Повторите позже.',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Регистрация')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Имя пользователя понадобится для входа, поменять его потом нельзя.',
                    style: mutedStyle(context),
                  ),
                  const SizedBox(height: 18),
                  LabeledField(
                    label: 'Имя пользователя',
                    controller: _username,
                    hint: 'например, alice',
                    enabled: !_submitting,
                    autofillHints: const [AutofillHints.newUsername],
                    errorText: _usernameError,
                  ),
                  const SizedBox(height: 14),
                  LabeledField(
                    label: 'Отображаемое имя',
                    controller: _displayName,
                    hint: 'Необязательно',
                    enabled: !_submitting,
                    autofillHints: const [AutofillHints.name],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Необязательно. Так вас увидят в чатах.',
                    style: mutedStyle(context),
                  ),
                  const SizedBox(height: 14),
                  LabeledField(
                    label: 'Пароль',
                    controller: _password,
                    obscure: true,
                    enabled: !_submitting,
                    autofillHints: const [AutofillHints.newPassword],
                  ),
                  const SizedBox(height: 14),
                  LabeledField(
                    label: 'Повторите пароль',
                    controller: _confirm,
                    obscure: true,
                    enabled: !_submitting,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    errorText: _confirmError,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Не короче 8 символов, не из списка частых.',
                    style: mutedStyle(context),
                  ),
                  ErrorText(_error),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _submitting ? null : _submit,
                    child: Text(_submitting ? 'Создаём…' : 'Создать аккаунт'),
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
