import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/prefs.dart';
import '../../data/database.dart';
import 'bank_bridge.dart';
import 'bank_parser.dart';

class BankState {
  const BankState({
    this.enabled = false,
    this.access = false,
    this.apps = const <BankApp>[],
    this.items = const <BankItem>[],
    this.defaultAccounts = const <String, int>{},
  });

  final bool enabled;

  /// Android "notification access" is granted.
  final bool access;
  final List<BankApp> apps;

  /// Newest first.
  final List<BankItem> items;

  /// Package name → account id chosen by the user.
  final Map<String, int> defaultAccounts;

  /// Items that look like transactions, for the Home card.
  int get pendingCount => items
      .where((BankItem i) => parseNotification(i.packageName, i.title, i.text).isTransaction)
      .length;
}

/// Reads the native queue when first watched and whenever the app resumes.
class BankController extends Notifier<BankState> {
  BankBridge get _bridge => ref.read(bankBridgeProvider);

  @override
  BankState build() {
    final AppLifecycleListener life = AppLifecycleListener(onResume: () => unawaited(refresh()));
    ref.onDispose(life.dispose);
    unawaited(Future<void>.microtask(refresh));
    return BankState(defaultAccounts: _readDefaults());
  }

  Map<String, int> _readDefaults() {
    final String? raw = ref.read(sharedPreferencesProvider).getString(PrefKeys.bankAccounts);
    if (raw == null) return const <String, int>{};
    return (jsonDecode(raw) as Map<String, dynamic>).cast<String, int>();
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final BankBridge bridge = _bridge;
    final BankStatus status = await bridge.status();
    final List<BankApp> apps = status.enabled ? await bridge.apps() : const <BankApp>[];
    final List<BankItem> items = status.enabled ? await bridge.items() : const <BankItem>[];
    if (!ref.mounted) return;
    state = BankState(
      enabled: status.enabled,
      access: status.access,
      apps: <BankApp>[...apps]
        ..sort((BankApp a, BankApp b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())),
      items: <BankItem>[...items]..sort((BankItem a, BankItem b) => b.time.compareTo(a.time)),
      defaultAccounts: state.defaultAccounts,
    );
  }

  Future<void> setEnabled(bool on) async {
    await _bridge.setEnabled(on);
    if (!on) {
      // The default accounts name the ticked apps: erase them too.
      await ref.read(sharedPreferencesProvider).remove(PrefKeys.bankAccounts);
      state = const BankState();
    }
    await refresh();
  }

  Future<void> setAllowed(String packageName, bool allowed) async {
    await _bridge.setAllowed(packageName, allowed);
    await refresh();
  }

  /// Confirmed or dismissed.
  Future<void> remove(String id) async {
    await _bridge.remove(id);
    await refresh();
  }

  Future<void> setDefaultAccount(String packageName, int? accountId) async {
    final Map<String, int> next = <String, int>{...state.defaultAccounts}..remove(packageName);
    if (accountId != null) next[packageName] = accountId;
    state = BankState(
      enabled: state.enabled,
      access: state.access,
      apps: state.apps,
      items: state.items,
      defaultAccounts: next,
    );
    await ref.read(sharedPreferencesProvider).setString(PrefKeys.bankAccounts, jsonEncode(next));
  }
}

final NotifierProvider<BankController, BankState> bankProvider =
    NotifierProvider<BankController, BankState>(BankController.new);

/// When the payment happened: the date in the text if it is plausible for a
/// notification posted at [posted], else [posted].
DateTime paymentTime(ParsedNotification p, DateTime posted) {
  final DateTime? d = p.date;
  if (d == null) return posted;
  final Duration age = posted.difference(d);
  return age > const Duration(days: 31) || age < const Duration(days: -1) ? posted : d;
}

/// Two apps may report one payment. Maps an item id to the label of another
/// app's item with the same amount within a few minutes. Nothing is dropped.
Map<String, String> possibleDoubles(List<BankItem> items) {
  final List<(BankItem, ParsedNotification)> money = <(BankItem, ParsedNotification)>[
    for (final BankItem i in items)
      (i, parseNotification(i.packageName, i.title, i.text)),
  ].where(((BankItem, ParsedNotification) e) => e.$2.amount != null && e.$2.isTransaction).toList();
  return <String, String>{
    for (final (BankItem a, ParsedNotification pa) in money)
      for (final (BankItem b, ParsedNotification pb) in money)
        if (a.packageName != b.packageName &&
            pa.amount == pb.amount &&
            pa.currency == pb.currency &&
            paymentTime(pa, a.time).difference(paymentTime(pb, b.time)).abs() <=
                const Duration(minutes: 5))
          a.id: b.label,
  };
}

/// The account to pre-select: the one card matching the last 4 digits, else
/// the app's default, else the first one in the notification's currency.
int? suggestAccount(List<Account> accounts, ParsedNotification parsed, int? appDefault) {
  final List<Account> active = accounts.where((Account a) => !a.isArchived).toList();
  final String? code = parsed.currency?.code;
  if (parsed.last4 != null) {
    final List<Account> cards = active
        .where((Account a) => a.cardLast4 == parsed.last4 && (code == null || a.currency == code))
        .toList();
    if (cards.length == 1) return cards.single.id;
  }
  if (active.any((Account a) => a.id == appDefault)) return appDefault;
  return active.where((Account a) => a.currency == code).firstOrNull?.id;
}

/// The source of an own-account transfer: the one other account named after
/// the sender ("ABB"). Null leaves the choice to the user.
int? suggestSource(List<Account> accounts, String sender, int? destination) {
  final List<Account> named = accounts
      .where((Account a) =>
          !a.isArchived && a.id != destination && a.name.toLowerCase().contains(sender.toLowerCase()))
      .toList();
  return named.length == 1 ? named.single.id : null;
}
