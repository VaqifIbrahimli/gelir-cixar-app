import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// An app that has posted a notification while the feature was on.
class BankApp {
  const BankApp({required this.packageName, required this.label, required this.allowed});

  final String packageName;
  final String label;
  final bool allowed;
}

/// A notification waiting for confirmation. Already filtered and masked by
/// the Android side.
class BankItem {
  const BankItem({
    required this.id,
    required this.packageName,
    required this.label,
    required this.title,
    required this.text,
    required this.time,
  });

  final String id;
  final String packageName;
  final String label;
  final String title;
  final String text;
  final DateTime time;
}

typedef BankStatus = ({bool enabled, bool access});

/// The Android side (BankNotificationListener / BankNotificationStore).
abstract class BankBridge {
  Future<BankStatus> status();

  /// Switching off erases the queue, the app list and the ticks.
  Future<void> setEnabled(bool on);
  Future<List<BankApp>> apps();
  Future<void> setAllowed(String packageName, bool allowed);
  Future<List<BankItem>> items();
  Future<void> remove(String id);
  Future<void> openAccessSettings();
  Future<void> openAppSettings();
}

class ChannelBankBridge implements BankBridge {
  static const MethodChannel _channel = MethodChannel('az.vaqif.gelir_cixar/bank');

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // Not on Android.
    } on PlatformException {
      return null;
    }
  }

  Future<List<Map<Object?, Object?>>> _rows(String method) async =>
      (await _call<List<Object?>>(method))?.cast<Map<Object?, Object?>>() ??
      const <Map<Object?, Object?>>[];

  @override
  Future<BankStatus> status() async {
    final Map<Object?, Object?>? m = await _call<Map<Object?, Object?>>('status');
    return (enabled: m?['enabled'] == true, access: m?['access'] == true);
  }

  @override
  Future<void> setEnabled(bool on) => _call<void>('setEnabled', on);

  @override
  Future<List<BankApp>> apps() async => <BankApp>[
        for (final Map<Object?, Object?> m in await _rows('apps'))
          BankApp(
            packageName: m['package']! as String,
            label: m['label']! as String,
            allowed: m['allowed'] == true,
          ),
      ];

  @override
  Future<void> setAllowed(String packageName, bool allowed) =>
      _call<void>('setAllowed', <String, Object>{'package': packageName, 'allowed': allowed});

  @override
  Future<List<BankItem>> items() async => <BankItem>[
        for (final Map<Object?, Object?> m in await _rows('items'))
          BankItem(
            id: m['id']! as String,
            packageName: m['package']! as String,
            label: m['label']! as String,
            title: m['title']! as String,
            text: m['text']! as String,
            time: DateTime.fromMillisecondsSinceEpoch(m['time']! as int),
          ),
      ];

  @override
  Future<void> remove(String id) => _call<void>('remove', id);

  @override
  Future<void> openAccessSettings() => _call<void>('openAccessSettings');

  @override
  Future<void> openAppSettings() => _call<void>('openAppSettings');
}

final Provider<BankBridge> bankBridgeProvider = Provider<BankBridge>((Ref ref) => ChannelBankBridge());
