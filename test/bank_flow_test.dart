// Bank notifications through the real app: nothing is booked without a save,
// and an item leaves the list only when saved or dismissed.

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gelir_cixar/core/prefs.dart';
import 'package:gelir_cixar/data/database.dart';
import 'package:gelir_cixar/data/transport/transport_catalog.dart';
import 'package:gelir_cixar/features/bank_notify/bank_bridge.dart';

import 'helpers/app_harness.dart';
import 'helpers/test_db.dart';

const String wallet = 'com.google.android.apps.walletnfcrel';

BankItem item(String id, String title, String text, {String package = 'test.bank'}) => BankItem(
      id: id,
      packageName: package,
      label: 'Test Bank',
      title: title,
      text: text,
      time: DateTime(2026, 12, 6, 12, 45),
    );

final BankItem bus = item('bus', 'Transport payment',
    'Bus No. 135\nFare: 0.60 AZN\nPayment date: 06.12.2026 12:44\nBalance: 2.58 AZN');
final BankItem incoming = item('c2c', 'Card to Card',
    'PAN: ••0042\nAmount: 15.4 AZN\nTransfer from ABB\nBalance: 28.78 AZN');
final BankItem promo = item('promo', '+2 bonuses 🎉', 'You earned 2 bonuses for a 2 ₼ payment.');

FakeBankBridge bridge(List<BankItem> items) => FakeBankBridge()
  ..enabled = true
  ..access = true
  ..queue.addAll(items);

Future<int> addCard(AppDatabase db) async {
  final int id = await db.addAccount(name: 'Birbank');
  await (db.update(db.accounts)..where((a) => a.id.equals(id)))
      .write(const AccountsCompanion(cardLast4: Value<String?>('0042')));
  return id;
}

Future<void> tap(AppHarness h, Finder f) async {
  await h.tester.tap(f);
  await h.settle();
}

Future<void> openPending(AppHarness h) => tap(h, find.text(h.az.bankPending));

Finder button(String label) => find.widgetWithText(FilledButton, label);

Future<List<MoneyTx>> rows(AppHarness h) => h.db.select(h.db.transactions).get();

