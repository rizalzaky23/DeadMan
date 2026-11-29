const int kJakartaOffsetMinutes = 420;
const Duration kJakartaOffset = Duration(hours: 7);

/// Converts Unix epoch milliseconds to an Asia/Jakarta (GMT+7) wall-clock DateTime.
DateTime toJakartaDateTime(int unixMs) {
  return DateTime.fromMillisecondsSinceEpoch(unixMs, isUtc: true).add(kJakartaOffset);
}

String formatJakartaClock(int unixMs, {bool showZone = false}) {
  if (unixMs <= 0) return '--:--';
  final dt = toJakartaDateTime(unixMs);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return showZone ? '$hh:$mm WIB' : '$hh:$mm';
}

String formatJakartaDateTime(int unixMs) {
  if (unixMs <= 0) return '--';
  final dt = toJakartaDateTime(unixMs);
  final yyyy = dt.year.toString().padLeft(4, '0');
  final mo = dt.month.toString().padLeft(2, '0');
  final dd = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$yyyy-$mo-$dd $hh:$mm WIB';
}
