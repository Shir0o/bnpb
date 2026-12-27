import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/contact.dart';
import '../models/prayer_list.dart';
import '../models/prayer_request.dart';
import 'passphrase_crypto.dart';
import 'sync_coordinator.dart';
import '../db/db_helper.dart';
import 'temp_artifact_cleanup.dart';

/// Supported export field identifiers.
class ExportField {
  const ExportField({
    required this.id,
    required this.label,
    required this.description,
  });

  final String id;
  final String label;
  final String description;
}

/// How much related data a JSON/encrypted export payload includes.
enum ExportScope {
  /// Only records related to the contacts being exported, with no device id.
  selectedContacts,

  /// Full backup payload including all prayer requests, lists, and device id.
  fullBackup,
}

/// Provides CSV, PDF, JSON, and encrypted archive exports for contacts.
class ExportService {
  ExportService({this.readDatabase = true});

  /// Production reads the flat prayer table so general prayers export. Tests
  /// that exercise contact-only payloads set this false instead of swallowing
  /// a database error, which could silently omit prayers from a backup.
  final bool readDatabase;

  /// All selectable fields surfaced in the export UI.
  static const List<ExportField> availableFields = [
    ExportField(
      id: 'firstName',
      label: 'First name',
      description: 'Contact given name',
    ),
    ExportField(
      id: 'lastName',
      label: 'Last name',
      description: 'Family name (if recorded)',
    ),
    ExportField(
      id: 'nickname',
      label: 'Nickname',
      description: 'Nickname or preferred name',
    ),
    ExportField(
      id: 'location',
      label: 'Location',
      description: 'City/region information',
    ),
    ExportField(
      id: 'firstMeetingNotes',
      label: 'First meeting notes',
      description: 'Context from the very first interaction',
    ),
    ExportField(id: 'notes', label: 'Notes', description: 'General notes'),
  ];

  /// Generates a CSV file for the selected contacts and fields.
  Future<File> exportCsv(List<Contact> contacts, List<String> fieldIds) async {
    final activeContacts = contacts.where((c) => c.deletedAt == null);
    final rows = <List<String>>[];
    rows.add(fieldIds.map(_labelForField).toList());

    for (final contact in activeContacts) {
      rows.add(
        fieldIds
            .map(
              (field) => _neutralizeCsvFormula(
                _stringValueForField(contact, field),
              ),
            )
            .toList(),
      );
    }

    final csvContent = Csv().encode(rows);
    final file = await _createTempFile('contacts_export', 'csv');
    await file.writeAsString(csvContent);
    return file;
  }

