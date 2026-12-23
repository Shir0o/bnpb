import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:path/path.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../services/security_service.dart';
import '../constants/storage.dart';

// DAOs
import 'daos/candidate_interaction_dao.dart';
import 'daos/contact_dao.dart';
import 'daos/contact_prayed_dao.dart';
import 'daos/interaction_dao.dart';
import 'daos/prayer_request_dao.dart';
import 'daos/relationship_dao.dart';
import 'daos/prayer_list_dao.dart';

// Models
import '../models/contact.dart';
import '../models/interaction.dart';
import '../models/notification_preference.dart';
import '../models/prayer_request.dart';
import '../models/candidate_interaction.dart';
import '../models/prayer_list.dart';
import '../models/relationship.dart';
import '../models/stage_move.dart';

class DBHelper {
  static const _dbVersion = 27;

  static final DBHelper _instance = DBHelper._();
  static DBHelper? _testOverride;
  static Database? _database;

  DBHelper._();

  @visibleForTesting
  DBHelper.testHarness();

  factory DBHelper() => _testOverride ?? _instance;

  @visibleForTesting
  static void overrideForTest(DBHelper dbHelper) {
    _testOverride = dbHelper;
  }

  @visibleForTesting
  static void resetTestOverride() {
    _testOverride = null;
  }

  // DAO Instances
  late final ContactDao contactDao = ContactDao(this);
  late final InteractionDao interactionDao = InteractionDao(this);
  late final PrayerRequestDao prayerRequestDao = PrayerRequestDao(this);
  late final RelationshipDao relationshipDao = RelationshipDao(this);
  late final PrayerListDao prayerListDao = PrayerListDao(this);
  late final ContactPrayedDao contactPrayedDao = ContactPrayedDao(this);
  late final CandidateInteractionDao candidateInteractionDao =
      CandidateInteractionDao(this);

  @visibleForTesting
  static void setDatabaseForTest(Database db) {
    _database = db;
  }

  @visibleForTesting
  Future<void> createSchemaForTest(Database db) => _createSchema(db);

  @visibleForTesting
  Future<void> migrateForTest(Database db, int oldVersion, int newVersion) =>
      _migrate(db, oldVersion, newVersion);

  Future<Database> get database {
    if (_database != null) {
      return Future.value(_database!);
    }
    return _initDatabase().then((db) {
      _database = db;
      return db;
    });
  }

