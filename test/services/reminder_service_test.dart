import 'package:bnpb/services/reminder_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flutter_timezone');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('configureLocalTimeZoneForTest sets local location from identifier',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getLocalTimezone') {
        return <String, dynamic>{
          'identifier': 'America/Los_Angeles',
          'localizedName': 'Pacific Standard Time',
          'locale': 'en_US',
        };
      }
      return null;
    });

    final service = ReminderService.testHarness();
    await service.configureLocalTimeZoneForTest();

    expect(tz.local.name, 'America/Los_Angeles');
  });

  test('configureLocalTimeZoneForTest falls back to tz.UTC on unknown zone',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getLocalTimezone') {
        return 'Invalid/Zone';
      }
      return null;
    });

    final service = ReminderService.testHarness();
    await service.configureLocalTimeZoneForTest();

    expect(tz.local, tz.UTC);
  });

  test(
      'configureLocalTimeZoneForTest falls back to tz.UTC on PlatformException',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'UNAVAILABLE', message: 'No timezone');
    });

    final service = ReminderService.testHarness();
    await service.configureLocalTimeZoneForTest();

    expect(tz.local, tz.UTC);
  });
}