  /// Generates a PDF file containing a table of the selected fields.
  Future<File> exportPdf(List<Contact> contacts, List<String> fieldIds) async {
    final pdf = pw.Document();
    final headers = fieldIds.map(_labelForField).toList();
    final data = contacts
        .where((c) => c.deletedAt == null)
        .map(
          (contact) => fieldIds
              .map((field) => _stringValueForField(contact, field))
              .toList(),
        )
        .toList();

    pdf.addPage(
      pw.MultiPage(
        build: (context) => [
          pw.Text('BNPB contact export', style: pw.TextStyle(fontSize: 18)),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: data,
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blue700),
            cellAlignment: pw.Alignment.centerLeft,
            cellStyle: const pw.TextStyle(fontSize: 10),
          ),
        ],
      ),
    );

    final file = await _createTempFile('contacts_export', 'pdf');
    await file.writeAsBytes(await pdf.save());
    return file;
  }

  /// Generates a JSON file containing the selected fields for each contact.
  Future<File> exportJson(
    List<Contact> contacts,
    List<String> fieldIds, {
    List<PrayerList>? prayerLists,
    ExportScope scope = ExportScope.selectedContacts,
  }) async {
    final payload = await buildFullExportPayload(
      contacts,
      fieldIds,
      prayerLists: prayerLists,
      scope: scope,
    );

    final file = await _createTempFile('contacts_export', 'json');
    await file.writeAsString(jsonEncode(payload));
    return file;
  }

  /// Creates an AES-encrypted ZIP archive with the selected fields as JSON.
  Future<File> exportEncryptedArchive(
    List<Contact> contacts,
    List<String> fieldIds,
    String passphrase, {
    List<PrayerList>? prayerLists,
    ExportScope scope = ExportScope.selectedContacts,
  }) async {
    final payload = await buildFullExportPayload(
      contacts,
      fieldIds,
      prayerLists: prayerLists,
      scope: scope,
    );

    final jsonBytes = utf8.encode(jsonEncode(payload));

    final archive = Archive()
      ..addFile(ArchiveFile('contacts.json', jsonBytes.length, jsonBytes));
    final zippedBytes = ZipEncoder().encode(archive);

    final wrapped = PassphraseCrypto.encrypt(zippedBytes, passphrase);

    final file = await _createTempFile('contacts_export', 'enc');
    await file.writeAsString(wrapped);
    return file;
  }

  Future<File> _createTempFile(String prefix, String extension) async {
    final directory = await getTemporaryDirectory();
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final nonce = Random.secure().nextInt(1 << 32).toRadixString(16);
    final operationDir = Directory(
      p.join(
        directory.path,
        '${TempArtifactCleanup.exportDirPrefix}${timestamp}_$nonce',
      ),
    );
    await operationDir.create(recursive: true);
    final path = p.join(operationDir.path, '${prefix}_$timestamp.$extension');
    return File(path);
  }

  String _labelForField(String id) {
    return availableFields.firstWhere((field) => field.id == id).label;
  }

  String _stringValueForField(Contact contact, String id) {
    switch (id) {
      case 'firstName':
        return contact.firstName;
      case 'lastName':
        return contact.lastName ?? '';
      case 'nickname':
        return contact.nickname ?? '';
      case 'location':
        return contact.location ?? '';
      case 'firstMeetingNotes':
        return contact.firstMeetingNotes ?? '';
      case 'notes':
        return contact.notes ?? '';
    }
    return '';
  }

  Map<String, dynamic> _contactJsonForFields(
    Contact contact,
    List<String> fieldIds,
  ) {
    final map = <String, dynamic>{'id': contact.id};
    for (final id in fieldIds) {
      switch (id) {
        case 'firstName':
          map['firstName'] = contact.firstName;
        case 'lastName':
          map['lastName'] = contact.lastName;
        case 'nickname':
          map['nickname'] = contact.nickname;
        case 'location':
          map['location'] = contact.location;
        case 'firstMeetingNotes':
          map['firstMeetingNotes'] = contact.firstMeetingNotes;
        case 'notes':
          map['notes'] = contact.notes;
      }
    }
    return map;
  }

  @visibleForTesting
  List<Map<String, dynamic>> buildExportPayload(
    List<Contact> contacts,
    List<String> fieldIds,
  ) {
    return contacts
        .where((contact) => contact.deletedAt == null)
        .map((contact) => _contactJsonForFields(contact, fieldIds))
        .toList();
  }

  /// Builds the export payload. If [prayerLists] is provided, returns a Map wrapper.
  /// Otherwise returns the List of contacts (legacy format).
  /// Builds the export payload. If [prayerLists] is provided, returns a Map wrapper.
  /// Otherwise returns the List of contacts (legacy format).
  ///
  /// This implementation is updated to produce a Version 2 payload matching the
  /// Auto Sync format, including flat interactions and prayer requests.
  Future<dynamic> buildFullExportPayload(
    List<Contact> contacts,
    List<String> fieldIds, {
    List<PrayerList>? prayerLists,
    ExportScope scope = ExportScope.fullBackup,
  }) async {
    final isScoped = scope == ExportScope.selectedContacts;
    List<PrayerList> effectivePrayerLists = prayerLists ?? [];
    if (prayerLists == null) {
      try {
        effectivePrayerLists = await DBHelper().getPrayerLists();
      } catch (_) {
        effectivePrayerLists = [];
      }
    }
    final contactList = <Map<String, dynamic>>[];

    // Flatten interactions and prayer requests with de-duplication
    final flatInteractions = <Map<String, dynamic>>[];
    final flatPrayerRequests = <Map<String, dynamic>>[];
    final flatRelationships = <Map<String, dynamic>>[];

    final seenInteractionSyncIds = <String>{};
    final seenPrayerSyncIds = <String>{};
    final seenRelationshipKeys = <String>{};

    // Global mapping of local interaction ID to SyncID for prayer request resolution
    final globalInteractionMap = <int, String>{};

    final activeContacts =
        contacts.where((contact) => contact.deletedAt == null).toList();
    final selectedContactIds = {
      for (final contact in activeContacts) contact.id
    };
    for (final contact in activeContacts) {
      contactList.add(_contactJsonForFields(contact, fieldIds));

      for (final interaction in contact.interactions) {
        if (interaction.id != null) {
          globalInteractionMap[interaction.id!] = interaction.syncId;
        }
        if (seenInteractionSyncIds.add(interaction.syncId)) {
          flatInteractions.add(interaction.toJson());
        }
      }

      for (final relationship in contact.relationships) {
        final key =
            '${relationship.sourceContactId}|${relationship.targetContactId}|${relationship.type}';
        if (seenRelationshipKeys.add(key)) {
          flatRelationships.add(relationship.toMap(includeId: false));
        }
      }
    }

    // A general prayer has no contact participants, so it cannot appear in
    // contact.prayerRequests. Read the flat prayer table too; the contact
    // lists stay as a fallback for callers without a database.
    final allPrayers = <PrayerRequest>[
      for (final contact in activeContacts) ...contact.prayerRequests,
    ];
    if (readDatabase) {
      allPrayers.addAll(
        await DBHelper().prayerRequestDao.getPrayerRequests(),
      );
    }
    for (final prayer in allPrayers) {
      if (isScoped && !prayer.participantIds.any(selectedContactIds.contains)) {
        continue;
      }
      if (seenPrayerSyncIds.add(prayer.syncId)) {
        final map = prayer.toMap();
        // Resolve interactionSyncId if linked
        if (prayer.interactionId != null) {
          final syncId = globalInteractionMap[prayer.interactionId!];
          if (syncId != null) {
            map['interactionSyncId'] = syncId;
          }
        }
        flatPrayerRequests.add(map);
      }
    }

    var prayedLog = <Map<String, Object?>>[];
    if (readDatabase && seenPrayerSyncIds.isNotEmpty) {
      prayedLog = (await DBHelper().prayerRequestDao.getPrayedLogForSync())
          .where(
            (row) =>
                row['deletedAt'] == null &&
                seenPrayerSyncIds.contains(row['prayerRequestSyncId']),
          )
          .toList();
    }

    var contactPrayedLog = <Map<String, Object?>>[];
    final activeContactIds = {for (final c in activeContacts) c.id};
    if (readDatabase && activeContactIds.isNotEmpty) {
      contactPrayedLog = (await DBHelper().contactPrayedDao
              .getPrayedLogForSync())
          .where(
            (row) =>
                row['deletedAt'] == null &&
                activeContactIds.contains(row['contactId']),
          )
          .toList();
    }

    final payload = <String, dynamic>{
      'version': 2,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'integrityCheck': 'valid',
      'contacts': contactList,
      'interactions': flatInteractions,
      'prayerRequests': flatPrayerRequests,
      'prayedLog': prayedLog,
      'contactPrayedLog': contactPrayedLog,
      'relationships': flatRelationships,
      'prayerLists': [
        for (final list in effectivePrayerLists)
          if (!isScoped || list.contactIds.any(selectedContactIds.contains))
            {
              ...list.toMap(),
              'contactIds': isScoped
                  ? list.contactIds.where(selectedContactIds.contains).toList()
                  : list.contactIds,
            },
      ],
    };

    // Selected-contact exports omit the persistent device identifier; it stays
    // in full backup payloads only.
    if (!isScoped) {
      final syncCoordinator = SyncCoordinator(DBHelper());
      payload['deviceId'] = await syncCoordinator.getDeviceId();
    }

    return payload;
  }
}

String _neutralizeCsvFormula(String value) {
  if (value.isEmpty) return value;
  const triggers = ['=', '+', '-', '@', '\t', '\r'];
  return triggers.any(value.startsWith) ? "'$value" : value;
}
