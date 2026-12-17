import 'dart:convert';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/secure_app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../repositories/mock_db_helper.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DBHelper.resetTestOverride();
  });

  tearDown(() {
    DBHelper.resetTestOverride();
  });

  test('stores and reads values through the encrypted app state table',
      () async {
    final db = MockDBHelper();
    final store = SecureAppStateStore(dbHelper: db);

    await store.writeString('some.key', 'private value');

    expect(db.appState['some.key'], 'private value');
    expect(await store.readString('some.key'), 'private value');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('some.key'), isFalse);
  });

  test('migrates legacy SharedPreferences values and removes the plaintext',
      () async {
    final legacy = jsonEncode({
      'c1@@coffee@@alice': {'confirmed': true},
    });
    SharedPreferences.setMockInitialValues({
      'recurring_log.preferences': legacy,
    });
    final db = MockDBHelper();
    final store = SecureAppStateStore(dbHelper: db);

    final value = await store.readString('recurring_log.preferences');

    expect(value, legacy);
    expect(db.appState['recurring_log.preferences'], legacy);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('recurring_log.preferences'), isFalse);
  });

  test('migrates legacy string lists into encrypted JSON lists', () async {
    SharedPreferences.setMockInitialValues({
      'review.stageSuggestions.dismissed': ['c1:Second contact'],
    });
    final db = MockDBHelper();
    final store = SecureAppStateStore(dbHelper: db);

    final values =
        await store.readStringList('review.stageSuggestions.dismissed');

    expect(values, ['c1:Second contact']);
    expect(
      db.appState['review.stageSuggestions.dismissed'],
      jsonEncode(['c1:Second contact']),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('review.stageSuggestions.dismissed'), isFalse);
  });

  test('analytics insight store round-trips dismissed ids', () async {
    final db = MockDBHelper();
    DBHelper.overrideForTest(db);
    const store = AnalyticsInsightStore();

    await store.saveDismissed({'insight-1', 'insight-2'});

    expect(await store.loadDismissed(), {'insight-1', 'insight-2'});
    expect(db.appState.containsKey(AnalyticsInsightStore.key), isTrue);
  });
}
