import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

/// The next 1st of a month at 10:00 local time, strictly after [now].
DateTime nextMonthlyCheck(DateTime now) {
  final DateTime thisMonth = DateTime(now.year, now.month, 1, 10);
  return thisMonth.isAfter(now) ? thisMonth : DateTime(now.year, now.month + 1, 1, 10);
}

/// Local notifications (budget alerts, monthly balance check). Lazily
/// initialised on first use.
class NotificationService {
  NotificationService([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<bool>? _init;

  static const String _channelId = 'budget_alerts';
  static const String _checkChannelId = 'balance_check';
  static const int _checkId = 2000000001;

  Future<bool> _ensureInit() => _init ??= () async {
        try {
          final bool? ok = await _plugin.initialize(
            settings: const InitializationSettings(
              android: AndroidInitializationSettings('@drawable/ic_stat_notify'),
            ),
          );
          return ok ?? false;
        } on Exception {
          return false;
        }
      }();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Asks for POST_NOTIFICATIONS on Android 13+ (no-op below). Returns
  /// whether notifications may be shown.
  Future<bool> requestPermission() async {
    if (!await _ensureInit()) return false;
    try {
      return await _android?.requestNotificationsPermission() ?? false;
    } on Exception {
      return false;
    }
  }

  /// Repeats on the 1st of every month. Inexact on purpose: it needs no
  /// exact-alarm permission.
  Future<void> scheduleMonthlyCheck({
    required String title,
    required String body,
    required String channelName,
  }) async {
    if (!await _ensureInit()) return;
    try {
      await _plugin.zonedSchedule(
        id: _checkId,
        title: title,
        body: body,
        // As a UTC instant, so no time-zone database is needed.
        scheduledDate: tz.TZDateTime.from(nextMonthlyCheck(DateTime.now()), tz.UTC),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(_checkChannelId, channelName),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfMonthAndTime,
      );
    } on Exception {
      // The Home card still asks for the check.
    }
  }

  Future<void> cancelMonthlyCheck() async {
    if (!await _ensureInit()) return;
    try {
      await _plugin.cancel(id: _checkId);
    } on Exception {
      // Nothing scheduled.
    }
  }

  Future<void> showBudgetAlert({
    required int id,
    required String title,
    required String body,
    required String channelName,
    required String channelDescription,
  }) async {
    if (!await _ensureInit()) return;
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            channelName,
            channelDescription: channelDescription,
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
      );
    } on Exception {
      // Permission denied or channel blocked: the in-app SnackBar still shows.
    }
  }
}

final Provider<NotificationService> notificationServiceProvider =
    Provider<NotificationService>((Ref ref) => NotificationService());
