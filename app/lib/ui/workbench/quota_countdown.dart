import 'dart:async';

import 'package:flutter/material.dart';

import '../../state/work_accounts.dart';
import '../common/visible_timers.dart';

/// Only the time label refreshes, at the next change of the displayed unit.
class QuotaCountdown extends StatefulWidget {
  const QuotaCountdown(this.resetAt, {super.key, this.prefix = '', this.style, this.clock});
  final DateTime? resetAt;
  final String prefix;
  final TextStyle? style;
  final DateTime Function()? clock;

  @override
  State<QuotaCountdown> createState() => _QuotaCountdownState();
}

class _QuotaCountdownState extends State<QuotaCountdown> with VisibleTimers {
  Timer? _next;

  @override
  void pauseTimers() {
    _next?.cancel();
    _next = null;
  }

  @override
  void dispose() {
    pauseTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    pauseTimers();
    final now = widget.clock?.call() ?? DateTime.now();
    final left = widget.resetAt?.difference(now);
    if (timersEnabled && left != null && !left.isNegative) {
      final unit = left.inDays > 0 ? Duration.millisecondsPerHour : Duration.millisecondsPerMinute;
      _next = Timer(Duration(milliseconds: left.inMilliseconds % unit + 1), () => setState(() {}));
    }
    return Text('${widget.prefix}${resetCountdown(widget.resetAt, now)}', style: widget.style);
  }
}
