// Pumps the real app (router, theme, l10n, lock gate) over an in-memory
// database, with every platform-backed provider stubbed:
//   * shared_preferences: mock store, lock onboarding already done
//   * flutter_secure_storage: empty mock store, so no PIN and no lock screen
//   * notifications / package info: fakes (no plugin channels)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gelir_cixar/app.dart';
import 'package:gelir_cixar/core/app_info.dart';
import 'package:gelir_cixar/core/notifications.dart';
import 'package:gelir_cixar/core/prefs.dart';
import 'package:gelir_cixar/data/providers.dart';
import 'package:gelir_cixar/features/bank_notify/bank_bridge.dart';
import 'package:gelir_cixar/features/shell/floating_nav.dart';
import 'package:gelir_cixar/l10n/app_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_db.dart';

class FakeNotifications implements NotificationService {
  final List<String> shown = <String>[];

  @override
  Future<bool> requestPermission() async => true;

  bool monthlyCheckScheduled = false;

  @override
  Future<void> scheduleMonthlyCheck({
    required String title,
    required String body,
    required String channelName,
  }) async =>
      monthlyCheckScheduled = true;

  @override
  Future<void> cancelMonthlyCheck() async => monthlyCheckScheduled = false;

  @override
  Future<void> showBudgetAlert({
    required int id,
    required String title,
    required String body,
    required String channelName,
    required String channelDescription,
  }) async =>
      shown.add(title);
}

/// In-memory stand-in for the Android side of bank-notification reading.
class FakeBankBridge implements BankBridge {
  bool enabled = false;
  bool access = false;
  final List<BankApp> appList = <BankApp>[];
  final List<BankItem> queue = <BankItem>[];

  @override
  Future<BankStatus> status() async => (enabled: enabled, access: access);

  @override
  Future<void> setEnabled(bool on) async {
    enabled = on;
    if (!on) {
      appList.clear();
      queue.clear();
    }
  }

  @override
  Future<List<BankApp>> apps() async => List<BankApp>.of(appList);

  @override
  Future<void> setAllowed(String packageName, bool allowed) async {
    final int i = appList.indexWhere((BankApp a) => a.packageName == packageName);
    appList[i] = BankApp(packageName: packageName, label: appList[i].label, allowed: allowed);
  }

  @override
  Future<List<BankItem>> items() async => List<BankItem>.of(queue);

  @override
  Future<void> remove(String id) async => queue.removeWhere((BankItem i) => i.id == id);

  @override
  Future<void> openAccessSettings() async {}

  @override
  Future<void> openAppSettings() async {}
}

class AppHarness {
  AppHarness(this.tester, this.db, this.prefs);

  final WidgetTester tester;
  final AppDatabase db;
  final SharedPreferences prefs;

  AppLocalizations get az => lookupAppLocalizations(const Locale('az'));
  AppLocalizations get en => lookupAppLocalizations(const Locale('en'));

  /// Lets drift streams emit and the UI rebuild. Bounded, so a never-ending
  /// animation fails loudly instead of hanging.
  Future<void> settle() async {
    for (int i = 0; i < 5; i++) {
      await tester.pump();
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 10));
  }

  /// Runs a database write (in-memory drift completes on microtasks), then
  /// lets the UI react.
  Future<T> write<T>(Future<T> Function(AppDatabase db) body) async {
    final T r = await body(db);
    await settle();
    return r;
  }

  /// Call at the end of every test body: unmounting cancels the drift
  /// stream subscriptions, whose zero-delay cleanup timers must fire before
  /// the binding checks for pending timers (that check runs before tearDown).
  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(milliseconds: 10));
    await db.close();
  }

  /// Taps a tab of the floating nav. Only the selected tab shows its label,
  /// so tabs are found by their tooltip.
  Future<void> tapTab(String label) async {
    await tester.tap(find.descendant(of: find.byType(AppFloatingNav), matching: find.byTooltip(label)));
    await settle();
  }
}

Future<AppHarness> pumpApp(
  WidgetTester tester, {
  String lang = 'az',
  Map<String, Object> prefs = const <String, Object>{},
  FakeBankBridge? bank,
}) async {
  await initializeDateFormatting('az');
  await initializeDateFormatting('en');

  // A tall phone so every section of a screen is laid out without scrolling.
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(<String, Object>{
    PrefKeys.lockOnboarded: true,
    PrefKeys.language: lang,
    PrefKeys.notificationsEnabled: false,
    ...prefs,
  });
  FlutterSecureStorage.setMockInitialValues(<String, String>{});
  final SharedPreferences store = await SharedPreferences.getInstance();
  final AppDatabase db = openTestDb();

  await tester.pumpWidget(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(store),
      notificationServiceProvider.overrideWithValue(FakeNotifications()),
      bankBridgeProvider.overrideWithValue(bank ?? FakeBankBridge()),
      packageInfoProvider.overrideWith(
        (Ref ref) async => PackageInfo(
          appName: 'Gəlir-Çıxar',
          packageName: 'test',
          version: '0.0.0-test',
          buildNumber: '0',
        ),
      ),
    ],
    child: const GelirCixarApp(),
  ));

  final AppHarness h = AppHarness(tester, db, store);
  await h.settle();
  return h;
}

/// A date inside the current month that is never in a different month than
/// `DateTime.now()`, whatever the time of day the suite runs.
DateTime thisMonth({int day = 1, int hour = 12}) {
  final DateTime now = DateTime.now();
  return DateTime(now.year, now.month, day, hour);
}
