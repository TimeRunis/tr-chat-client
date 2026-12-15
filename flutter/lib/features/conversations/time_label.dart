String clockLabel(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
String dayLabel(DateTime date) {
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day);
  if (!date.isBefore(day)) return '今天';
  if (!date.isBefore(DateTime(day.year, day.month, day.day - 1))) return '昨天';
  return '${date.year == now.year ? '' : '${date.year}年'}${date.month}月${date.day}日';
}

String listLabel(DateTime date) =>
    dayLabel(date) == '今天' ? clockLabel(date) : dayLabel(date);
