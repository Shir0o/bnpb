import 'package:bnpb/models/contact.dart';

/// A name in a time tracking comment that could not be linked with certainty.
class UnresolvedName {
  const UnresolvedName({
    required this.text,
    this.contactIds = const [],
    this.isNew = false,
  });

  /// The name as written in the comment (e.g. `Daniel` or `Daniel Cho`).
  final String text;

  /// Contacts the first name fits: the possible answers to "Which Daniel?".
  final List<String> contactIds;

  /// Whether nobody in the contact list fits the whole name.
  final bool isNew;
}

/// Links the names written in a comment to contacts without ever guessing:
/// a name that fits several contacts, or whose surname fits none, is returned
/// as unresolved for the user to answer.
class ContactNameResolver {
  ContactNameResolver(List<Contact> contacts) {
    for (final contact in contacts) {
      final last = _words(contact.lastName ?? '').map((w) => w.key).join(' ');
      _lastNames[contact.id] = last;
      for (final name in {
        contact.fullName,
        '${contact.firstName} ${contact.lastName ?? ''}',
        contact.firstName,
        contact.nickname ?? '',
      }) {
        final words = _words(name).map((w) => w.key).toList();
        if (words.isEmpty) continue;
        _idsByName.putIfAbsent(words.join(' '), () => {}).add(contact.id);
        if (words.length > _longestName) _longestName = words.length;
      }
    }
  }

  final Map<String, Set<String>> _idsByName = {};
  final Map<String, String> _lastNames = {};
  int _longestName = 0;

  static final RegExp _separators = RegExp(
    r'[,;&+/\u2013\u2014]|\s+-\s+|\b(?:and|y)\b',
    caseSensitive: false,
  );
  static final RegExp _sentenceEnd = RegExp(r'[!?:()\n]|(?<=\p{L}{2})\.(?=\s)',
      unicode: true, caseSensitive: false);
  static final RegExp _notWordCharacter = RegExp(
    r'[^\p{L}\p{N}_]',
    unicode: true,
  );

  /// Words after which a comment stops naming people ("w/ Abel at Starbucks").
  static const Set<String> _detailWords = {
    'at', 'in', 'on', 'to', 'for', 'from', 'about', 'after', 'before',
    'near', //
    'en',
  };

  /// Finds the people named in [text].
  ///
  /// With [offerUnknown], names that match nobody are returned too, so they
  /// can be offered as new contacts. Only set it when a marker says that
  /// [text] is a list of names.
  ({List<String> contactIds, List<UnresolvedName> unresolved}) resolve(
    String text, {
    bool offerUnknown = false,
  }) {
    final linked = <String>{};
    final unresolved = <String, UnresolvedName>{};
    void leaveOpen(String name,
            {Set<String> ids = const {}, bool isNew = false}) =>
        unresolved.putIfAbsent(
          name.toLowerCase(),
          () => UnresolvedName(
            text: name,
            contactIds: ids.toList(),
            isNew: isNew,
          ),
        );

    final sentences = text.split(_sentenceEnd);
    for (final (index, sentence) in sentences.indexed) {
      var namesPeople = offerUnknown && index == 0;
      for (final segment in sentence.split(_separators)) {
        final words = _words(segment);
        final unknown = <String>[];
        void flushUnknown() {
          if (unknown.isNotEmpty) leaveOpen(unknown.join(' '), isNew: true);
          unknown.clear();
        }

        var i = 0;
        while (i < words.length) {
          final match = _longestMatch(words, i);
          if (match == null) {
            if (_detailWords.contains(words[i].key)) namesPeople = false;
            if (namesPeople && words[i].isCapitalized) {
              unknown.add(words[i].text);
            } else {
              flushUnknown();
            }
            i++;
            continue;
          }

          flushUnknown();
          final start = i;
          i += match.length;
          var ids = match.ids;
          final written = words.sublist(start, i).map((w) => w.text).join(' ');

          // A capitalized word right after a first name is a surname. It has
          // to fit, or this is somebody else with the same first name.
          final isFirstNameOnly = !ids.any(
            (id) =>
                _lastNames[id]!.isNotEmpty &&
                ' ${match.name}'.endsWith(' ${_lastNames[id]!}'),
          );
          if (isFirstNameOnly &&
              i < words.length &&
              words[i].isCapitalized &&
              _longestMatch(words, i) == null) {
            final surname = words[i];
            i++;
            final fitting =
                ids.where((id) => _lastNames[id]!.startsWith(surname.key));
            if (fitting.isEmpty) {
              leaveOpen('$written ${surname.text}', ids: ids, isNew: true);
              continue;
            }
            ids = fitting.toSet();
          }

          if (ids.length == 1) {
            linked.add(ids.single);
          } else {
            leaveOpen(written, ids: ids);
          }
        }
        flushUnknown();
      }
    }

    // Lowercase words are only taken for a name when nothing else was found
    // and the comment is short enough to be one ("w/ daniel cho").
    if (offerUnknown && linked.isEmpty && unresolved.isEmpty) {
      for (final segment in sentences.first.split(_separators)) {
        final words = _words(segment);
        if (words.isEmpty ||
            words.length > 3 ||
            words.any((w) => _detailWords.contains(w.key))) {
          continue;
        }
        leaveOpen(
          words
              .map((w) => w.text[0].toUpperCase() + w.text.substring(1))
              .join(' '),
          isNew: true,
        );
      }
    }

    return (
      contactIds: linked.toList(),
      // Naming someone in full elsewhere in the comment answers the question.
      unresolved: unresolved.values
          .where((name) => name.isNew || !name.contactIds.any(linked.contains))
          .toList(),
    );
  }

  ({Set<String> ids, int length, String name})? _longestMatch(
    List<_Word> words,
    int start,
  ) {
    for (var length = _longestName; length > 0; length--) {
      if (start + length > words.length) continue;
      final name =
          words.sublist(start, start + length).map((w) => w.key).join(' ');
      final ids = _idsByName[name];
      if (ids != null) return (ids: ids, length: length, name: name);
    }
    return null;
  }

  static List<_Word> _words(String text) => text
      .split(RegExp(r'[\s\-]+'))
      .map(_Word.new)
      .where((w) => w.key.isNotEmpty)
      .toList();
}

class _Word {
  _Word(String raw)
      : text = raw.replaceAll(RegExp(r"['\u2019]s$"), '').replaceAll(
            RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true), '');

  final String text;

  late final String key =
      text.replaceAll(ContactNameResolver._notWordCharacter, '').toLowerCase();

  bool get isCapitalized => text[0] != text[0].toLowerCase();
}
