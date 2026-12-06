// v1.3: balance corrections and the monthly balance check.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gelir_cixar/core/notifications.dart';
import 'package:gelir_cixar/core/prefs.dart';
import 'package:gelir_cixar/data/backup.dart';
import 'package:gelir_cixar/data/database.dart';
import 'package:gelir_cixar/data/models.dart';
import 'package:gelir_cixar/data/repositories/account_repository.dart';
import 'package:gelir_cixar/data/repositories/report_repository.dart';
import 'package:gelir_cixar/data/repositories/transaction_repository.dart';

import 'helpers/app_harness.dart';
import 'helpers/test_db.dart';

void main() {
  group('data', () {
    late AppDatabase db;
    late AccountRepository accounts;
    late TransactionRepository txs;
    final DateTime day = DateTime(2026, 12, 7, 12);

    setUp(() async {
      db = openTestDb();
      accounts = AccountRepository(db);
      txs = TransactionRepository(db);
      await db.addIncome(2910, day.subtract(const Duration(days: 2)));
    });
    tearDown(() => db.close());

    Future<int> balance() => accounts.balanceOf(Seed.cashAccount);

    test('29.10 corrected to 84.60, later rows build on 84.60', () async {
      expect(await accounts.setBalance(Seed.cashAccount, 8460, at: day), isTrue);
      expect(await balance(), 8460);
      await db.addExpense(460, day.add(const Duration(hours: 1)));
      expect(await balance(), 8000);
    });

    test('a forgotten older expense does not move a corrected balance', () async {
      await accounts.setBalance(Seed.cashAccount, 8460, at: day);
      await db.addExpense(500, day.subtract(const Duration(days: 1)));
      expect(await balance(), 8460);
    });

    test('the latest correction wins; deleting it returns to the earlier one', () async {
      await accounts.setBalance(Seed.cashAccount, 8460, at: day);
      await accounts.setBalance(Seed.cashAccount, -100, at: day.add(const Duration(days: 1)));
      expect(await balance(), -100);
      final int last = (await db.select(db.transactions).get()).last.id;
      final DeletedTransactions d = await txs.deleteWithLinked(last);
      expect(await balance(), 8460);
      await txs.restoreDeleted(d);
      expect(await balance(), -100);
    });

    test('an unchanged balance writes nothing', () async {
      expect(await accounts.setBalance(Seed.cashAccount, 2910), isFalse);
      expect(await db.select(db.transactions).get(), hasLength(1));
    });

    test('transfers older than the target account correction are ignored there only', () async {
      final int card = await db.addAccount(initialBalance: 1000);
      await accounts.setBalance(card, 5000, at: day);
      await db.addTransfer(300, day.subtract(const Duration(days: 1)), from: Seed.cashAccount, to: card);
      expect(await accounts.balanceOf(card), 5000);
      expect(await balance(), 2610);
    });

    test('corrections are neither income nor expense, but move the balance line', () async {
      await accounts.setBalance(Seed.cashAccount, 8460, at: day);
      final ReportRepository reports = ReportRepository(db);
      final MonthlySeries s = await reports.watchMonthly(day, 1, Rates.defaults).first;
      expect(s.months.single.totals.income, 2910);
      expect(s.months.single.totals.expense, 0);
      expect(s.months.single.adjustment, 5550);
    });

    test('the generic insert refuses corrections', () {
      expect(
        () => txs.insert(TransactionsCompanion.insert(
          type: TxType.adjustUp,
          accountId: Seed.cashAccount,
          amount: 1,
          date: day,
        )),
        throwsArgumentError,
      );
    });

    test('a backup with corrections restores with the same balance', () async {
      await accounts.setBalance(Seed.cashAccount, 0, at: day);
      final String json = await BackupService(db).exportJson(appVersion: 'test');
      final AppDatabase other = openTestDb();
      addTearDown(other.close);
      await BackupService(other).restoreJson(json);
      expect(await AccountRepository(other).balanceOf(Seed.cashAccount), 0);
    });

    test('the reminder is the next 1st at 10:00', () {
      expect(nextMonthlyCheck(DateTime(2026, 12, 7)), DateTime(2027, 1, 1, 10));
      expect(nextMonthlyCheck(DateTime(2027, 1, 1, 9)), DateTime(2027, 1, 1, 10));
      expect(nextMonthlyCheck(DateTime(2027, 1, 1, 10)), DateTime(2027, 2, 1, 10));
    });
  });

  testWidgets('monthly card leads to the check, saving records and hides it', (WidgetTester tester) async {
    final AppHarness h = await pumpApp(tester, prefs: <String, Object>{
      PrefKeys.monthlyCheck: true,
      PrefKeys.monthlyCheckedMonth: '2000-01',
    });
    expect(find.text(h.az.monthlyCheckNotificationTitle), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, h.az.checkBalances));
    await h.settle();
    await tester.enterText(find.byType(TextFormField), '84,60');
    await tester.tap(find.widgetWithText(FilledButton, h.az.save));
    await h.settle();

    expect(find.text(h.az.monthlyCheckNotificationTitle), findsNothing);
    expect(await AccountRepository(h.db).balanceOf(Seed.cashAccount), 8460);
    expect(h.prefs.getString(PrefKeys.monthlyCheckedMonth), monthKey(DateTime.now()));
    expect(find.text(h.az.balanceAdjustment), findsOneWidget);
    await h.dispose();
  });
}
