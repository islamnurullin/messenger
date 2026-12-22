import 'package:flutter_test/flutter_test.dart';
import 'package:messenger_mobile/core/format.dart';

void main() {
  group('fmtTime', () {
    test('переводит UTC в локальное время и добивает ноли', () {
      // Дата в UTC; ожидаемое время считаем от локального DateTime, чтобы
      // тест не зависел от часового пояса машины.
      const iso = '2026-12-22T09:05:00Z';
      final local = DateTime.parse(iso).toLocal();
      final expected =
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
      expect(fmtTime(iso), expected);
    });

    test('пустая или битая строка даёт пусто', () {
      expect(fmtTime(''), '');
      expect(fmtTime('не дата'), '');
    });
  });

  group('fmtDay', () {
    test('сегодняшняя дата — «Сегодня»', () {
      final now = DateTime(2026, 12, 22, 15);
      final iso = DateTime(2026, 12, 22, 9, 10).toUtc().toIso8601String();
      expect(fmtDay(iso, now: now), 'Сегодня');
    });

    test('другая дата — день и месяц в родительном падеже', () {
      final now = DateTime(2026, 12, 22, 15);
      final iso = DateTime(2026, 12, 1, 9).toUtc().toIso8601String();
      expect(fmtDay(iso, now: now), '1 декабря');
      final iso2 = DateTime(2026, 5, 9).toUtc().toIso8601String();
      expect(fmtDay(iso2, now: now), '9 мая');
    });

    test('вчерашняя дата не «Сегодня»', () {
      final now = DateTime(2026, 12, 22);
      final iso = DateTime(2026, 12, 21, 23, 59).toUtc().toIso8601String();
      expect(fmtDay(iso, now: now), '21 декабря');
    });
  });

  test('showDaySeparator — по границе дня', () {
    final now = DateTime(2026, 12, 22);
    final a = DateTime(2026, 12, 21, 23, 59).toUtc().toIso8601String();
    final b = DateTime(2026, 12, 22, 0, 1).toUtc().toIso8601String();
    final c = DateTime(2026, 12, 22, 10).toUtc().toIso8601String();
    final dates = [a, b, c];
    expect(showDaySeparator(dates, 0, now: now), isTrue);
    expect(showDaySeparator(dates, 1, now: now), isTrue);
    expect(showDaySeparator(dates, 2, now: now), isFalse);
  });
}
