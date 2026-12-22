import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../ui/widgets.dart';

/// Профиль: имя для отображения и «о себе». Имя пользователя менять нельзя —
/// оно используется для входа. Выход спрашивает подтверждение, чтобы случайный
/// тап не уводил на экран входа.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _displayName;
  late final TextEditingController _bio;
  String? _error;
  String? _saved;
  bool _saving = false;
  bool _loggingOut = false;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    final user = c.auth.user;
    _displayName = TextEditingController(text: user?.displayName ?? '');
    _bio = TextEditingController(text: user?.bio ?? '');
  }

  @override
  void dispose() {
    _displayName.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _error = null;
      _saved = null;
      _saving = true;
    });
    try {
      await c.updateProfile(
        displayName: _displayName.text.trim(),
        bio: _bio.text.trim(),
      );
      if (!mounted) return;
      setState(() => _saved = 'Профиль сохранён');
    } catch (err) {
      if (!mounted) return;
      setState(
        () => _error = err is ApiException
            ? err.message
            : 'Не удалось сохранить профиль.',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Palette.elevated,
        title: const Text('Выйти из аккаунта?'),
        content: const Text(
          'Черновики и сообщения на этом устройстве будут удалены.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: Palette.error),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await c.logout();
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loggingOut = false;
        _error = 'Не удалось выйти.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = c.auth.user;
    return Scaffold(
      appBar: AppBar(title: const Text('Профиль')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: c.auth,
          builder: (context, _) {
            final current = c.auth.user;
            if (current == null) return const SizedBox.shrink();
            return SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          LetterAvatar(
                            current.name.isEmpty
                                ? current.username
                                : current.name,
                            size: 56,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  current.name.isEmpty
                                      ? current.username
                                      : current.name,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '@${current.username}',
                                  style: mutedStyle(context),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Имя пользователя',
                        style: mutedStyle(context)?.copyWith(fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: Palette.bg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Palette.border),
                        ),
                        child: Text(current.username),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Поменять его после регистрации нельзя.',
                        style: mutedStyle(context),
                      ),
                      const SizedBox(height: 18),
                      LabeledField(
                        label: 'Имя для отображения',
                        controller: _displayName,
                        enabled: !_saving,
                      ),
                      const SizedBox(height: 14),
                      LabeledField(
                        label: 'О себе',
                        controller: _bio,
                        enabled: !_saving,
                        maxLines: 4,
                        keyboardType: TextInputType.multiline,
                        hint: 'Пара слов о себе',
                      ),
                      ErrorText(_error),
                      if (_saved != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 4),
                          child: Text(
                            _saved!,
                            style: const TextStyle(
                              color: Palette.ok,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? 'Сохраняем…' : 'Сохранить'),
                      ),
                      const SizedBox(height: 32),
                      OutlinedButton(
                        onPressed: _loggingOut ? null : _logout,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Palette.error,
                        ),
                        child: const Text('Выйти из аккаунта'),
                      ),
                      const SizedBox(height: 16),
                      if (user != null)
                        Text(
                          'Версия приложения 1.0.0',
                          textAlign: TextAlign.center,
                          style: mutedStyle(context),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
