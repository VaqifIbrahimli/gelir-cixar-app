// "Save to phone" hands the backup bytes to the system save-as screen.

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: depend_on_referenced_packages
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gelir_cixar/features/shell/floating_nav.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'helpers/app_harness.dart';

class _Picker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  String? name;
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    name = fileName;
    this.bytes = bytes;
    return Uri.parse('content://downloads/$fileName');
  }
}

void main() {
  testWidgets('backup can be saved to the phone', (WidgetTester tester) async {
    final _Picker picker = _Picker();
    FilePickerPlatform.instance = picker;
    final AppHarness h = await pumpApp(tester);
    await h.tapTab(h.az.navSettings);
    await tester.scrollUntilVisible(find.text(h.az.backupCreate), 200,
        scrollable: find.byType(Scrollable).last);
    // Clear of the floating nav, which covers the bottom of the viewport.
    await Scrollable.ensureVisible(tester.element(find.text(h.az.backupCreate)), alignment: 0.5);
    await h.settle();
    await tester.tap(find.text(h.az.backupCreate));
    await h.settle();
    await tester.tap(find.text(h.az.backupSaveToDevice));
    await h.settle();

    expect(picker.name, matches(r'^gelir_cixar_backup_\d{8}_\d{4}\.json$'));
    expect((jsonDecode(utf8.decode(picker.bytes!)) as Map<String, dynamic>)['schemaVersion'], 5);
    expect(find.text(h.az.backupSaved), findsOneWidget);
    expect(find.byType(AppFloatingNav), findsOneWidget);
    await h.dispose();
  });
}
