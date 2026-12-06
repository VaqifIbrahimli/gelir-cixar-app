import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';
import '../settings/settings_controller.dart';
import 'monthly_check.dart';

/// "What is really on the card?" for one account ([accountId]) or for every
/// active one. Changed fields are recorded as balance corrections.
class BalanceCheckScreen extends ConsumerStatefulWidget {
  const BalanceCheckScreen({super.key, this.accountId});

  final int? accountId;

  @override
  ConsumerState<BalanceCheckScreen> createState() => _BalanceCheckScreenState();
}

class _BalanceCheckScreenState extends ConsumerState<BalanceCheckScreen> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  final Map<int, TextEditingController> _fields = <int, TextEditingController>{};

  /// What each field was prefilled with: an untouched field writes nothing.
  final Map<int, String> _prefill = <int, String>{};
  bool _saving = false;

  // A difference of two valid balances must still be a valid amount.
  static const int _limit = BackupService.maxAmountMinor ~/ 2;

  @override
  void dispose() {
    for (final TextEditingController c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  int? _parse(String text) {
    final int? v = Fmt.parseMinor(text);
    return v == null || v.abs() > _limit ? null : v;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final AppLocalizations l = AppLocalizations.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    final AccountRepository repo = ref.read(accountRepositoryProvider);
    int changed = 0;
    for (final MapEntry<int, TextEditingController> e in _fields.entries) {
      if (e.value.text == _prefill[e.key]) continue;
      if (await repo.setBalance(e.key, _parse(e.value.text)!)) changed++;
    }
    if (widget.accountId == null) {
      await ref.read(monthlyCheckProvider.notifier).markChecked();
    }
    messenger.showSnackBar(
      SnackBar(content: Text(changed == 0 ? l.balancesUnchanged : l.balancesUpdated)),
    );
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = AppLocalizations.of(context);
    final String lang = ref.watch(languageProvider);
    final ThemeData theme = Theme.of(context);
    final List<AccountWithBalance>? all = ref.watch(allAccountBalancesProvider).value;
    final List<AccountWithBalance> shown = <AccountWithBalance>[
      for (final AccountWithBalance a in all ?? const <AccountWithBalance>[])
        if (widget.accountId == null ? !a.account.isArchived : a.account.id == widget.accountId) a,
    ];

    return Scaffold(
      appBar: AppBar(title: Text(widget.accountId == null ? l.checkBalances : l.correctBalance)),
      body: SafeArea(
        child: all == null
            ? const Center(child: CircularProgressIndicator())
            : Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  children: <Widget>[
                    Text(
                      l.balanceCheckHint,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    for (final AccountWithBalance a in shown) ...<Widget>[
                      TextFormField(
                        key: ValueKey<int>(a.account.id),
                        controller: _fields.putIfAbsent(a.account.id, () {
                          final String text = Fmt.editable(a.balance, lang);
                          _prefill[a.account.id] = text;
                          return TextEditingController(text: text);
                        }),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                        decoration: AppTheme.inputDecoration(
                          context,
                          label: a.account.name,
                          suffixIcon: Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Text(a.account.currency),
                          ),
                        ).copyWith(helperText: l.balanceInApp(Fmt.money(a.balance, a.account.currency, lang))),
                        validator: (String? v) => _parse(v ?? '') == null ? l.invalidAmount : null,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    FilledButton(onPressed: _saving ? null : _save, child: Text(l.save)),
                  ],
                ),
              ),
      ),
    );
  }
}
