import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Палитра та же, что в веб-клиенте (`web/src/app.css`): тёмный фон, синий
/// акцент. Три клиента должны выглядеть как одно приложение.
abstract final class Palette {
  static const bg = Color(0xFF0F1419);
  static const elevated = Color(0xFF17202A);
  static const border = Color(0xFF24303D);
  static const text = Color(0xFFE7EDF3);
  static const muted = Color(0xFF8B9BB0);
  static const accent = Color(0xFF4C8DFF);
  static const ok = Color(0xFF3FB950);
  static const warn = Color(0xFFD29922);
  static const error = Color(0xFFF85149);
}

ThemeData buildMessengerTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Palette.accent,
    onPrimary: Colors.white,
    secondary: Palette.accent,
    onSecondary: Colors.white,
    error: Palette.error,
    onError: Colors.white,
    surface: Palette.elevated,
    onSurface: Palette.text,
  );

  final base = ThemeData(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Palette.bg,
    useMaterial3: true,
    fontFamily: 'Roboto',
  );

  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: Palette.bg,
      foregroundColor: Palette.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      titleTextStyle: TextStyle(
        color: Palette.text,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      color: Palette.elevated,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Palette.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Palette.bg,
      hintStyle: const TextStyle(color: Palette.muted),
      labelStyle: const TextStyle(color: Palette.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Palette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Palette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Palette.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Palette.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.text,
        side: const BorderSide(color: Palette.border),
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Palette.accent),
    ),
    dividerTheme: const DividerThemeData(color: Palette.border, thickness: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Palette.elevated,
      contentTextStyle: const TextStyle(color: Palette.text),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Palette.accent,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: Palette.text,
      displayColor: Palette.text,
    ),
    listTileTheme: const ListTileThemeData(
      textColor: Palette.text,
      iconColor: Palette.muted,
      tileColor: Palette.elevated,
    ),
  );
}

/// Заголовок группы/диалога по тем же правилам, что в вебе.
TextStyle? mutedStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall?.copyWith(color: Palette.muted);
