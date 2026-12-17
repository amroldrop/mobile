import 'package:droplink/core/constants.dart';
import 'package:droplink/core/lifecycle_state.dart';
import 'package:droplink/main.dart';
import 'package:droplink/services/droplink_app_controller.dart';
import 'package:droplink/storage/saf_storage_service.dart';
import 'package:droplink/storage/secure_credential_store.dart';
import 'package:droplink/storage/settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryKeyValueAdapter implements SecureKeyValueAdapter {
  final Map<String, String> _store = {};

  @override
  Future<void> delete(String key) async => _store.remove(key);

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;
}

void main() {
  testWidgets('DropLinkApp renders disconnected dashboard and quick actions',
      (WidgetTester tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(DropLinkConstants.safMethodChannelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAvailableSpaceBytes') {
        return 10 * 1024 * 1024 * 1024;
      }
      if (call.method == 'hasTreePermission') {
        return false;
      }
      return null;
    });
    const ecoChannel = MethodChannel('com.droplink.droplink/ecosystem');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ecoChannel, (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ecoChannel, null);
    });

    SharedPreferences.setMockInitialValues({});
    final controller = DropLinkAppController(
      credentialStore: SecureCredentialStore(adapter: _InMemoryKeyValueAdapter()),
      settingsStore: SettingsStore(),
      safStorage: SafStorageService(),
    );
    await controller.initialize();

    await tester.pumpWidget(DropLinkApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('AmrolDrop'), findsOneWidget);
    expect(
      find.text(ConnectionLifecycleState.disconnected.label),
      findsOneWidget,
    );
    expect(find.text('Pair with Windows PC'), findsOneWidget);
    expect(find.text('Scan Pairing QR Code'), findsOneWidget);
    expect(find.text('Send Files'), findsOneWidget);
    expect(find.text('Receive Folder'), findsOneWidget);
    expect(find.text('No transfers yet'), findsOneWidget);

    await controller.updateThemeMode(ThemeMode.dark);
    await tester.pump();
    expect(controller.settings.themeMode, ThemeMode.dark);

    controller.dispose();
  });
}
