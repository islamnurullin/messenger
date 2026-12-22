import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Строка ошибки под формой или поверх экрана.
class ErrorText extends StatelessWidget {
  const ErrorText(this.text, {super.key});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final value = text;
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        value,
        style: const TextStyle(color: Palette.error, fontSize: 14),
      ),
    );
  }
}

/// Плашка состояния соединения «нет связи» — как в веб-клиенте.
class OfflineBadge extends StatelessWidget {
  const OfflineBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Palette.bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Palette.warn),
      ),
      child: const Text(
        'нет связи',
        style: TextStyle(color: Palette.warn, fontSize: 11),
      ),
    );
  }
}

/// Круглая аватарка с первой буквой названия — как `.avatar` в вебе.
class LetterAvatar extends StatelessWidget {
  const LetterAvatar(this.title, {super.key, this.size = 42});

  final String title;
  final double size;

  @override
  Widget build(BuildContext context) {
    final letter = title.trim().isEmpty ? '?' : title.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Palette.bg,
        shape: BoxShape.circle,
        border: Border.all(color: Palette.border),
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: Palette.muted,
          fontWeight: FontWeight.w600,
          fontSize: size * 0.4,
        ),
      ),
    );
  }
}

/// Поле ввода с подписью сверху — как label/input в вебе.
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.obscure = false,
    this.autofillHints,
    this.textInputAction = TextInputAction.next,
    this.enabled = true,
    this.maxLines = 1,
    this.onSubmitted,
    this.errorText,
    this.keyboardType,
    this.focusNode,
    this.trailing,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final bool obscure;
  final Iterable<String>? autofillHints;
  final TextInputAction textInputAction;
  final bool enabled;
  final int maxLines;
  final ValueChanged<String>? onSubmitted;
  final String? errorText;
  final TextInputType? keyboardType;
  final FocusNode? focusNode;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: mutedStyle(context)?.copyWith(fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          focusNode: focusNode,
          obscureText: obscure,
          enabled: enabled,
          autofillHints: autofillHints,
          textInputAction: textInputAction,
          keyboardType: keyboardType,
          maxLines: maxLines,
          minLines: 1,
          onSubmitted: onSubmitted,
          autocorrect: !obscure,
          decoration: InputDecoration(hintText: hint, errorText: errorText),
        ),
      ],
    );
  }
}
