const _months = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

/// Время сообщения «чч:мм» в локальном часовом поясе.
String fmtTime(String iso, {DateTime? now}) {
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return '';
  final h = dt.hour.toString().padLeft(2, '0');
  final m = dt.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

/// День сообщения: «Сегодня» или «22 декабря» — как в вебе.
String fmtDay(String iso, {DateTime? now}) {
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return '';
  final today = (now ?? DateTime.now()).toLocal();
  final sameDay =
      dt.year == today.year && dt.month == today.month && dt.day == today.day;
  if (sameDay) return 'Сегодня';
  return '${dt.day} ${_months[dt.month - 1]}';
}

/// Разделитель дней перед сообщением с индексом [index].
bool showDaySeparator(List<String> createdAt, int index, {DateTime? now}) {
  if (index == 0) return true;
  return fmtDay(createdAt[index], now: now) !=
      fmtDay(createdAt[index - 1], now: now);
}
