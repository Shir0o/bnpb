import 'dart:convert';

import 'package:bnpb/models/recurring_log_pattern.dart';
import 'package:bnpb/services/recurring_log_preferences.dart';
import 'package:bnpb/services/secure_app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../repositories/mock_db_helper.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('round-trips preferences through JSON', () {
    final preferences = RecurringLogPreferences().withPreference(
      'contact@@bible reading@@coffee',
      RecurringLogPreference(
        confirmed: true,
        spanOverride: 2,
        cadenceOverride: PatternCadence.weekdays({
          DateTime.monday,
          DateTime.tuesday,
          DateTime.wednesday,
          DateTime.thursday,
          DateTime.friday,
          DateTime.saturday,
        }),
      ),
    );

    final decoded = RecurringLogPreferences.fromJson(preferences.toJson());
    final value = decoded.preferenceFor('contact@@bible reading@@coffee');

    expect(value.confirmed, isTrue);
    expect(value.spanOverride, 2);
    final cadence = value.cadenceOverride as PatternCadence;
    expect(cadence.weekdays, hasLength(6));
  });

  test('stores and loads preferences in encrypted app state', () async {
    final db = MockDBHelper();
    final store = RecurringLogPreferenceStore(
      store: SecureAppStateStore(dbHelper: db),
    );
    final preferences = RecurringLogPreferences().withPreference(
      'contact@@workout@@in person',
      const RecurringLogPreference(confirmed: true),
    );

    await store.save(preferences);
    final loaded = await store.load();

    expect(
      loaded.preferenceFor('contact@@workout@@in person').confirmed,
      isTrue,
    );
    expect(db.appState.containsKey('recurring_log.preferences'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('recurring_log.preferences'), isFalse);
  });

  test('migrates legacy preference metadata out of SharedPreferences',
      () async {
    SharedPreferences.setMockInitialValues({
      'recurring_log.preferences': jsonEncode({
        'contact@@workout@@in person': {'confirmed': true},
      }),
    });
    final db = MockDBHelper();
    final store = RecurringLogPreferenceStore(
      store: SecureAppStateStore(dbHelper: db),
    );

    final loaded = await store.load();

    expect(
      loaded.preferenceFor('contact@@workout@@in person').confirmed,
      isTrue,
    );
    expect(db.appState.containsKey('recurring_log.preferences'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('recurring_log.preferences'), isFalse);
  });

  test('round-trips combined-pattern preferences through JSON', () {
    final preferences = RecurringLogPreferences({
      'bible reading@@coffee@@alice,bob': RecurringLogPreference(
        confirmed: true,
        displayNameOverride: 'Group reading',
        canonicalIdentity: const PatternIdentity(
          activity: 'bible reading',
          medium: 'coffee',
          participantIds: ['alice', 'bob'],
        ),
      ),
      'alice@@bible reading@@coffee': const RecurringLogPreference(
        mergedIntoKey: 'bible reading@@coffee@@alice,bob',
      ),
    });

    final decoded = RecurringLogPreferences.fromJson(preferences.toJson());

    final combined = decoded.preferenceFor('bible reading@@coffee@@alice,bob');
    expect(combined.confirmed, isTrue);
    expect(combined.displayNameOverride, 'Group reading');
    expect(combined.canonicalIdentity?.participantIds, ['alice', 'bob']);
    expect(
      decoded.preferenceFor('alice@@bible reading@@coffee').mergedIntoKey,
      'bible reading@@coffee@@alice,bob',
    );
  });
}
