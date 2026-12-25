// Relative time in words (刚刚 / 3 分钟前 / 昨天 / 3月5日), shared by the
// timeline sheet and the devices page.

import '../../l10n/l10n.dart';

String relativeAgo(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final current = now ?? DateTime.now();
  final d = current.difference(at);
  if (d.inSeconds < 60) return appL10n.commonJustNow;
  if (d.inMinutes < 60) return appL10n.commonMinutesAgo(d.inMinutes);
  if (d.inHours < 24) return appL10n.commonHoursAgo(d.inHours);
  if (d.inHours < 48) return appL10n.commonYesterday;
  if (d.inDays < 30) return appL10n.commonDaysAgo(d.inDays);
  if (at.year == current.year) return appL10n.monthDay(at);
  return appL10n.commonYearDate(at.year, at.month.toString(), at.day);
}
