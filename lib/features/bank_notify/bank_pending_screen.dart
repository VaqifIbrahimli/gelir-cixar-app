import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/router.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';
import '../lock/system_dialog_guard.dart';
import '../settings/settings_controller.dart';
import '../transactions/transaction_edit_screen.dart' show TxPrefill;
import 'bank_bridge.dart';
import 'bank_controller.dart';
import 'bank_parser.dart';

const CategoryQuery _expenseCategories = (type: CategoryType.expense, includeArchived: false);

/// "Təsdiq gözləyir": nothing here is booked until the user saves it in the
/// transaction editor.
class BankPendingScreen extends ConsumerStatefulWidget {
  const BankPendingScreen({super.key});

  @override
  ConsumerState<BankPendingScreen> createState() => _BankPendingScreenState();
}

class _BankPendingScreenState extends ConsumerState<BankPendingScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(() => ref.read(bankProvider.notifier).refresh()));
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = AppLocalizations.of(context);
    final List<BankItem> items = ref.watch(bankProvider.select((BankState s) => s.items));
    final Map<String, String> doubles = possibleDoubles(items);
    // Loaded before a Confirm tap needs them.
    ref.watch(allAccountsProvider);
    ref.watch(categoriesProvider(_expenseCategories));
    ref.watch(transportCatalogProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.bankPending),
        actions: <Widget>[
          IconButton(
            tooltip: l.bankNotifications,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push(Routes.bankSettings),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(bankProvider.notifier).refresh(),
        child: items.isEmpty
            ? ListView(
                children: <Widget>[
                  EmptyState(icon: Icons.mark_email_read_outlined, title: l.bankPendingEmpty),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.all(AppSpacing.lg),
                itemCount: items.length,
                itemBuilder: (BuildContext context, int i) => _PendingCard(
                  key: ValueKey<String>(items[i].id),
                  item: items[i],
                  sameAs: doubles[items[i].id],
                ),
              ),
      ),
    );
  }
}

class _PendingCard extends ConsumerWidget {
  const _PendingCard({super.key, required this.item, this.sameAs});

  final BankItem item;

  /// Another app's label when this may be the same payment.
  final String? sameAs;

  /// What copy / share hand out: the masked text with its source app.
  String get _plain => '${item.label} (${item.packageName})\n${item.title}\n${item.text}';

  /// Asks what the notification does not say. The direction is never guessed.
  Future<TxType?> _chooseType(BuildContext context, ParsedNotification p) async {
    final AppLocalizations l = AppLocalizations.of(context);
    if (p.direction != null && p.transferFrom == null) return p.direction;
    return showDialog<TxType>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        title: Text(p.transferFrom == null ? l.bankChooseType : l.bankChooseIncoming),
        children: <Widget>[
          for (final (TxType t, String label) in <(TxType, String)>[
            if (p.transferFrom == null) (TxType.expense, l.expense),
            (TxType.income, l.income),
            if (p.transferFrom != null) (TxType.transfer, l.bankOwnTransfer),
          ])
            ListTile(title: Text(label), onTap: () => Navigator.of(ctx).pop(t)),
        ],
      ),
    );
  }

  Future<void> _confirm(BuildContext context, WidgetRef ref, ParsedNotification p) async {
    final TxType? type = await _chooseType(context, p);
    if (type == null || !context.mounted) return;

    final List<Account> accounts = ref.read(allAccountsProvider).value ?? const <Account>[];
    final int? appDefault = ref.read(bankProvider).defaultAccounts[item.packageName];
    int? account = suggestAccount(accounts, p, appDefault);
    int? toAccount;
    if (type == TxType.transfer) {
      // The notified card receives the money; only a card or default match
      // is filled in, never a fallback.
      toAccount = accounts.any(
              (Account a) => a.id == account && (a.cardLast4 == p.last4 || a.id == appDefault))
          ? account
          : null;
      account = suggestSource(accounts, p.transferFrom!, toAccount);
    }

    final TransportMode? mode = type == TxType.expense ? p.transportMode : null;
    String? route = mode == null ? null : p.routeCode;
    if (mode == TransportMode.metro && route != null) {
      final TransportCatalog? catalog = ref.read(transportCatalogProvider).value;
      route = matchStation(route, <String>[
        for (final MetroLine line in catalog?.metroLines ?? const <MetroLine>[]) ...line.stations,
      ]);
    }
    final int? category = mode == null
        ? null
        : ref
            .read(categoriesProvider(_expenseCategories))
            .value
            ?.where((TxCategory c) => c.isTransport)
            .firstOrNull
            ?.id;

    final BankController bank = ref.read(bankProvider.notifier);
    final String id = item.id;
    await context.push<void>(
      Routes.newTransaction(type),
      extra: TxPrefill(
        type: type,
        accountId: account,
        toAccountId: toAccount,
        categoryId: category,
        transportMode: category == null ? null : mode,
        routeCode: category == null ? null : route,
        amount: p.amount,
        currency: p.currency?.code,
        // The editor allows 200 characters.
        note: (p.merchant ?? item.label).characters.take(200).toString(),
        date: paymentTime(p, item.time),
        onSaved: () => bank.remove(id),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocalizations l = AppLocalizations.of(context);
    final String lang = ref.watch(languageProvider);
    final ThemeData theme = Theme.of(context);
    final ParsedNotification p = parseNotification(item.packageName, item.title, item.text);
    final String summary = !p.isTransaction
        ? l.bankNotTransaction
        : p.amount == null
            ? l.bankUnrecognised
            : <String>[
                if (p.direction != null) p.direction == TxType.income ? l.income : l.expense,
                Fmt.money(p.amount!, p.currency!.code, lang),
                ?p.merchant,
              ].join(' · ');

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: AppSpacing.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '${item.label} · ${Fmt.shortDate(item.time, lang, DateTime.now())} '
              '${Fmt.time(item.time, lang)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(summary, style: theme.textTheme.titleMedium),
            if (sameAs != null)
              Text(
                l.bankPossibleDouble(sameAs!),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
              ),
            const SizedBox(height: AppSpacing.sm),
            if (item.title.isNotEmpty) Text(item.title, style: theme.textTheme.labelLarge),
            Text(item.text),
            const SizedBox(height: AppSpacing.sm),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: AppSpacing.xs,
              children: <Widget>[
                IconButton(
                  tooltip: l.bankCopy,
                  icon: const Icon(Icons.copy),
                  onPressed: () async {
                    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
                    await Clipboard.setData(ClipboardData(text: _plain));
                    messenger.showSnackBar(SnackBar(content: Text(l.bankCopied)));
                  },
                ),
                IconButton(
                  tooltip: l.bankShare,
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () => SystemDialogGuard.run(
                    () => SharePlus.instance.share(ShareParams(text: _plain)),
                  ),
                ),
                TextButton(
                  onPressed: () => ref.read(bankProvider.notifier).remove(item.id),
                  child: Text(l.bankDismiss),
                ),
                if (p.isTransaction)
                  FilledButton(
                    onPressed: () => _confirm(context, ref, p),
                    child: Text(l.confirm),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