  /// Closes the cached database instance and clears the static reference.
  Future<void> close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final encryptionKey = await SecurityService().obtainDatabaseKey();
    return openDatabase(
      join(dbPath, StorageConstants.databaseFileName),
      version: _dbVersion,
      password: encryptionKey,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        await _migrate(db, oldVersion, newVersion);
      },
    );
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE contacts (
        id TEXT PRIMARY KEY,
        firstName TEXT,
        middleName TEXT,
        lastName TEXT NULL,
        nickname TEXT,
        location TEXT,
        email TEXT,
        phone TEXT,
        notes TEXT,
        stage TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE meet_contexts (
        contactId TEXT PRIMARY KEY,
        firstMeetingNotes TEXT,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE interactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        occurredAt TEXT NOT NULL,
        summary TEXT NOT NULL,
        medium TEXT NOT NULL,
        location TEXT,
        attachments TEXT,
        markForPrayer INTEGER NOT NULL DEFAULT 0,
        followUpAt TEXT,
        durationMinutes INTEGER,
        notes TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE interaction_participants (
        interactionId INTEGER NOT NULL,
        contactId TEXT NOT NULL,
        PRIMARY KEY(interactionId, contactId),
        FOREIGN KEY(interactionId) REFERENCES interactions(id) ON DELETE CASCADE,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE relationships (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sourceContactId TEXT NOT NULL,
        targetContactId TEXT NOT NULL,
        type TEXT NOT NULL,
        notes TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        FOREIGN KEY(sourceContactId) REFERENCES contacts(id) ON DELETE CASCADE,
        FOREIGN KEY(targetContactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE stage_moves (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        contactId TEXT NOT NULL,
        fromStage TEXT,
        toStage TEXT NOT NULL,
        movedAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE prayer_requests (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        -- Nullable since v25: a general prayer has no contact attached;
        -- participantIds in prayer_request_participants stay the source of truth.
        contactId TEXT,
        interactionId INTEGER,
        description TEXT NOT NULL,
        status TEXT NOT NULL,
        requestedAt TEXT NOT NULL,
        answeredAt TEXT,
        category TEXT,
        reflectionNotes TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT,
        archivedAt TEXT,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE,
        FOREIGN KEY(interactionId) REFERENCES interactions(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE notification_preferences (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        scopeType TEXT NOT NULL,
        scopeId TEXT NOT NULL,
        channel TEXT NOT NULL,
        enabled INTEGER NOT NULL,
        leadTimeMinutes INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
        CREATE UNIQUE INDEX idx_notification_preferences_scope
      ON notification_preferences(scopeType, scopeId, channel)
    ''');

    await db.execute('''
      CREATE TABLE prayer_lists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        color TEXT,
        displayIndex INTEGER NOT NULL DEFAULT 0, updatedAt TEXT NOT NULL DEFAULT (datetime('now')), deletedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE prayer_list_members (
        listId TEXT NOT NULL,
        contactId TEXT NOT NULL,
        PRIMARY KEY(listId, contactId),
        FOREIGN KEY(listId) REFERENCES prayer_lists(id) ON DELETE CASCADE,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE prayer_request_participants (
        prayerRequestId INTEGER NOT NULL,
        contactId TEXT NOT NULL,
        PRIMARY KEY(prayerRequestId, contactId),
        FOREIGN KEY(prayerRequestId) REFERENCES prayer_requests(id) ON DELETE CASCADE,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');

    await _createPrayedLog(db);
    await _createContactPrayedLog(db);
    await _createCandidateInteractions(db);
    await _createAppState(db);
  }

  /// Encrypted key/value store for app state that used to live in plaintext
  /// SharedPreferences (relationship metadata and dismissals).
  Future<void> _createAppState(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_state (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now'))
      )
    ''');
  }

  /// Staging queue for time tracking CSV candidates. Synced
  /// across devices like other tables; contact references in
  /// `matchedContactIds` are deliberately not foreign keys.
  Future<void> _createCandidateInteractions(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS candidate_interactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT UNIQUE,
        fingerprint TEXT NOT NULL UNIQUE,
        occurredAt TEXT,
        durationMinutes INTEGER,
        activityName TEXT NOT NULL DEFAULT '',
        summary TEXT NOT NULL DEFAULT '',
        medium TEXT NOT NULL DEFAULT 'In Person',
        rawComment TEXT NOT NULL DEFAULT '',
        matchedContactIds TEXT NOT NULL DEFAULT '[]',
        selected INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'pending',
        possibleDuplicateOf TEXT,
        duplicateReason TEXT,
        createdInteractionSyncId TEXT,
        statusChangedAt TEXT,
        updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z',
        deletedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_candidate_interactions_status_time
      ON candidate_interactions(status, occurredAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_candidate_interactions_upd
      ON candidate_interactions(updatedAt)
    ''');
  }

  // No foreign key on prayerRequestId: contact saves re-insert prayer_requests
  // rows with INSERT OR REPLACE, which would cascade-delete the log.
  Future<void> _createPrayedLog(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS prayer_request_prayed_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        prayerRequestId INTEGER NOT NULL,
        prayedAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_prayed_log_request
      ON prayer_request_prayed_log(prayerRequestId)
    ''');
  }

  // No foreign key on contactId, for the same reason as the prayed log above:
  // contact saves may re-insert contact rows.
  Future<void> _createContactPrayedLog(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS contact_prayed_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        contactId TEXT NOT NULL,
        prayedAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_contact_prayed_log_contact
      ON contact_prayed_log(contactId)
    ''');
  }

  Future<void> _migrate(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE contacts ADD COLUMN nickname TEXT');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS contact_tags (
          contactId TEXT,
          tag TEXT,
          PRIMARY KEY(contactId, tag),
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS meet_contexts (
          contactId TEXT PRIMARY KEY,
          firstMeetingNotes TEXT,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');
    }

    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS relationships (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sourceContactId TEXT NOT NULL,
          targetContactId TEXT NOT NULL,
          type TEXT NOT NULL,
          notes TEXT,
          FOREIGN KEY(sourceContactId) REFERENCES contacts(id) ON DELETE CASCADE,
          FOREIGN KEY(targetContactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');
    }

    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS interactions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          contactId TEXT NOT NULL,
          occurredAt TEXT NOT NULL,
          summary TEXT NOT NULL,
          medium TEXT NOT NULL,
          location TEXT,
          attachments TEXT,
          markForPrayer INTEGER NOT NULL DEFAULT 0,
          followUpAt TEXT,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');

      final legacyRows = await db.query('contacts', columns: ['id', 'history']);
      final batch = db.batch();
      final now = DateTime.now().toIso8601String();
      for (final row in legacyRows) {
        final contactId = row['id'] as String;
        final historyJson = row['history'] as String?;
        if (historyJson == null || historyJson.isEmpty) {
          continue;
        }

        final decoded = jsonDecode(historyJson) as List<dynamic>;
        for (final entry in decoded) {
          final entryMap = Map<String, dynamic>.from(
            entry as Map<String, dynamic>,
          );
          final summary = (entryMap['detail'] ?? '').toString();
          if (summary.isEmpty) continue;
          final occurredAt = entryMap['date'] as String? ?? now;

          batch.insert('interactions', {
            'contactId': contactId,
            'occurredAt': occurredAt,
            'summary': summary,
            'medium': 'unspecified',
            'attachments': jsonEncode([]),
          });
        }
      }
      await batch.commit(noResult: true);

      await db.execute('UPDATE contacts SET history = NULL');
    }

    if (oldVersion < 5) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS prayer_requests (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          contactId TEXT NOT NULL,
          interactionId INTEGER,
          description TEXT NOT NULL,
          status TEXT NOT NULL,
          requestedAt TEXT NOT NULL,
          answeredAt TEXT,
          category TEXT,
          reflectionNotes TEXT,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE,
          FOREIGN KEY(interactionId) REFERENCES interactions(id) ON DELETE SET NULL
        )
      ''');
    }

    if (oldVersion < 6) {
      await db.execute(
        'ALTER TABLE interactions ADD COLUMN durationMinutes INTEGER',
      );
      await db.execute('ALTER TABLE interactions ADD COLUMN category TEXT');
    }

    if (oldVersion < 7) {
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN keywords TEXT DEFAULT '[]'",
      );
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN photoCues TEXT DEFAULT '[]'",
      );
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN reminderCues TEXT DEFAULT '[]'",
      );
    }

    if (oldVersion < 8) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS notification_preferences (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          scopeType TEXT NOT NULL,
          scopeId TEXT NOT NULL,
          channel TEXT NOT NULL,
          enabled INTEGER NOT NULL,
          leadTimeMinutes INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_notification_preferences_scope
        ON notification_preferences(scopeType, scopeId, channel)
      ''');
    }

    if (oldVersion < 9) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS meet_contexts_new (
          contactId TEXT PRIMARY KEY,
          firstMeetingNotes TEXT,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');

      await db.execute('''
        INSERT INTO meet_contexts_new (contactId, firstMeetingNotes)
        SELECT contactId, firstMeetingNotes FROM meet_contexts
      ''');

      await db.execute('DROP TABLE IF EXISTS meet_contexts');
      await db.execute('ALTER TABLE meet_contexts_new RENAME TO meet_contexts');
    }

    if (oldVersion < 10) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS attendance_sessions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL,
          sessionDate TEXT NOT NULL,
          location TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS attendance_entries (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sessionId INTEGER NOT NULL,
          contactId TEXT NOT NULL,
          status TEXT NOT NULL,
          FOREIGN KEY(sessionId) REFERENCES attendance_sessions(id) ON DELETE CASCADE,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE,
        UNIQUE(sessionId, contactId)
      )
    ''');
    }

    if (oldVersion < 11) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS interactions_new (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          occurredAt TEXT NOT NULL,
          summary TEXT NOT NULL,
          medium TEXT NOT NULL,
          location TEXT,
          attachments TEXT,
          markForPrayer INTEGER NOT NULL DEFAULT 0,
          followUpAt TEXT,
          durationMinutes INTEGER,
          category TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS interaction_participants (
          interactionId INTEGER NOT NULL,
          contactId TEXT NOT NULL,
          PRIMARY KEY(interactionId, contactId),
          FOREIGN KEY(interactionId) REFERENCES interactions_new(id) ON DELETE CASCADE,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');

      await db.execute('''
        INSERT INTO interactions_new (
          id, occurredAt, summary, medium, location, attachments,
          markForPrayer, followUpAt, durationMinutes, category
        )
        SELECT
          id, occurredAt, summary, medium, location, attachments,
          markForPrayer, followUpAt, durationMinutes, category
        FROM interactions
      ''');

      await db.execute('''
        INSERT OR IGNORE INTO interaction_participants (interactionId, contactId)
        SELECT id, contactId FROM interactions
      ''');

      await db.execute('DROP TABLE IF EXISTS interactions');
      await db.execute('ALTER TABLE interactions_new RENAME TO interactions');
    }

    if (oldVersion < 12) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS prayer_lists (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          description TEXT,
          color TEXT,
          displayIndex INTEGER NOT NULL DEFAULT 0, updatedAt TEXT NOT NULL DEFAULT (datetime('now')), deletedAt TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS prayer_list_members (
          listId TEXT NOT NULL,
          contactId TEXT NOT NULL,
          PRIMARY KEY(listId, contactId),
          FOREIGN KEY(listId) REFERENCES prayer_lists(id) ON DELETE CASCADE,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');
    }

    if (oldVersion < 13) {
      await db.execute('ALTER TABLE contacts ADD COLUMN notes TEXT');
    }

    if (oldVersion < 14) {
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z'",
      );
      await db.execute("ALTER TABLE contacts ADD COLUMN deletedAt TEXT");

      await db.execute("ALTER TABLE interactions ADD COLUMN syncId TEXT");
      await db.execute(
        "ALTER TABLE interactions ADD COLUMN updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z'",
      );
      await db.execute("ALTER TABLE interactions ADD COLUMN deletedAt TEXT");

      await db.execute(
        "UPDATE interactions SET syncId = lower(hex(randomblob(16))) WHERE syncId IS NULL",
      );

      await db.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_interactions_syncId ON interactions(syncId)",
      );

      await db.execute("ALTER TABLE prayer_requests ADD COLUMN syncId TEXT");
      await db.execute(
        "ALTER TABLE prayer_requests ADD COLUMN updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z'",
      );
      await db.execute("ALTER TABLE prayer_requests ADD COLUMN deletedAt TEXT");

      await db.execute(
        "UPDATE prayer_requests SET syncId = lower(hex(randomblob(16))) WHERE syncId IS NULL",
      );
      await db.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_prayer_requests_syncId ON prayer_requests(syncId)",
      );
    }

    if (oldVersion < 15) {
      await db.execute('ALTER TABLE contacts ADD COLUMN email TEXT');
      await db.execute('ALTER TABLE contacts ADD COLUMN phone TEXT');
    }
    if (oldVersion < 16) {
      await db.execute(
        "ALTER TABLE prayer_lists ADD COLUMN updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z'",
      );
      await db.execute('ALTER TABLE prayer_lists ADD COLUMN deletedAt TEXT');
    }
    if (oldVersion < 17) {
      final columns = await db.rawQuery('PRAGMA table_info(interactions)');
      final hasCategory = columns.any((column) => column['name'] == 'category');
      final hasNotes = columns.any((column) => column['name'] == 'notes');

      if (hasCategory && !hasNotes) {
        await db.execute(
          'ALTER TABLE interactions RENAME COLUMN category TO notes',
        );
      }
    }
    if (oldVersion < 18) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS prayer_request_participants (
          prayerRequestId INTEGER NOT NULL,
          contactId TEXT NOT NULL,
          PRIMARY KEY(prayerRequestId, contactId),
          FOREIGN KEY(prayerRequestId) REFERENCES prayer_requests(id) ON DELETE CASCADE,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');

      await db.execute('''
        INSERT OR IGNORE INTO prayer_request_participants (prayerRequestId, contactId)
        SELECT id, contactId FROM prayer_requests
      ''');
    }
    if (oldVersion < 19) {
      await db.execute('DROP TABLE IF EXISTS contact_tags');
      final columns = await db.rawQuery('PRAGMA table_info(contacts)');
      final names = columns.map((c) => c['name'] as String).toSet();
      for (final col in ['keywords', 'photoCues', 'reminderCues']) {
        if (names.contains(col)) {
          await db.execute('ALTER TABLE contacts DROP COLUMN $col');
        }
      }
    }
    if (oldVersion < 20) {
      await db.execute('''
        ALTER TABLE relationships ADD COLUMN updatedAt TEXT NOT NULL DEFAULT (datetime('now'))
      ''');
    }
    if (oldVersion < 21) {
      final columns = await db.rawQuery('PRAGMA table_info(contacts)');
      final names = columns.map((c) => c['name'] as String).toSet();
      if (!names.contains('stage')) {
        await db.execute('ALTER TABLE contacts ADD COLUMN stage TEXT');
      }
      await db.execute('''
        CREATE TABLE IF NOT EXISTS stage_moves (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          syncId TEXT NOT NULL UNIQUE,
          contactId TEXT NOT NULL,
          fromStage TEXT,
          toStage TEXT NOT NULL,
          movedAt TEXT NOT NULL,
          updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
          deletedAt TEXT,
          FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
        )
      ''');
    }
    if (oldVersion < 23) {
      await _createCandidateInteractions(db);
    }
    if (oldVersion < 24) {
      final columns = await db.rawQuery(
        'PRAGMA table_info(candidate_interactions)',
      );
      final names = columns.map((c) => c['name'] as String).toSet();
      if (!names.contains('statusChangedAt')) {
        await db.execute(
          'ALTER TABLE candidate_interactions ADD COLUMN statusChangedAt TEXT',
        );
      }
    }
    if (oldVersion < 22) {
      final columns = await db.rawQuery('PRAGMA table_info(prayer_requests)');
      final names = columns.map((c) => c['name'] as String).toSet();
      if (!names.contains('archivedAt')) {
        await db
            .execute('ALTER TABLE prayer_requests ADD COLUMN archivedAt TEXT');
      }
      await _createPrayedLog(db);
    }
    if (oldVersion < 25) {
      await _makePrayerContactIdNullable(db);
    }
    if (oldVersion < 26) {
      await _createAppState(db);
    }
    if (oldVersion < 27) {
      await _createContactPrayedLog(db);
    }
  }

  /// v25: `prayer_requests.contactId` becomes nullable so a request can be a
  /// general prayer with zero contacts. SQLite cannot drop NOT NULL in place,
  /// so the table is rebuilt. Participant rows and the prayed log are backed
  /// up and reinserted: dropping the old table cascades away the participants
  /// (the child table's FK targets it), and the prayed log must not be lost.
  /// `participantIds` stay the source of truth; contactId is written null for
  /// zero-contact rows.
  Future<void> _makePrayerContactIdNullable(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(prayer_requests)');
    final names = columns.map((c) => c['name'] as String).toSet();
    final contactColumn = columns.firstWhere(
      (c) => c['name'] == 'contactId',
      orElse: () => <String, Object?>{},
    );
    // Fresh installs already have the nullable column; skip the rebuild.
    if (names.contains('contactId') && contactColumn['notnull'] != 1) {
      return;
    }

    // Legacy rows with an empty or dangling contactId would fail the FK on
    // the rebuilt table; the SELECT below converts them to general prayers.
    // Participant rows get the same treatment by only copying valid ones.
    await db.execute('''
      CREATE TABLE prayer_requests_v25 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        contactId TEXT,
        interactionId INTEGER,
        description TEXT NOT NULL,
        status TEXT NOT NULL,
        requestedAt TEXT NOT NULL,
        answeredAt TEXT,
        category TEXT,
        reflectionNotes TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT,
        archivedAt TEXT,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE,
        FOREIGN KEY(interactionId) REFERENCES interactions(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      INSERT INTO prayer_requests_v25 (
        id, syncId, contactId, interactionId, description, status,
        requestedAt, answeredAt, category, reflectionNotes, updatedAt,
        deletedAt, archivedAt
      )
      SELECT
        id,
        syncId,
        CASE
          WHEN contactId = ''
            OR NOT EXISTS (SELECT 1 FROM contacts c WHERE c.id = prayer_requests.contactId)
          THEN NULL
          ELSE contactId
        END,
        CASE
          WHEN interactionId IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM interactions i WHERE i.id = prayer_requests.interactionId)
          THEN NULL
          ELSE interactionId
        END,
        description, status,
        requestedAt, answeredAt, category, reflectionNotes, updatedAt,
        deletedAt, archivedAt
      FROM prayer_requests
    ''');

    // Dropping the old table cascade-deletes the participants; copy only the
    // rows that survive both foreign keys, then reinsert after the new table
    // takes the old name.
    await db.execute('''
      CREATE TABLE prayer_request_participants_v25 AS
      SELECT p.prayerRequestId, p.contactId
      FROM prayer_request_participants p
      WHERE EXISTS (SELECT 1 FROM prayer_requests r WHERE r.id = p.prayerRequestId)
        AND EXISTS (SELECT 1 FROM contacts c WHERE c.id = p.contactId)
    ''');

    await db.execute('DROP TABLE prayer_requests');
    await db.execute(
      'ALTER TABLE prayer_requests_v25 RENAME TO prayer_requests',
    );

    // The old child table can still hold rows whose prayerRequestId was
    // already dangling; DROP TABLE does not cascade those. Clear it before
    // restoring only the valid backup rows.
    await db.execute('DELETE FROM prayer_request_participants');
    await db.execute('''
      INSERT OR IGNORE INTO prayer_request_participants
      SELECT prayerRequestId, contactId FROM prayer_request_participants_v25
    ''');
    await db.execute('DROP TABLE prayer_request_participants_v25');

    // The old table's unique syncId index was dropped with it.
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_prayer_requests_syncId '
      'ON prayer_requests(syncId)',
    );
  }

  Future<Map<String, dynamic>> getGlobalMetadata() async {
    final db = await database;
    final contactCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM contacts WHERE deletedAt IS NULL',
          ),
        ) ??
        0;
    final interactionCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM interactions WHERE deletedAt IS NULL',
          ),
        ) ??
        0;
    final prayerCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM prayer_requests WHERE deletedAt IS NULL',
          ),
        ) ??
        0;

    final lastUpdateRow = await db.rawQuery('''
      SELECT MAX(updatedAt) as maxUpdate FROM (
        SELECT updatedAt FROM contacts WHERE deletedAt IS NULL
        UNION ALL
        SELECT updatedAt FROM interactions WHERE deletedAt IS NULL
        UNION ALL
        SELECT updatedAt FROM prayer_requests WHERE deletedAt IS NULL
      )
    ''');
    final lastUpdate = lastUpdateRow.first['maxUpdate'] as String?;

    return {
      'contactCount': contactCount,
      'interactionCount': interactionCount,
      'prayerCount': prayerCount,
      'lastUpdate': lastUpdate,
    };
  }

  // --- Encrypted app state ---

  Future<String?> getAppState(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setAppState(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_state',
      {
        'key': key,
        'value': value,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteAppState(String key) async {
    final db = await database;
    await db.delete('app_state', where: 'key = ?', whereArgs: [key]);
  }

  // --- Maintenance Methods ---

  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('candidate_interactions');
      await txn.delete('meet_contexts');
      await txn.delete('interaction_participants');
      await txn.delete('interactions');
      await txn.delete('relationships');
      await txn.delete('stage_moves');
      await txn.delete('prayer_request_participants');
      await txn.delete('prayer_request_prayed_log');
      await txn.delete('contact_prayed_log');
      await txn.delete('prayer_requests');
      await txn.delete('prayer_list_members');
      await txn.delete('prayer_lists');
      await txn.delete('notification_preferences');
      await txn.delete('contacts');
    });
  }

  /// Records a confirmed stage change on a contact. Updates the contact's
  /// `stage` column and appends a [StageMove] to the history in one
  /// transaction so the review's movement story stays consistent.
  Future<void> setContactStage({
    required String contactId,
    required String toStage,
    String? fromStage,
    DateTime? movedAt,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'contacts',
        {'stage': toStage},
        where: 'id = ?',
        whereArgs: [contactId],
      );
      await txn.insert(
        'stage_moves',
        StageMove(
          contactId: contactId,
          fromStage: fromStage,
          toStage: toStage,
          movedAt: movedAt ?? DateTime.now(),
        ).toMap(includeId: false),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Stage moves within [start, end), newest first. With no bounds, all
  /// active moves are returned.
  Future<List<StageMove>> getStageMoves({
    DateTime? start,
    DateTime? end,
  }) async {
    final db = await database;
    final rows = await db.query(
      'stage_moves',
      where: 'deletedAt IS NULL'
          '${start != null ? ' AND movedAt >= ?' : ''}'
          '${end != null ? ' AND movedAt < ?' : ''}',
      whereArgs: [
        if (start != null) start.toIso8601String(),
        if (end != null) end.toIso8601String(),
      ],
      orderBy: 'movedAt DESC',
    );
    return rows
        .map((row) => StageMove.fromMap(Map<String, dynamic>.from(row)))
        .toList();
  }

  // --- Notification Preference Methods (Kept in DBHelper for now as they are simple) ---

  Future<NotificationPreference?> getNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) async {
    final db = await database;
    final rows = await db.query(
      'notification_preferences',
      where: 'scopeType = ? AND scopeId = ? AND channel = ?',
      whereArgs: [scopeType.name, scopeId, channel.name],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return NotificationPreference.fromMap(
      Map<String, dynamic>.from(rows.first),
    );
  }

  Future<List<NotificationPreference>> getNotificationPreferences({
    NotificationScopeType? scopeType,
  }) async {
    final db = await database;
    final rows = await db.query(
      'notification_preferences',
      where: scopeType != null ? 'scopeType = ?' : null,
      whereArgs: scopeType != null ? [scopeType.name] : null,
    );
    return rows
        .map(
          (row) =>
              NotificationPreference.fromMap(Map<String, dynamic>.from(row)),
        )
        .toList();
  }

  Future<NotificationPreference> upsertNotificationPreference(
    NotificationPreference preference,
  ) async {
    final db = await database;
    final id = await db.insert(
      'notification_preferences',
      preference.toMap(includeId: false),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return preference.copyWith(id: id);
  }

  Future<void> deleteNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) async {
    final db = await database;
    await db.delete(
      'notification_preferences',
      where: 'scopeType = ? AND scopeId = ? AND channel = ?',
      whereArgs: [scopeType.name, scopeId, channel.name],
    );
  }

  // --- Bridge Methods ---

  Future<List<Contact>> getContacts({
    String? contactId,
    List<String>? contactIds,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      contactDao.getContacts(
        contactId: contactId,
        contactIds: contactIds,
        updatedSince: updatedSince,
        includeDeleted: includeDeleted,
      );

  Future<List<Contact>> getContactsModifiedSince(DateTime? since) =>
      contactDao.getContacts(updatedSince: since, includeDeleted: true);

  Future<Contact?> getContactById(String id) => contactDao.getContactById(id);
  Future<void> insertContact(Contact contact) =>
      contactDao.insertContact(contact);
  Future<void> updateContact(Contact contact) =>
      contactDao.updateContact(contact);
  Future<int> deleteContact(String id) => contactDao.deleteContact(id);
  Future<void> deleteContacts(List<String> ids) =>
      contactDao.deleteContacts(ids);
  Future<void> restoreContacts(List<String> ids) =>
      contactDao.restoreContacts(ids);
  Future<Set<String>> getNameOnlyContactIds() =>
      contactDao.getNameOnlyContactIds();
  Future<List<String>> getDistinctLocations() =>
      contactDao.getDistinctLocations();

  Future<Interaction> insertInteraction(Interaction interaction) =>
      interactionDao.insertInteraction(interaction);
  Future<void> updateInteraction(Interaction interaction) =>
      interactionDao.updateInteraction(interaction);
  Future<void> deleteInteraction(int id) =>
      interactionDao.deleteInteraction(id);
  Future<List<Interaction>> getInteractions({
    DateTime? start,
    DateTime? end,
    String? contactId,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      interactionDao.getInteractions(
        start: start,
        end: end,
        contactId: contactId,
        updatedSince: updatedSince,
        includeDeleted: includeDeleted,
      );
  Future<List<Interaction>> getPrayerFocusInteractions({int limit = 10}) async {
    final db = await database;
    final rows = await db.query(
      'interactions',
      where: 'markForPrayer = ? AND deletedAt IS NULL',
      whereArgs: const [1],
      orderBy: 'occurredAt DESC',
      limit: limit,
    );

    if (rows.isEmpty) return [];

    final interactionIds = rows.map((row) => row['id'] as int).toSet();
    final participantsByInteraction =
        await interactionDao.getParticipantsForInteractions(interactionIds);

    return rows.map((row) {
      final interactionMap = Map<String, dynamic>.from(row);
      interactionMap['participantIds'] =
          participantsByInteraction[row['id'] as int] ?? const <String>[];
      return Interaction.fromMap(interactionMap);
    }).toList();
  }

  Future<List<Interaction>> getInteractionsForContact(String contactId) =>
      interactionDao.getInteractions(contactId: contactId);

  Future<List<Interaction>> getInteractionsModifiedSince(DateTime? since) =>
      interactionDao.getInteractions(updatedSince: since, includeDeleted: true);
  Future<Interaction?> getInteractionById(int id) =>
      interactionDao.getInteractionById(id);

  Future<List<InteractionDuplicateGroup>> findDuplicateInteractions() =>
      interactionDao.findDuplicateInteractions();

  Future<int> deDuplicateInteractions() =>
      interactionDao.deDuplicateInteractions();

  @visibleForTesting
  Future<void> upsertContactRowForTest(
    DatabaseExecutor txn,
    Contact contact, {
    required bool isUpdate,
  }) async {
    await contactDao.upsertContactRow(
      txn,
      contact,
      isUpdate: isUpdate,
      syncNested: true,
    );
  }

  Future<bool> interactionExists({
    required String contactId,
    required DateTime occurredAt,
    required String summary,
  }) =>
      interactionDao.interactionExists(
        contactId: contactId,
        occurredAt: occurredAt,
        summary: summary,
      );

  Future<List<PrayerRequest>> getPrayerRequestsForContact(String contactId) =>
      prayerRequestDao.getPrayerRequestsForContacts([contactId]).then(
          (map) => map[contactId] ?? []);

  Future<PrayerRequest> insertPrayerRequest(PrayerRequest request) =>
      prayerRequestDao.insertPrayerRequest(request);
  Future<void> updatePrayerRequest(PrayerRequest request) =>
      prayerRequestDao.updatePrayerRequest(request);
  Future<void> deletePrayerRequest(int id) =>
      prayerRequestDao.deletePrayerRequest(id);
  Future<List<PrayerRequest>> getPrayerRequests({
    PrayerRequestStatus? status,
    int? limit,
    bool latestAnsweredFirst = false,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      prayerRequestDao.getPrayerRequests(
        status: status,
        limit: limit,
        latestAnsweredFirst: latestAnsweredFirst,
        updatedSince: updatedSince,
        includeDeleted: includeDeleted,
      );
  Future<List<PrayerRequest>> getPrayerRequestsModifiedSince(DateTime? since) =>
      prayerRequestDao.getPrayerRequests(
        updatedSince: since,
        includeDeleted: true,
      );
  Future<List<Map<String, Object?>>> getPrayedLogModifiedSince(
    DateTime? since,
  ) =>
      prayerRequestDao.getPrayedLogForSync(updatedSince: since);
  Future<List<Map<String, Object?>>> getContactPrayedLogModifiedSince(
    DateTime? since,
  ) =>
      contactPrayedDao.getPrayedLogForSync(updatedSince: since);
  Future<Map<PrayerRequestStatus, int>> getPrayerRequestCounts() =>
      prayerRequestDao.getPrayerRequestCounts();
  Future<List<String>> getPrayerCategories() =>
      prayerRequestDao.getPrayerCategories();

  Future<Relationship> upsertRelationship(Relationship relationship) =>
      relationshipDao.upsertRelationship(relationship);
  Future<void> deleteRelationship(int id) =>
      relationshipDao.deleteRelationship(id);
  Future<List<Relationship>> getRelationshipsForContact(String contactId) =>
      relationshipDao.getRelationshipsForContact(contactId);
  Future<List<Relationship>> getAllRelationships() =>
      relationshipDao.getAllRelationships();
  Future<List<Relationship>> getRelationshipsModifiedSince(DateTime? since) =>
      relationshipDao.getRelationshipsModifiedSince(since);

  Future<List<CandidateInteraction>> getTimeTrackerCandidatesModifiedSince(
    DateTime? since,
  ) =>
      candidateInteractionDao.getModifiedSince(since);

  Future<List<PrayerList>> getPrayerLists() => prayerListDao.getPrayerLists();
  Future<List<PrayerList>> getPrayerListsModifiedSince(DateTime? since) =>
      prayerListDao.getPrayerListsModifiedSince(since);
  Future<PrayerList> ensureDefaultPrayerList() =>
      prayerListDao.ensureDefaultPrayerList();
  Future<PrayerList?> getPrayerList(String id) =>
      prayerListDao.getPrayerList(id);
  Future<void> insertPrayerList(PrayerList list) =>
      prayerListDao.insertPrayerList(list);
  Future<void> updatePrayerList(PrayerList list) =>
      prayerListDao.updatePrayerList(list);
  Future<void> deletePrayerList(String id) =>
      prayerListDao.deletePrayerList(id);
  Future<void> addContactToPrayerList(String listId, String contactId) =>
      prayerListDao.addContactToPrayerList(listId, contactId);
  Future<void> removeContactFromPrayerList(String listId, String contactId) =>
      prayerListDao.removeContactFromPrayerList(listId, contactId);

  Future<void> replaceInteractionParticipants(
    DatabaseExecutor db,
    int id,
    List<String> participants,
  ) =>
      interactionDao.replaceInteractionParticipants(db, id, participants);

  Future<void> replacePrayerRequestParticipants(
    DatabaseExecutor db,
    int id,
    List<String> participants,
  ) =>
      prayerRequestDao.replacePrayerRequestParticipants(db, id, participants);

  Future<void> upsertPrayerListFromSync(DatabaseExecutor db, PrayerList list) =>
      prayerListDao.upsertPrayerListFromSync(db, list);

  // Special bridge for SyncCoordinator
  Future<void> upsertContactFromSync(
    DatabaseExecutor txn,
    Contact contact, {
    required bool isUpdate,
  }) =>
      contactDao.upsertContactRow(
        txn,
        contact,
        isUpdate: isUpdate,
        syncNested: false,
        forceNowTimestamps: false,
      );
}
