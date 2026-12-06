import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/notifications.dart';
import '../../core/prefs.dart';
import '../../data/models.dart' show monthKey;
import '../../l10n/app_localizations.dart';

/// Optional start-of-month "check your balances" reminder (default off).
class MonthlyCheck {
  const MonthlyCheck({this.enabled = false, this.checkedMonth});

  final bool enabled;

  /// `yyyy-MM` of the last month whose balances were checked.
  final String? checkedMonth;

  bool isDue(DateTime now) => enabled && checkedMonth != monthKey(now);
}

class MonthlyCheckController extends Notifier<MonthlyCheck> {
  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  MonthlyCheck build() {
    final SharedPreferences p = ref.watch(sharedPreferencesProvider);
    return MonthlyCheck(
      enabled: p.getBool(PrefKeys.monthlyCheck) ?? false,
      checkedMonth: p.getString(PrefKeys.monthlyCheckedMonth),
    );
  }

  /// Switching on starts with next month: the current one counts as checked.
  Future<void> setEnabled(bool on, AppLocalizations l) async {
    if (on) await markChecked();
    state = MonthlyCheck(enabled: on, checkedMonth: state.checkedMonth);
    await _prefs.setBool(PrefKeys.monthlyCheck, on);
    await schedule(l);
  }

  /// (Re)registers or cancels the system notification to match [state].
  Future<void> schedule(AppLocalizations l) async {
    final NotificationService n = ref.read(notificationServiceProvider);
    if (!state.enabled) return n.cancelMonthlyCheck();
    await n.scheduleMonthlyCheck(
      title: l.monthlyCheckNotificationTitle,
      body: l.monthlyCheckNotificationBody,
      channelName: l.monthlyCheck,
    );
  }

  Future<void> markChecked([DateTime? now]) async {
    final String month = monthKey(now ?? DateTime.now());
    state = MonthlyCheck(enabled: state.enabled, checkedMonth: month);
    await _prefs.setString(PrefKeys.monthlyCheckedMonth, month);
  }
}

final NotifierProvider<MonthlyCheckController, MonthlyCheck> monthlyCheckProvider =
    NotifierProvider<MonthlyCheckController, MonthlyCheck>(MonthlyCheckController.new);
