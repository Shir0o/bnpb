import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/models/prayer_list.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/models/relationship.dart';
import 'package:bnpb/services/export_service.dart';
import 'package:bnpb/services/passphrase_crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempPath);
  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ExportService', () {
    test('buildExportPayload honors the selected fields', () {
      final contacts = [
        Contact(
          id: 'c1',
          firstName: 'Alice',
          lastName: 'Smith',
          nickname: 'Ali',
          notes: 'private',
          interactions: [],
        ),
      ];
      final fields = ['firstName', 'lastName'];

      final service = ExportService();
      final payload = service.buildExportPayload(contacts, fields);

      expect(payload.length, 1);
      final item = payload.first;
      expect(item['firstName'], 'Alice');
      expect(item['lastName'], 'Smith');
      expect(item['id'], 'c1');
      expect(item.containsKey('nickname'), isFalse);
      expect(item.containsKey('notes'), isFalse);
      expect(item.containsKey('email'), isFalse);
    });

    test('buildExportPayload excludes soft-deleted contacts', () {
      final contacts = [
        Contact(
          id: 'active',
          firstName: 'Alice',
          deletedAt: null,
        ),
        Contact(
          id: 'deleted',
          firstName: 'Deleted',
          deletedAt: DateTime.utc(2024, 1, 1),
        ),
      ];

      final payload =
          ExportService().buildExportPayload(contacts, ['firstName']);

      expect(payload, hasLength(1));
      expect(payload.single['id'], 'active');
    });

    test('export payload contains interactions with attachment maps', () async {
      final interaction = Interaction(
        id: 1,
        occurredAt: DateTime.utc(2024, 1, 1),
        summary: 'Coffee catch-up',
        medium: 'In person',
        location: 'Neighborhood cafe',
        attachments: const [
          AttachmentReference(
            uri: 'file:///notes',
            source: AttachmentSource.local,
            label: 'Meeting notes',
          ),
        ],
        markForPrayer: true,
        followUpAt: DateTime.utc(2024, 1, 15),
        durationMinutes: 45,
        notes: 'Check-in',
      );

      final contact = Contact(
        id: 'contact-1',
        firstName: 'Ada',
        lastName: 'Lovelace',
        interactions: [interaction],
      );

      final payload =
          await ExportService(readDatabase: false).buildFullExportPayload(
        [contact],
        const ['firstName', 'lastName'],
        prayerLists: const [],
      );

      expect(payload['contacts'], hasLength(1));
      final contactJson =
          (payload['contacts'] as List).single as Map<String, dynamic>;
      expect(contactJson['firstName'], 'Ada');
      expect(contactJson['lastName'], 'Lovelace');
      expect(contactJson.containsKey('interactions'), isFalse);

      final interactions = payload['interactions'] as List<dynamic>;
      expect(interactions, hasLength(1));

      final interactionJson = interactions.first as Map<String, dynamic>;
      expect(interactionJson['id'], 1);
      expect(interactionJson['attachments'], isA<List>());

      final attachments = interactionJson['attachments'] as List<dynamic>;
      expect(attachments, hasLength(1));

      final attachment = attachments.first as Map<String, dynamic>;
      expect(attachment['uri'], 'file:///notes');
      expect(attachment['source'], AttachmentSource.local.name);
      expect(attachment['label'], 'Meeting notes');
      expect(interactionJson['markForPrayer'], isTrue);
      expect(interactionJson['followUpAt'], '2024-01-15T00:00:00.000Z');
      expect(interactionJson['durationMinutes'], 45);
      expect(interactionJson['notes'], 'Check-in');
    });

    test(
        'buildFullExportPayload de-duplicates shared data and includes participants',
        () async {
      final now = DateTime.now().toUtc();
      final interaction = Interaction(
        id: 1,
        occurredAt: now,
        summary: 'Shared Interaction',
        medium: 'In person',
        participantIds: ['c1', 'c2'],
      );

      final prayer = PrayerRequest(
        id: 10,
        participantIds: ['c1', 'c2'],
        description: 'Shared Prayer',
        status: PrayerRequestStatus.pending,
        requestedAt: now,
        interactionId: 1,
      );

      final contact1 = Contact(
        id: 'c1',
        firstName: 'Alice',
        interactions: [interaction],
        prayerRequests: [prayer],
      );

      final contact2 = Contact(
        id: 'c2',
        firstName: 'Bob',
        interactions: [interaction],
        prayerRequests: [prayer],
      );

      final service = ExportService(readDatabase: false);
      final payload = await service.buildFullExportPayload(
        [contact1, contact2],
        ['firstName'],
      );

      expect(payload['version'], 2);
      expect(payload['contacts'], hasLength(2));
      expect(payload['interactions'], hasLength(1)); // De-duplicated
      expect(payload['prayerRequests'], hasLength(1)); // De-duplicated

      final interactionJson = (payload['interactions'] as List).first;
      expect(interactionJson['summary'], 'Shared Interaction');
      expect(interactionJson['participantIds'], containsAll(['c1', 'c2']));

      final prayerJson = (payload['prayerRequests'] as List).first;
      expect(prayerJson['description'], 'Shared Prayer');
      expect(prayerJson['participantIds'], containsAll(['c1', 'c2']));
      expect(prayerJson['interactionSyncId'], interaction.syncId);
    });
    group('buildFullExportPayload', () {
      test(
        'correctly de-duplicates interactions and prayer requests',
        () async {
          final interaction = Interaction(
            id: 1,
            occurredAt: DateTime.now(),
            summary: 'Shared Interaction',
            medium: 'face_to_face',
            participantIds: ['contact-1', 'contact-2'],
          );

          final prayerRequest = PrayerRequest(
            id: 1,
            participantIds: ['contact-1', 'contact-2'],
            description: 'Shared Prayer',
            status: PrayerRequestStatus.pending,
            requestedAt: DateTime.now(),
            interactionId: 1,
          );

          final contact1 = Contact(
            id: 'contact-1',
            firstName: 'Contact',
            lastName: 'One',
            interactions: [interaction],
            prayerRequests: [prayerRequest],
          );

          final contact2 = Contact(
            id: 'contact-2',
            firstName: 'Contact',
            lastName: 'Two',
            interactions: [interaction],
            prayerRequests: [prayerRequest],
          );

          final payload = await ExportService(
            readDatabase: false,
          ).buildFullExportPayload([
            contact1,
            contact2,
          ], []);

          expect(payload['interactions'], hasLength(1));
          expect(payload['prayerRequests'], hasLength(1));
          expect(
            payload['prayerRequests'][0]['interactionSyncId'],
            interaction.syncId,
          );
        },
      );

      test('includes prayerLists in the payload', () async {
        final contact = Contact(id: 'c1', firstName: 'Alice');
        final prayerList = PrayerList(
          id: 'l1',
          name: 'Morning Prayer',
          contactIds: ['c1'],
        );

        final payload = await ExportService(
          readDatabase: false,
        ).buildFullExportPayload(
          [contact],
          ['firstName'],
          prayerLists: [prayerList],
        );

        expect(payload['prayerLists'], hasLength(1));
        final listJson = (payload['prayerLists'] as List).first;
        expect(listJson['id'], 'l1');
        expect(listJson['name'], 'Morning Prayer');
        expect(listJson['contactIds'], ['c1']);
      });

      test('filters contact fields and excludes deleted contacts', () async {
        final contact = Contact(
          id: 'c1',
          firstName: 'Alice',
          lastName: 'Smith',
          nickname: 'Ali',
          notes: 'private',
        );
        final deleted = Contact(
          id: 'c2',
          firstName: 'Gone',
          deletedAt: DateTime.utc(2024, 1, 1),
        );

        final payload = await ExportService(
          readDatabase: false,
        ).buildFullExportPayload(
          [contact, deleted],
          ['firstName'],
          prayerLists: const [],
        );

        final contacts = payload['contacts'] as List;
        expect(contacts, hasLength(1));
        final map = contacts.single as Map<String, dynamic>;
        expect(map['firstName'], 'Alice');
        expect(map['id'], 'c1');
        expect(map.containsKey('lastName'), isFalse);
        expect(map.containsKey('nickname'), isFalse);
        expect(map.containsKey('notes'), isFalse);
      });

      test('encrypted archive honors fields and decrypts with the passphrase',
          () async {
        final tempRoot =
            await Directory.systemTemp.createTemp('bnpb_export_test');
        addTearDown(() => tempRoot.delete(recursive: true));
        PathProviderPlatform.instance = _FakePathProvider(tempRoot.path);
        final contact = Contact(
          id: 'c1',
          firstName: 'Alice',
          lastName: 'Smith',
          nickname: 'Ali',
          notes: 'private',
        );

        final file =
            await ExportService(readDatabase: false).exportEncryptedArchive(
          [contact],
          ['firstName'],
          'correct horse',
          prayerLists: const [],
        );
        addTearDown(() async {
          if (await file.parent.exists()) {
            await file.parent.delete(recursive: true);
          }
        });

        final envelope = await file.readAsString();
        expect(envelope.contains('Alice'), isFalse);
        expect(p.isWithin(tempRoot.path, file.path), isTrue);
        expect(
          p.basename(file.parent.path).startsWith('bnpb_export_'),
          isTrue,
        );

        final zipped = PassphraseCrypto.decrypt(envelope, 'correct horse');
        final archive = ZipDecoder().decodeBytes(zipped);
        final jsonBytes =
            archive.findFile('contacts.json')!.content as List<int>;
        final payload =
            jsonDecode(utf8.decode(jsonBytes)) as Map<String, dynamic>;
        final contactJson =
            (payload['contacts'] as List).single as Map<String, dynamic>;
        expect(contactJson['firstName'], 'Alice');
        expect(contactJson.containsKey('lastName'), isFalse);
        expect(contactJson.containsKey('nickname'), isFalse);
        expect(contactJson.containsKey('notes'), isFalse);
      });
    });

    group('export scoping', () {
      Contact buildContact() {
        final now = DateTime.utc(2026, 12, 1);
        return Contact(
          id: 'c1',
          firstName: 'Alice',
          interactions: [
            Interaction(
              id: 1,
              occurredAt: now,
              summary: 'Coffee',
              medium: 'in_person',
              participantIds: const ['c1', 'c2'],
            ),
          ],
          relationships: [
            Relationship(
              id: 1,
              sourceContactId: 'c1',
              targetContactId: 'c2',
              type: 'Friend',
            ),
          ],
          prayerRequests: [
            PrayerRequest(
              id: 1,
              participantIds: const ['c1', 'c2'],
              description: 'Shared Prayer',
              status: PrayerRequestStatus.pending,
              requestedAt: now,
            ),
            PrayerRequest(
              id: 2,
              participantIds: const [],
              description: 'General Prayer',
              status: PrayerRequestStatus.pending,
              requestedAt: now,
            ),
          ],
        );
      }

      List<PrayerList> buildPrayerLists() => [
            PrayerList(
              id: 'l1',
              name: 'Shared List',
              contactIds: const ['c1', 'c2'],
            ),
            PrayerList(
              id: 'l2',
              name: 'Other List',
              contactIds: const ['c2'],
            ),
          ];

      test('selected-contact payload scopes related records and omits deviceId',
          () async {
        final payload =
            await ExportService(readDatabase: false).buildFullExportPayload(
          [buildContact()],
          ['firstName'],
          prayerLists: buildPrayerLists(),
          scope: ExportScope.selectedContacts,
        );

        expect(payload.containsKey('deviceId'), isFalse);
        expect(payload['interactions'], hasLength(1));
        expect(payload['relationships'], hasLength(1));

        final prayers = payload['prayerRequests'] as List;
        expect(prayers, hasLength(1));
        expect((prayers.single as Map)['description'], 'Shared Prayer');

        final lists = payload['prayerLists'] as List;
        expect(lists, hasLength(1));
        final listJson = lists.single as Map;
        expect(listJson['id'], 'l1');
        expect(listJson['contactIds'], ['c1']);
      });

      test('full-backup payload keeps deviceId and all related records',
          () async {
        final payload =
            await ExportService(readDatabase: false).buildFullExportPayload(
          [buildContact()],
          ['firstName'],
          prayerLists: buildPrayerLists(),
        );

        expect(payload.containsKey('deviceId'), isTrue);
        expect(payload['prayerRequests'], hasLength(2));

        final lists = payload['prayerLists'] as List;
        expect(lists, hasLength(2));
        final sharedList =
            lists.firstWhere((l) => (l as Map)['id'] == 'l1') as Map;
        expect(sharedList['contactIds'], ['c1', 'c2']);
      });

      test('exportJson defaults to the selected-contact scope', () async {
        final tempRoot =
            await Directory.systemTemp.createTemp('bnpb_scoped_export');
        addTearDown(() => tempRoot.delete(recursive: true));
        PathProviderPlatform.instance = _FakePathProvider(tempRoot.path);

        final file = await ExportService(readDatabase: false).exportJson(
          [buildContact()],
          ['firstName'],
          prayerLists: buildPrayerLists(),
        );
        addTearDown(() async {
          if (await file.parent.exists()) {
            await file.parent.delete(recursive: true);
          }
        });

        final payload =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        expect(payload.containsKey('deviceId'), isFalse);
        expect(payload['prayerRequests'], hasLength(1));
        expect(payload['prayerLists'], hasLength(1));
      });
    });
  });
}
