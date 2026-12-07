import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';
import '../lock/system_dialog_guard.dart';
import 'bank_bridge.dart';
import 'bank_controller.dart';

/// Switch, Android access and the apps whose notifications are read.
class BankSettingsScreen extends ConsumerStatefulWidget {
  const BankSettingsScreen({super.key});

  @override
  ConsumerState<BankSettingsScreen> createState() => _BankSettingsScreenState();
}

class _BankSettingsScreenState extends ConsumerState<BankSettingsScreen> {
  // Coming back from the system settings refreshes through the controller.
  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(() => ref.read(bankProvider.notifier).refresh()));
  }

  Future<void> _toggle(bool on) async {
    final AppLocalizations l = AppLocalizations.of(context);
    final BankController bank = ref.read(bankProvider.notifier);
    if (!on &&
        !await confirmDialog(
          context,
          title: l.bankTurnOffTitle,
          message: l.bankTurnOffBody,
          confirmLabel: l.bankTurnOff,
          destructive: true,
        )) {
      return;
    }
    await bank.setEnabled(on);
  }

  Future<void> _pickAccount(BankApp app, List<Account> accounts) async {
    final AppLocalizations l = AppLocalizations.of(context);
    final int? current = ref.read(bankProvider).defaultAccounts[app.packageName];
    // 0 = no default; account ids start at 1.
    final int? id = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        title: Text(app.label),
        children: <Widget>[
          for (final (int value, String label) in <(int, String)>[
            (0, l.bankAccountAuto),
            for (final Account a in accounts) (a.id, '${a.name} (${a.currency})'),
          ])
            ListTile(
              title: Text(label),
              selected: value == (current ?? 0),
              trailing: value == (current ?? 0) ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(ctx).pop(value),
            ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    await ref.read(bankProvider.notifier).setDefaultAccount(app.packageName, id == 0 ? null : id);
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = AppLocalizations.of(context);
    final BankState s = ref.watch(bankProvider);
    final BankBridge bridge = ref.watch(bankBridgeProvider);
    final List<Account> accounts = (ref.watch(allAccountsProvider).value ?? const <Account>[])
        .where((Account a) => !a.isArchived)
        .toList();

    Widget paragraph(String text) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
          child: Text(text),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l.bankNotifications)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          paragraph(l.bankExplain),
          SwitchListTile(
            title: Text(l.bankEnable),
            value: s.enabled,
            onChanged: _toggle,
          ),
          if (s.enabled) ...<Widget>[
            ListTile(
              leading: Icon(s.access ? Icons.check_circle_outline : Icons.error_outline),
              title: Text(s.access ? l.bankAccessGranted : l.bankAccessMissing),
              subtitle: Text(l.bankOpenAccess),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => SystemDialogGuard.run(bridge.openAccessSettings),
            ),
            paragraph(l.bankRestrictedHelp),
            paragraph(l.bankBatteryHelp),
            ListTile(
              leading: const Icon(Icons.app_settings_alt_outlined),
              title: Text(l.bankOpenAppInfo),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => SystemDialogGuard.run(bridge.openAppSettings),
            ),
            ListTile(
              leading: const Icon(Icons.pending_actions),
              title: Text(l.bankPending),
              trailing: Text('${s.items.length}'),
              onTap: () => context.push(Routes.bankPending),
            ),
            SectionHeader(l.bankApps),
            paragraph(s.apps.isEmpty ? l.bankAppsEmpty : l.bankAppsHint),
            for (final BankApp app in s.apps) ...<Widget>[
              CheckboxListTile(
                title: Text(app.label),
                subtitle: Text(app.packageName),
                value: app.allowed,
                onChanged: (bool? v) =>
                    ref.read(bankProvider.notifier).setAllowed(app.packageName, v ?? false),
              ),
              if (app.allowed)
                ListTile(
                  contentPadding:
                      const EdgeInsets.only(left: AppSpacing.xxl, right: AppSpacing.lg),
                  title: Text(l.bankDefaultAccount),
                  subtitle: Text(
                    accounts
                            .where((Account a) => a.id == s.defaultAccounts[app.packageName])
                            .firstOrNull
                            ?.name ??
                        l.bankAccountAuto,
                  ),
                  onTap: () => _pickAccount(app, accounts),
                ),
            ],
          ],
        ],
      ),
    );
  }
}
