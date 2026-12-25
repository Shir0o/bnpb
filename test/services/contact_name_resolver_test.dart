import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/contact_name_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final resolver = ContactNameResolver([
    Contact(id: 'dp', firstName: 'Daniel', lastName: 'Park'),
    Contact(id: 'dr', firstName: 'Daniel', lastName: 'Ruiz'),
    Contact(id: 'm', firstName: 'Marcus', lastName: 'Reed', nickname: 'Mars'),
    Contact(id: 'n', firstName: 'Noe'),
    Contact(id: 'o', firstName: "D'Andre", middleName: 'Lee', lastName: 'Fox'),
  ]);

  List<String> ids(String text) => resolver.resolve(text).contactIds;
  List<String> names(String text) => [
        for (final n in resolver.resolve(text, offerUnknown: true).unresolved)
          '${n.text}${n.isNew ? '+' : '?'}',
      ];

  test('a first name shared by two contacts is a question, not a match', () {
    final result = resolver.resolve('Daniel and Marcus');
    expect(result.contactIds, ['m']);
    expect(result.unresolved.single.text, 'Daniel');
    expect(result.unresolved.single.isNew, isFalse);
    expect(
      result.unresolved.single.contactIds,
      unorderedEquals(['dp', 'dr']),
    );
  });

  test('a full name or surname initial picks the right person', () {
    expect(ids('Daniel Ruiz'), ['dr']);
    expect(ids('daniel park'), ['dp']);
    expect(ids('Daniel P.'), ['dp']);
    expect(names('Daniel, Daniel Ruiz'), isEmpty);
  });

  test('a surname that does not fit is somebody new', () {
    expect(ids('Marcus Cho'), isEmpty);
    expect(names('Marcus Cho'), ['Marcus Cho+']);
    expect(names('Daniel Cho'), ['Daniel Cho+']);
    expect(names('Noe Garcia'), ['Noe Garcia+']);
  });

  test('offers unknown names next to a known one', () {
    expect(ids('Marcus and Grace Kim'), ['m']);
    expect(names('Marcus and Grace Kim'), ['Grace Kim+']);
    expect(names('grace kim'), ['Grace Kim+']);
  });

  test('does not take other words for names', () {
    expect(names('Marcus at Starbucks'), isEmpty);
    expect(names('Marcus. Talked about Work'), isEmpty);
    expect(names('marcus boba'), isEmpty);
    expect(names('a few people from work'), isEmpty);
    expect(resolver.resolve('General Notes').unresolved, isEmpty);
  });

  test('handles nicknames, apostrophes, middle names and possessives', () {
    expect(ids("mars, d'andre"), unorderedEquals(['m', 'o']));
    expect(ids("D'Andre Fox"), ['o']);
    expect(ids("Marcus's place"), ['m']);
  });
}