void main() {
  // Asset I/O does not complete inside testWidgets' fake async zone.
  setUpAll(() => TransportCatalog.debugCache =
      TransportCatalog.parse(File('assets/transport/baku.json').readAsStringSync()));

  testWidgets('off by default: no Home card', (WidgetTester tester) async {
    final AppHarness h = await pumpApp(tester, bank: FakeBankBridge()..queue.add(bus));
    expect(find.text(h.az.bankPending), findsNothing);
    await h.dispose();
  });

  testWidgets('closing the editor keeps the item, saving books it and removes it',
      (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[bus, promo]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    await h.write(addCard);
    // Advertising is listed but not counted, and cannot be confirmed.
    expect(find.text(h.az.bankPendingCount(1)), findsOneWidget);
    await openPending(h);
    expect(find.text(h.az.bankNotTransaction), findsOneWidget);
    expect(button(h.az.confirm), findsOneWidget);

    await tap(h, button(h.az.confirm));
    await tap(h, find.byTooltip(h.az.close));
    expect(await rows(h), isEmpty);
    expect(fake.queue, hasLength(2));

    // No card ending in this text: the first account in AZN.
    await tap(h, button(h.az.confirm));
    await tap(h, button(h.az.save));

    final MoneyTx tx = (await rows(h)).single;
    expect(tx.type, TxType.expense);
    expect(tx.amount, 60);
    expect(tx.accountId, Seed.cashAccount);
    expect(tx.categoryId, Seed.transport);
    expect(tx.transportMode, TransportMode.bus);
    expect(tx.routeCode, '135');
    expect(tx.date, DateTime(2026, 12, 6, 12, 44));
    expect(tx.note, 'Bus No. 135');
    expect(fake.queue.map((BankItem i) => i.id), <String>['promo']);
    await h.dispose();
  });

  testWidgets('the card ending picks the account; a metro station is resolved',
      (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[
      item('w', 'İnşaatçılar Metrosu', 'AZN 0.60 with Birbank Cashback ••0042', package: wallet),
    ]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    final int card = await h.write(addCard);
    await openPending(h);
    await tap(h, button(h.az.confirm));
    await tap(h, button(h.az.save));
    final MoneyTx tx = (await rows(h)).single;
    expect(tx.accountId, card);
    expect(tx.transportMode, TransportMode.metro);
    expect(tx.routeCode, 'İnşaatçılar');
    expect(fake.queue, isEmpty);
    await h.dispose();
  });

  testWidgets('card to card can be booked as a transfer from the own ABB account',
      (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[incoming]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    final int card = await h.write(addCard);
    final int abb = await h.write((AppDatabase db) => db.addAccount(name: 'ABB kart'));
    await openPending(h);
    await tap(h, button(h.az.confirm));
    await tap(h, find.text(h.az.bankOwnTransfer));
    await tap(h, button(h.az.save));
    final MoneyTx tx = (await rows(h)).single;
    expect(tx.type, TxType.transfer);
    expect(tx.accountId, abb);
    expect(tx.toAccountId, card);
    expect(tx.amount, 1540);
    expect(fake.queue, isEmpty);
    await h.dispose();
  });

  testWidgets('an unknown transfer source is not guessed', (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[incoming]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    await h.write(addCard);
    await openPending(h);
    await tap(h, button(h.az.confirm));
    await tap(h, find.text(h.az.bankOwnTransfer));
    await tap(h, button(h.az.save));
    expect(find.text(h.az.selectAccount), findsOneWidget);
    expect(await rows(h), isEmpty);
    expect(fake.queue, hasLength(1));
    await h.dispose();
  });

  testWidgets('an unknown receiving card is not guessed either', (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[incoming]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    await h.write((AppDatabase db) => db.addAccount(name: 'ABB kart'));
    await openPending(h);
    await tap(h, button(h.az.confirm));
    await tap(h, find.text(h.az.bankOwnTransfer));
    await tap(h, button(h.az.save));
    expect(find.text(h.az.selectToAccount), findsOneWidget);
    expect(await rows(h), isEmpty);
    await h.dispose();
  });

  testWidgets('a foreign amount is not booked into an AZN account', (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[item('usd', 'Bank', 'Ödəniş 12.50 USD')]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    await openPending(h);
    await tap(h, button(h.az.confirm));
    await tap(h, button(h.az.save));
    expect(find.text(h.az.bankCurrencyMismatch('USD', 'AZN')), findsOneWidget);
    expect(await rows(h), isEmpty);
    expect(fake.queue, hasLength(1));
    await h.dispose();
  });

  testWidgets('unrecognised text stays readable; dismiss removes it', (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[item('x', 'Bank', 'Salam, yeni xidmət')]);
    final AppHarness h = await pumpApp(tester, bank: fake);
    await openPending(h);
    expect(find.text(h.az.bankUnrecognised), findsOneWidget);
    expect(find.text('Salam, yeni xidmət'), findsOneWidget);
    expect(find.byTooltip(h.az.bankCopy), findsOneWidget);
    expect(find.byTooltip(h.az.bankShare), findsOneWidget);
    await tap(h, find.text(h.az.bankDismiss));
    expect(fake.queue, isEmpty);
    expect(find.text(h.az.bankPendingEmpty), findsOneWidget);
    expect(await rows(h), isEmpty);
    await h.dispose();
  });

  testWidgets('settings: switching off asks first and erases the queue',
      (WidgetTester tester) async {
    final FakeBankBridge fake = bridge(<BankItem>[bus])
      ..appList.add(const BankApp(packageName: 'test.bank', label: 'Test Bank', allowed: false));
    final AppHarness h = await pumpApp(
      tester,
      bank: fake,
      prefs: <String, Object>{PrefKeys.bankAccounts: '{"test.bank":1}'},
    );
    await h.tapTab(h.az.navSettings);
    await tester.scrollUntilVisible(find.text(h.az.bankNotifications), 200,
        scrollable: find.byType(Scrollable).first);
    await tap(h, find.text(h.az.bankNotifications));
    await tap(h, find.text('Test Bank'));
    expect(fake.appList.single.allowed, isTrue);
    expect(find.text(h.az.bankDefaultAccount), findsOneWidget);

    await tap(h, find.text(h.az.bankEnable));
    await tap(h, button(h.az.bankTurnOff));
    expect(fake.enabled, isFalse);
    expect(fake.queue, isEmpty);
    expect(find.text('Test Bank'), findsNothing);
    // The per-app default accounts name the ticked apps.
    expect(h.prefs.containsKey(PrefKeys.bankAccounts), isFalse);
    await h.dispose();
  });
}
