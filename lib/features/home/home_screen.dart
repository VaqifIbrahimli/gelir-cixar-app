import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/router.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';
import '../accounts/monthly_check.dart';
import '../bank_notify/bank_controller.dart';
import '../settings/exchange_rates_screen.dart';
import '../settings/rate_sync_controller.dart';
import '../settings/settings_controller.dart';
import '../transactions/widgets/tx_tile.dart';
import '../transactions/widgets/tx_detail_sheet.dart';
import 'widgets/card_carousel.dart';
import 'widgets/home_cards.dart';
import 'widgets/totals_card.dart';

const TxFilter _recentFilter = TxFilter(limit: 5);

/// "Sabahınız xeyir" … by local time (DESIGN.md §13.6).
String greetingFor(AppLocalizations l, DateTime now) {
  final int h = now.hour;
  if (h >= 5 && h < 12) return l.greetingMorning;
  if (h >= 12 && h < 18) return l.greetingAfternoon;
  if (h >= 18 && h < 23) return l.greetingEvening;
  return l.greetingNight;
}

/// Home (DESIGN.md §13): greeting, balance card, week, budgets, holdings,
/// accounts, recent transactions.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  // Recompute the greeting when the app comes back to the foreground.
  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: () => mounted ? setState(() {}) : null,
  );

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final AppLocalizations l = AppLocalizations.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String lang = ref.read(languageProvider);
    AppHaptics.confirm();
    ref
      ..invalidate(dailyExpensesProvider)
      ..invalidate(accountBalancesProvider)
      ..invalidate(holdingsProvider);
    if (!ref.read(rateSyncProvider).enabled) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return;
    }
    CbarFailure? f;
    try {
      f = await ref
          .read(rateSyncProvider.notifier)
          .refresh()
          .timeout(const Duration(seconds: 8));
    } on TimeoutException {
      f = CbarFailure.offline;
    }
    final RateSyncState s = ref.read(rateSyncProvider);
    if (f == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            l.ratesUpdatedAt(Fmt.time(s.fetchedAt ?? DateTime.now(), lang)),
          ),
        ),
      );
    } else if (f == CbarFailure.offline) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            s.bulletinDate == null
                ? l.ratesErrorOffline
                : l.ratesOfflineUsingLast(Fmt.date(s.bulletinDate!, lang)),
          ),
        ),
      );
    } else {
      messenger.showSnackBar(SnackBar(content: Text(rateSyncErrorText(l, f))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = AppLocalizations.of(context);
    final String lang = ref.watch(languageProvider);
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<TxDetails>> recent = ref.watch(
      transactionsProvider(_recentFilter),
    );
    final DateTime now = DateTime.now();
    final int pending = ref.watch(bankProvider.select((BankState s) => s.pendingCount));
    final String date = DateFormat('EEEE, d MMMM', lang).format(now);

    Widget section(Widget child, int index) => SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.section,
      ),
      sliver: SliverToBoxAdapter(
        child: StaggerIn(index: index, child: child),
      ),
    );

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: <Widget>[
            SliverAppBar.large(title: Text(greetingFor(l, now))),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  '${date[0].toUpperCase()}${date.substring(1)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SliverPadding(
              padding: EdgeInsets.only(bottom: AppSpacing.sm),
              sliver: SliverToBoxAdapter(child: StaggerIn(index: 0, child: HomeCardCarousel())),
            ),
            if (ref.watch(monthlyCheckProvider).isDue(now)) section(const _MonthlyCheckCard(), 1),
            if (pending > 0)
              section(
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.pending_actions),
                    title: Text(l.bankPending),
                    subtitle: Text(l.bankPendingCount(pending)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(Routes.bankPending),
                  ),
                ),
                1,
              ),
            section(const MonthStrip(), 1),
            section(const WeekCard(), 1),
            // Budgets switched off: the card goes and the rest moves up.
            if (ref.watch(settingsProvider).budgetsEnabled) section(const BudgetSummaryCard(), 2),
            SliverToBoxAdapter(
              child: StaggerIn(
                index: 3,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                  ),
                  child: Column(
                    children: <Widget>[
                      const HoldingsCard(),
                      // Keep the 24dp rhythm only when the card is shown.
                      if ((ref.watch(holdingsProvider).value ??
                              const <HoldingWithValue>[])
                          .isNotEmpty)
                        const SizedBox(height: AppSpacing.section),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SectionHeader(
                l.recentTransactions,
                trailing: TextButton(
                  onPressed: () => context.go(Routes.transactions),
                  child: Text(l.seeAll),
                ),
              ),
            ),
            ...recent.when(
              data: (List<TxDetails> items) => items.isEmpty
                  ? <Widget>[
                      SliverToBoxAdapter(
                        child: EmptyState(
                          icon: Icons.receipt_long,
                          title: l.emptyTransactionsTitle,
                          body: l.emptyTransactionsBody,
                          actionLabel: l.addTransaction,
                          onAction: () => context.push(Routes.newTransaction()),
                        ),
                      ),
                    ]
                  : <Widget>[
                      AnimatedDiffSliverList<TxDetails>(
                        items: groupBonusPairs(items),
                        keyOf: (TxDetails t) => t.tx.id,
                        itemBuilder:
                            (BuildContext context, TxDetails t, int i) =>
                                TxTile(
                                  item: t,
                                  onTap: () => showTxDetailSheet(context, t),
                                ),
                      ),
                    ],
              loading: () => const <Widget>[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(AppSpacing.xxl),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              ],
              error: (Object e, _) => <Widget>[
                SliverToBoxAdapter(child: Center(child: Text(l.genericError))),
              ],
            ),
            // Room for the floating navigation.
            SliverToBoxAdapter(child: SizedBox(height: AppNav.contentInset(context))),
          ],
        ),
      ),
    );
  }
}

/// Shown from the 1st of a month until the balances are checked or skipped.
class _MonthlyCheckCard extends ConsumerWidget {
  const _MonthlyCheckCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocalizations l = AppLocalizations.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: AppSpacing.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l.monthlyCheckNotificationTitle, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(l.monthlyCheckNotificationBody),
            const SizedBox(height: AppSpacing.sm),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: AppSpacing.sm,
              children: <Widget>[
                TextButton(
                  onPressed: () => ref.read(monthlyCheckProvider.notifier).markChecked(),
                  child: Text(l.monthlyCheckSkip),
                ),
                FilledButton(
                  onPressed: () => context.push(Routes.balanceCheck()),
                  child: Text(l.checkBalances),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
