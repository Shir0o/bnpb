import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/time_tracker_parser.dart';

void main() {
  group('TimeTrackerParser', () {
    final contacts = [
      Contact(id: 'c1', firstName: 'Abel', lastName: 'Smith'),
      Contact(id: 'c2', firstName: 'Benji', lastName: 'Lee'),
      Contact(id: 'c3', firstName: 'Jeremy', lastName: 'Tan'),
      Contact(id: 'c4', firstName: 'Timothy', lastName: 'Wang'),
      Contact(id: 'c5', firstName: 'Isai', lastName: 'G'),
      Contact(id: 'c6', firstName: 'Edgar', lastName: 'Flores'),
      Contact(id: 'c7', firstName: 'Matthew', lastName: 'V'),
      Contact(id: 'c8', firstName: 'Fernando', lastName: 'Perez'),
    ];

    test('ignores records without Contact tag', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Coding",2025-01-07 12:07:24,2025-01-07 13:41:07,"","Productivity ","",1:33:43,93
"Commute",2025-01-07 13:41:07,2025-01-07 14:00:16,"","Transportation ","",0:19:9,19
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates, isEmpty);
    });

    test('parses record with "w/ Name" and links contact', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Lunch",2025-09-17 11:46:37,2025-09-17 12:46:37,"w/ Abel","Essentials","Contact",1:0:0,60
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.length, 1);
      final candidate = candidates.first;
      expect(candidate.activityName, 'Lunch');
      expect(candidate.occurredAt, DateTime.parse('2025-09-17 11:46:37'));
      expect(candidate.durationMinutes, 60);
      expect(candidate.matchedContactIds, ['c1']);
      expect(candidate.summary, 'Lunch w/ Abel');
      expect(candidate.rawComment, 'w/ Abel');
    });

    test(
      'parses multiple contacts from "Boba w/ Benji Jeremy Timothy Isai"',
      () {
        const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Dinner",2025-09-19 22:16:46,2025-09-19 23:03:36,"Boba w/ Benji Jeremy Timothy Isai ","Essentials","Contact",0:46:50,46
''';

        final candidates = TimeTrackerParser.parseCsv(
          csvData,
          contacts: contacts,
        );
        expect(candidates.length, 1);
        final candidate = candidates.first;
        expect(candidate.activityName, 'Dinner');
        expect(candidate.durationMinutes, 46);
        expect(
          candidate.matchedContactIds,
          containsAll(['c2', 'c3', 'c4', 'c5']),
        );
        expect(candidate.summary, 'Dinner - Boba');
      },
    );

    test(
      'parses direct contact name without "w/" prefix (e.g. "Edgar Flores")',
      () {
        const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Appointment",2025-09-16 13:30:54,2025-09-16 14:30:54,"Edgar Flores ","Spiritual","Contact",1:0:0,60
''';

        final candidates = TimeTrackerParser.parseCsv(
          csvData,
          contacts: contacts,
        );
        expect(candidates.length, 1);
        final candidate = candidates.first;
        expect(candidate.matchedContactIds, ['c6']);
        expect(candidate.summary, 'Appointment - Edgar Flores');
      },
    );

    test(
        'parses known contact name with extra activity description (e.g. "Matthew V piano")',
        () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Appointment",2025-09-16 18:25:58,2025-09-16 19:25:58,"Matthew V piano","Productivity ","Contact",1:0:0,60
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.length, 1);
      final candidate = candidates.first;
      expect(candidate.matchedContactIds, ['c7']);
      expect(candidate.summary, 'Appointment - Matthew V piano');
    });

    test('computes deterministic fingerprint for deduplication', () {
      const csvData1 = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Lunch",2025-09-17 11:46:37,2025-09-17 12:46:37,"w/ Abel","Essentials","Contact",1:0:0,60
''';
      final candidates1 = TimeTrackerParser.parseCsv(
        csvData1,
        contacts: contacts,
      );
      final candidates2 = TimeTrackerParser.parseCsv(
        csvData1,
        contacts: contacts,
      );

      expect(candidates1.first.fingerprint, isNotEmpty);
      expect(
        candidates1.first.fingerprint,
        equals(candidates2.first.fingerprint),
      );
    });

    test('defaults to unselected when no contact is matched', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Call",2025-09-20 10:00:00,2025-09-20 10:15:00,"General chit-chat","Essentials","Contact",0:15:0,15
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.length, 1);
      expect(candidates.first.matchedContactIds, isEmpty);
      expect(candidates.first.selected, isFalse);
    });

    test('defaults to selected when a contact is matched', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Lunch",2025-09-17 11:46:37,2025-09-17 12:46:37,"w/ Abel","Essentials","Contact",1:0:0,60
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.first.selected, isTrue);
    });

    test('respects custom markers', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Coffee",2025-09-18 09:00:00,2025-09-18 09:30:00,"@ Abel","Essentials","Contact",0:30:0,30
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
        markers: ['@'],
      );
      expect(candidates.first.matchedContactIds, ['c1']);
    });

    test('does not match a bare first name without a marker', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Meeting",2025-09-21 14:00:00,2025-09-21 14:30:00,"met Abel casually","Essentials","Contact",0:30:0,30
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      // "Abel" alone is treated as ambiguous in the strict whole-comment scan.
      expect(candidates.first.matchedContactIds, isEmpty);
    });

    test('strict scan matches a full name in the whole comment', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Meeting",2025-09-21 14:00:00,2025-09-21 14:30:00,"met Abel Smith casually","Essentials","Contact",0:30:0,30
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.first.matchedContactIds, ['c1']);
      expect(candidates.first.summary, 'Meeting - met Abel Smith casually');
    });

    test('marker-respected first: names only after the marker', () {
      // "Boba" is not a contact, but even if it were, only the names after
      // "w/" should count.
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Dinner",2025-09-19 22:16:46,2025-09-19 23:03:36,"Boba w/ Abel","Essentials","Contact",0:46:50,46
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.first.matchedContactIds, ['c1']);
      expect(candidates.first.summary, 'Dinner - Boba');
    });

    test(
        'parses multiple contacts split by delimiters (e.g. "w/ vicente isai will")',
        () {
      final multiContacts = [
        Contact(id: 'c_vicente', firstName: 'Vicente', lastName: 'R'),
        Contact(id: 'c_isai', firstName: 'Isai', lastName: 'G'),
        Contact(id: 'c_will', firstName: 'Will', lastName: 'S'),
        Contact(id: 'c_angel', firstName: 'Angel', lastName: 'M'),
      ];
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Meeting",2025-09-19 10:00:00,2025-09-19 11:00:00,"w/ vicente isai will","Essentials","Contact",1:00:00,60
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: multiContacts,
      );
      expect(
        candidates.first.matchedContactIds,
        containsAll(['c_vicente', 'c_isai', 'c_will']),
      );
      expect(candidates.first.matchedContactIds, isNot(contains('c_angel')));
    });

    test(
        'does not falsely match unrelated contact on Spanish or common word (e.g. "peinado")',
        () {
      final testContacts = [
        Contact(id: 'c_abel', firstName: 'Abel', lastName: 'Mojica'),
      ];
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Haircut",2025-09-19 12:00:00,2025-09-19 12:30:00,"peinado","Personal","Contact",0:30:00,30
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: testContacts,
      );
      expect(candidates.first.matchedContactIds, isEmpty);
      expect(candidates.first.selected, isFalse);
    });

    test('defaults to unselected when comment is empty or whitespace', () {
      const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"General",2025-09-19 12:00:00,2025-09-19 12:30:00,"   ","Personal","Contact",0:30:00,30
''';

      final candidates = TimeTrackerParser.parseCsv(
        csvData,
        contacts: contacts,
      );
      expect(candidates.first.selected, isFalse);
    });
    group('strict scan with several names (no marker)', () {
      final crew = [
        Contact(id: 'c_noe', firstName: 'Noe'),
        Contact(id: 'c_sammy', firstName: 'Sammy', lastName: 'Ortiz'),
        Contact(id: 'c_fernando', firstName: 'Fernando', lastName: 'Perez'),
      ];

      test('keeps every name in the title and links all contacts', () {
        const csvData = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Hangout",2025-09-21 14:00:00,2025-09-21 14:30:00,"noe sammy fernando","Essentials","Contact",0:30:0,30
''';

        final candidates = TimeTrackerParser.parseCsv(
          csvData,
          contacts: crew,
        );
        expect(candidates.first.summary, 'Hangout - noe sammy fernando');
        expect(
          candidates.first.matchedContactIds,
          unorderedEquals(['c_noe', 'c_sammy', 'c_fernando']),
        );
      });
    });

    group('dash separators', () {
      final people = [
        Contact(id: 'a', firstName: 'Alice', lastName: 'Smith'),
        Contact(id: 'b', firstName: 'Bob', lastName: 'Jones'),
        Contact(id: 'j', firstName: 'Jose'),
        Contact(id: 'z', firstName: 'José'),
        Contact(id: 'jl', firstName: 'Jean-Luc'),
        Contact(id: 'n', firstName: 'Noe'),
        Contact(id: 'ng', firstName: 'Noe', lastName: 'Garcia'),
      ];

      List<String> ids(String comment) {
        final csv = 'activity name,time started,time ended,comment,categories,'
            'record tags,duration,duration minutes\n'
            '"Meal",2025-09-21 14:00:00,2025-09-21 14:30:00,"$comment",'
            '"E","Contact",0:30:0,30\n';
        return TimeTrackerParser.parseCsv(csv, contacts: people)
            .first
            .matchedContactIds;
      }

      test('links both people after a short dash', () {
        for (final c in [
          'Boba - Alice Bob',
          '- Alice Bob',
          'Boba - Alice-Bob',
          'Boba - Alice - Bob',
        ]) {
          expect(ids(c), containsAll(['a', 'b']), reason: c);
        }
      });

      test('links both people after en and em dashes', () {
        for (final c in [
          'Boba – Alice Bob',
          'Boba–Alice Bob',
          'Boba — Alice Bob',
          '— Alice Bob',
          'w/ Alice—Bob',
        ]) {
          expect(ids(c), containsAll(['a', 'b']), reason: c);
        }
      });

      test('keeps every full name in a token', () {
        expect(ids('w/ Alice Smith Bob Jones'), unorderedEquals(['a', 'b']));
      });

      test('prefers the longer full name and still finds the rest', () {
        expect(ids('w/ Noe Garcia Alice'), unorderedEquals(['ng', 'a']));
      });

      test('handles accents and hyphenated first names', () {
        expect(ids('w/ José Alice'), containsAll(['z', 'a']));
        expect(ids('w/ Jean-Luc Bob'), containsAll(['jl', 'b']));
      });

      test('links a strongly named person before the dash too', () {
        expect(ids('Alice Smith - Bob'), unorderedEquals(['a', 'b']));
      });

      test('does not match inside hyphenated or unrelated words', () {
        expect(ids('General chit-chat'), isEmpty);
        expect(ids('Boba - general notes'), isEmpty);
      });

      test('leaves a first name shared by two contacts unmatched', () {
        const ambiguous = [
          '',
          'Boba - Alice',
          'Boba - Alice and Bob',
        ];
        final ambiguousPeople = [
          Contact(id: 'as', firstName: 'Alice', lastName: 'Smith'),
          Contact(id: 'aj', firstName: 'Alice', lastName: 'Jones'),
          Contact(id: 'b', firstName: 'Bob'),
        ];
        String csv(String comment) =>
            'activity name,time started,time ended,comment,categories,'
            'record tags,duration,duration minutes\n'
            '"Meal",2026-12-16 14:00:00,2026-12-16 14:30:00,"$comment",'
            '"E","Contact",0:30:0,30\n';
        expect(
          TimeTrackerParser.parseCsv(csv(ambiguous[0]),
                  contacts: ambiguousPeople)
              .first
              .matchedContactIds,
          isEmpty,
        );
        expect(
          TimeTrackerParser.parseCsv(csv(ambiguous[1]),
                  contacts: ambiguousPeople)
              .first
              .matchedContactIds,
          isEmpty,
        );
        expect(
          TimeTrackerParser.parseCsv(csv(ambiguous[2]),
                  contacts: ambiguousPeople)
              .first
              .matchedContactIds,
          ['b'],
        );
        expect(
          TimeTrackerParser.parseCsv(
            csv('Boba - Alice Smith'),
            contacts: ambiguousPeople,
          ).first.matchedContactIds,
          ['as'],
        );
      });
    });

    group('repairLegacyImport', () {
      final crew = [
        Contact(id: 'c_noe', firstName: 'Noe'),
        Contact(id: 'c_sammy', firstName: 'Sammy', lastName: 'Ortiz'),
        Contact(id: 'c_fernando', firstName: 'Fernando', lastName: 'Perez'),
      ];
      const markers = ['w/', 'with '];

      test('restores the names the old parser cut from the title', () {
        final repaired = TimeTrackerParser.repairLegacyImport(
          summary: 'Hangout - sammy fernando',
          notes: 'noe sammy fernando',
          contacts: crew,
          markers: markers,
        );
        expect(repaired, isNotNull);
        expect(repaired!.summary, 'Hangout - noe sammy fernando');
        expect(
          repaired.contactIds,
          unorderedEquals(['c_noe', 'c_sammy', 'c_fernando']),
        );
      });

      test('leaves a hand-edited title alone', () {
        expect(
          TimeTrackerParser.repairLegacyImport(
            summary: 'Game night',
            notes: 'noe sammy fernando',
            contacts: crew,
            markers: markers,
          ),
          isNull,
        );
      });

      test('re-links every name after a marker, keeping the title', () {
        final withPrefix = TimeTrackerParser.repairLegacyImport(
          summary: 'Dinner - Boba',
          notes: 'Boba w/ noe sammy fernando',
          contacts: crew,
          markers: markers,
        );
        expect(withPrefix!.summary, 'Dinner - Boba');
        expect(
          withPrefix.contactIds,
          unorderedEquals(['c_noe', 'c_sammy', 'c_fernando']),
        );

        final noPrefix = TimeTrackerParser.repairLegacyImport(
          summary: 'Lunch w/ noe sammy',
          notes: 'w/ noe sammy',
          contacts: crew,
          markers: markers,
        );
        expect(noPrefix!.summary, 'Lunch w/ noe sammy');
        expect(noPrefix.contactIds, unorderedEquals(['c_noe', 'c_sammy']));
      });

      test('leaves marker comments alone when the title was edited', () {
        expect(
          TimeTrackerParser.repairLegacyImport(
            summary: 'Game night',
            notes: 'Boba w/ noe sammy',
            contacts: crew,
            markers: markers,
          ),
          isNull,
        );
      });

      test('ignores empty notes and already-full titles', () {
        expect(
          TimeTrackerParser.repairLegacyImport(
            summary: 'Hangout - sammy',
            notes: null,
            contacts: crew,
            markers: markers,
          ),
          isNull,
        );
        // Full title already in place: only participants can be backfilled.
        final full = TimeTrackerParser.repairLegacyImport(
          summary: 'Hangout - sammy noe',
          notes: 'sammy noe',
          contacts: crew,
          markers: markers,
        );
        expect(full!.summary, 'Hangout - sammy noe');
        expect(full.contactIds, unorderedEquals(['c_sammy', 'c_noe']));
      });

      test('relinks people after a dash on an already-full title', () {
        final repaired = TimeTrackerParser.repairLegacyImport(
          summary: 'Dinner - Boba – noe sammy',
          notes: 'Boba – noe sammy',
          contacts: crew,
          markers: markers,
        );
        expect(repaired!.contactIds, unorderedEquals(['c_noe', 'c_sammy']));
      });

      test('reparseCandidate adds missed people and keeps manual picks', () {
        final stale = CandidateInteraction(
          fingerprint: 'fp',
          occurredAt: DateTime(2025, 9, 21),
          durationMinutes: 30,
          activityName: 'Hangout',
          summary: 'Hangout - Boba — noe sammy',
          matchedContactIds: ['c_noe', 'manual'],
          rawComment: 'Boba — noe sammy',
        );
        final fixed = TimeTrackerParser.reparseCandidate(
          stale,
          contacts: crew,
          markers: markers,
        );
        expect(
          fixed.matchedContactIds,
          unorderedEquals(['c_noe', 'manual', 'c_sammy']),
        );
        expect(fixed.summary, stale.summary);

        final unassigned = CandidateInteraction(
          fingerprint: 'fp2',
          occurredAt: DateTime(2025, 9, 21),
          durationMinutes: 30,
          activityName: 'Hangout',
          summary: 'Hangout - Boba - noe sammy',
          matchedContactIds: [],
          rawComment: 'Boba - noe sammy',
        );
        final auto = TimeTrackerParser.reparseCandidate(
          unassigned,
          contacts: crew,
          markers: markers,
        );
        expect(auto.matchedContactIds, unorderedEquals(['c_noe', 'c_sammy']));
        expect(auto.selected, isTrue);
      });
    });
  });
}
