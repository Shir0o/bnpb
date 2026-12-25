import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/contact_name_resolver.dart';

/// Parses time tracking CSV export files and extracts candidate interactions.
class TimeTrackerParser {
  /// Parses time tracking CSV content and extracts [CandidateInteraction]s
  /// for records tagged with "Contact".
  ///
  /// The CSV needs a header row with at least `activity name`, `time started`
  /// and `record tags`; `comment` and `duration minutes` are optional. A row is
  /// read only when `record tags` contains `contact`.
  ///
  /// [markers] are the comment prefixes that signal a contact name follows
  /// (default `w/` and `with `). When a marker is present, only text after it
  /// is scanned for names. When no marker is present, the whole comment is
  /// scanned but only a strong name signature (full name, first+last, or
  /// nickname) counts.
  static List<CandidateInteraction> parseCsv(
    String csvContent, {
    List<Contact> contacts = const [],
    List<String> markers = const ['w/', 'with '],
  }) {
    if (csvContent.trim().isEmpty) return [];

    final rows = Csv(autoDetect: false).decode(csvContent);

    if (rows.isEmpty) return [];

    // Find header column indices
    final headerRow =
        rows.first.map((e) => e.toString().trim().toLowerCase()).toList();
    final activityIdx = headerRow.indexOf('activity name');
    final startIdx = headerRow.indexOf('time started');
    final commentIdx = headerRow.indexOf('comment');
    final tagsIdx = headerRow.indexOf('record tags');
    final durationMinIdx = headerRow.indexOf('duration minutes');

    if (activityIdx == -1 || startIdx == -1 || tagsIdx == -1) {
      return [];
    }

    final candidates = <CandidateInteraction>[];
    final resolver = ContactNameResolver(contacts);

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.length <= tagsIdx) continue;

      final tags = row[tagsIdx].toString();
      if (!tags.toLowerCase().contains('contact')) {
        continue;
      }

      final activityName = row[activityIdx].toString().trim();
      final timeStartedStr = row[startIdx].toString().trim();
      final comment = commentIdx != -1 && row.length > commentIdx
          ? row[commentIdx].toString().trim()
          : '';
      final durationStr = durationMinIdx != -1 && row.length > durationMinIdx
          ? row[durationMinIdx].toString().trim()
          : null;

      DateTime occurredAt;
      try {
        occurredAt = DateTime.parse(timeStartedStr);
      } catch (_) {
        continue;
      }

      final durationMinutes =
          durationStr != null ? int.tryParse(durationStr) : null;

      final fingerprint = _generateFingerprint(
        timeStartedStr: timeStartedStr,
        durationMinutes: durationMinutes,
        activityName: activityName,
        comment: comment,
      );

      final extraction = _extractContactsAndSummary(
        activityName: activityName,
        comment: comment,
        contacts: contacts,
        resolver: resolver,
        markers: markers,
      );

      candidates.add(
        CandidateInteraction(
          fingerprint: fingerprint,
          occurredAt: occurredAt,
          durationMinutes: durationMinutes,
          activityName: activityName,
          summary: extraction.summary,
          matchedContactIds: extraction.contactIds,
          rawComment: comment,
          // Default to unselected when comment is empty or no contact is matched,
          // so empty/noise records don't silently import without review.
          selected:
              comment.trim().isNotEmpty && extraction.contactIds.isNotEmpty,
        ),
      );
    }

    return candidates;
  }

  /// Repairs an interaction imported by the parser before two fixes:
  /// - Comments without a marker were titled with only the text after the
  ///   matched name (`noe sammy fernando` → `<Activity> - sammy fernando`).
  /// - A one-word full name (e.g. `Noe`) stopped the names after it from
  ///   being linked, including after a marker (`w/ noe sammy fernando`).
  ///
  /// [notes] is the raw comment stored at import. Returns the corrected
  /// summary and the contacts named in the comment, or `null` when [summary]
  /// isn't what the old parser produced (e.g. the user edited it). Pass a
  /// shared [resolver] when repairing many records.
  static ({String summary, List<String> contactIds})? repairLegacyImport({
    required String summary,
    required String? notes,
    required List<Contact> contacts,
    required List<String> markers,
    ContactNameResolver? resolver,
  }) {
    final names = resolver ?? ContactNameResolver(contacts);
    final comment = notes?.trim() ?? '';
    if (comment.isEmpty) return null;

    // Marker comments kept the right title; only participants need re-linking.
    final marker = _matchMarker(comment, markers);
    if (marker != null) {
      final prefix = marker.$1?.trim() ?? '';
      final importedSuffix = prefix.isEmpty ? ' $comment' : ' - $prefix';
      if (summary.length <= importedSuffix.length ||
          !summary.endsWith(importedSuffix)) {
        return null;
      }
      return (
        summary: summary,
        contactIds: names.resolve(marker.$2).contactIds,
      );
    }

    // Old parser dropped the names before the matched one from the title.
    final strictMatch = _matchStrongName(comment, contacts);
    if (strictMatch != null) {
      final remainder = comment.substring(strictMatch.$2).trim();
      final legacySuffix = ' - $remainder';
      if (remainder.isNotEmpty && summary.endsWith(legacySuffix)) {
        final activityName =
            summary.substring(0, summary.length - legacySuffix.length);
        if (activityName.isNotEmpty) {
          final extraction = _extractContactsAndSummary(
            activityName: activityName,
            comment: comment,
            contacts: contacts,
            resolver: names,
            markers: markers,
          );
          return (
            summary: extraction.summary,
            contactIds: extraction.contactIds
          );
        }
      }
    }

    // Title is already what the parser produces; only participants may be
    // missing.
    final dash = _matchDashSeparator(comment);
    final fullSuffix = ' - $comment';
    final dashSuffix = (dash != null && dash.$1.isEmpty && dash.$2.isNotEmpty)
        ? ' - ${dash.$2}'
        : null;
    for (final suffix in [fullSuffix, dashSuffix]) {
      if (suffix == null ||
          summary.length <= suffix.length ||
          !summary.endsWith(suffix)) {
        continue;
      }
      final extraction = _extractContactsAndSummary(
        activityName: summary.substring(0, summary.length - suffix.length),
        comment: comment,
        contacts: contacts,
        resolver: names,
        markers: markers,
      );
      if (extraction.contactIds.isNotEmpty) {
        return (summary: summary, contactIds: extraction.contactIds);
      }
    }
    return null;
  }

  /// Names in each candidate's comment that still need the user's answer, by
  /// fingerprint. Drafted candidates have none: their people were confirmed.
  static Map<String, List<UnresolvedName>> findUnresolvedNames(
    List<CandidateInteraction> candidates, {
    required List<Contact> contacts,
    required List<String> markers,
  }) {
    final resolver = ContactNameResolver(contacts);
    return {
      for (final candidate in candidates)
        if (candidate.status != CandidateStatus.drafted)
          candidate.fingerprint: _extractContactsAndSummary(
            activityName: candidate.activityName,
            comment: candidate.rawComment.trim(),
            contacts: contacts,
            resolver: resolver,
            markers: markers,
          )
              .unresolved
              .where(
                (name) =>
                    !name.contactIds.any(candidate.matchedContactIds.contains),
              )
              .toList(),
    };
  }

  /// Re-parses a staged [candidate] from its raw comment. People are added,
  /// and only removed when they were a guess: the name in the comment fits
  /// several contacts, or somebody who isn't a contact. Drafted candidates
  /// keep exactly the people that were confirmed for them.
  static CandidateInteraction reparseCandidate(
    CandidateInteraction candidate, {
    required List<Contact> contacts,
    required List<String> markers,
    ContactNameResolver? resolver,
  }) {
    final names = resolver ?? ContactNameResolver(contacts);
    if (candidate.rawComment.trim().isEmpty ||
        contacts.isEmpty ||
        candidate.status == CandidateStatus.drafted) {
      return candidate;
    }
    final extraction = _extractContactsAndSummary(
      activityName: candidate.activityName,
      comment: candidate.rawComment,
      contacts: contacts,
      resolver: names,
      markers: markers,
    );
    final repaired = repairLegacyImport(
      summary: candidate.summary,
      notes: candidate.rawComment,
      contacts: contacts,
      markers: markers,
      resolver: names,
    );
    final guessed = {
      for (final name in extraction.unresolved) ...name.contactIds,
    };
    final ids = <String>{
      ...candidate.matchedContactIds.where((id) => !guessed.contains(id)),
      ...extraction.contactIds,
      ...?repaired?.contactIds,
    }.toList();
    return candidate.copyWith(
      summary: repaired?.summary ?? candidate.summary,
      matchedContactIds: ids,
      selected: candidate.matchedContactIds.isEmpty && ids.isNotEmpty
          ? true
          : candidate.selected && ids.isNotEmpty,
    );
  }

  static String _generateFingerprint({
    required String timeStartedStr,
    required int? durationMinutes,
    required String activityName,
    required String comment,
  }) {
    final raw =
        '$timeStartedStr|${durationMinutes ?? ''}|$activityName|$comment';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  static _ExtractionResult _extractContactsAndSummary({
    required String activityName,
    required String comment,
    required List<Contact> contacts,
    required ContactNameResolver resolver,
    required List<String> markers,
  }) {
    if (comment.isEmpty) {
      return _ExtractionResult(summary: activityName, contactIds: []);
    }

    // 1. Marker-respected first. If a configured marker is present, only the
    // text after it is scanned for names. A bare first name is acceptable here
    // because the marker signals the user's intent to name a contact.
    final marker = _matchMarker(comment, markers);
    if (marker != null) {
      final prefix = marker.$1?.trim();
      final namesPart = marker.$2.trim();

      final names = resolver.resolve(namesPart, offerUnknown: true);
      String summary;
      if (prefix != null && prefix.isNotEmpty) {
        summary = '$activityName - $prefix';
      } else {
        summary = '$activityName $comment';
      }

      return _ExtractionResult(
        summary: summary,
        contactIds: names.contactIds,
        unresolved: names.unresolved,
      );
    }

    // 2. Dash separator (`-`, `--`, `–`, `—`): names after the dash are linked
    // like a marker, plus any strongly named contact before it.
    final dash = _matchDashSeparator(comment);
    var unresolved = const <UnresolvedName>[];
    if (dash != null && dash.$2.isNotEmpty) {
      final after = resolver.resolve(dash.$2);
      unresolved = after.unresolved;
      if (after.contactIds.isNotEmpty) {
        final ids = <String>{...after.contactIds};
        if (dash.$1.isNotEmpty && _matchStrongName(dash.$1, contacts) != null) {
          final before = resolver.resolve(dash.$1);
          ids.addAll(before.contactIds);
          unresolved = [...before.unresolved, ...unresolved];
        }
        return _ExtractionResult(
          summary: dash.$1.isEmpty
              ? '$activityName - ${dash.$2}'
              : '$activityName - $comment',
          contactIds: ids.toList(),
          unresolved: unresolved,
        );
      }
    }

    // 3. No marker present: strict whole-comment scan. Only a strong name
    // signature (full name, first+last, or nickname) counts — a bare first
    // name is treated as ambiguous to avoid false auto-associations. Once one
    // strong match confirms the comment names people, the rest of the names
    // in it are linked too, and the full comment is kept in the title.
    if (_matchStrongName(comment, contacts) != null) {
      final names = resolver.resolve(comment);
      return _ExtractionResult(
        summary: '$activityName - $comment',
        contactIds: names.contactIds,
        unresolved: names.unresolved,
      );
    }

    // 4. Fallback: general activity with comment.
    return _ExtractionResult(
      summary: '$activityName - $comment',
      contactIds: [],
      unresolved: unresolved,
    );
  }

  static final RegExp _dashSeparator =
      RegExp(r'(?:^|\s+)-+\s*|[\u2013\u2014]+');

  /// Unicode-safe whole-phrase match (so accented names like `José` work).
  static RegExp _wordBoundaryPattern(String phrase) => RegExp(
        r'(?<![\p{L}\p{N}_])' + RegExp.escape(phrase) + r'(?![\p{L}\p{N}_])',
        caseSensitive: false,
        unicode: true,
      );

  /// Splits [comment] at its first dash separator into `(before, after)`.
  /// Intra-word hyphens (`chit-chat`) don't count. `null` when absent.
  static (String, String)? _matchDashSeparator(String comment) {
    final match = _dashSeparator.firstMatch(comment);
    if (match == null) return null;
    return (
      comment.substring(0, match.start).trim(),
      comment.substring(match.end).trim(),
    );
  }

  /// Returns the first (leftmost) configured marker occurrence in [comment],
  /// as `(prefix, namesPart)` where [prefix] is the text before the marker and
  /// [namesPart] is the text after it. `null` when no marker is present.
  static (String?, String)? _matchMarker(String comment, List<String> markers) {
    (String?, String)? best;
    int? bestIndex;

    for (final marker in markers) {
      final m = marker.trim();
      if (m.isEmpty) continue;

      // A marker ending in a word character needs a trailing boundary so it
      // doesn't match inside a longer word (e.g. "with" must not match
      // "within"). Non-word markers (e.g. "w/") already self-delimit.
      final isDash = m == '-' || m == '\u2013' || m == '\u2014';
      final needsBoundary = RegExp(r'[A-Za-z0-9]$').hasMatch(m);
      final pattern = isDash
          ? _dashSeparator
          : RegExp(
              RegExp.escape(m) + (needsBoundary ? r'(?=\s|$)' : ''),
              caseSensitive: false,
            );

      final match = pattern.firstMatch(comment);
      if (match == null) continue;

      if (bestIndex == null || match.start < bestIndex) {
        bestIndex = match.start;
        final prefix = comment.substring(0, match.start);
        final namesPart = comment.substring(match.end);
        best = (prefix, namesPart);
      }
    }

    return best;
  }

  /// Scans the whole [comment] for a strong contact signature and returns
  /// `(contact, endIndex)` for the longest match, or `null`.
  static (Contact, int)? _matchStrongName(
    String comment,
    List<Contact> contacts,
  ) {
    (Contact, int)? best;
    int bestLength = 0;

    for (final contact in contacts) {
      final namesToCheck = <String>{
        contact.fullName.trim(),
        '${contact.firstName} ${contact.lastName ?? ''}'.trim(),
        if (contact.nickname != null && contact.nickname!.isNotEmpty)
          contact.nickname!.trim(),
      };

      for (final name in namesToCheck) {
        if (name.isEmpty) continue;

        final match = _wordBoundaryPattern(name).firstMatch(comment);
        if (match == null) continue;

        // Prefer the longest name signature (full over first, etc.).
        if (name.length > bestLength) {
          bestLength = name.length;
          best = (contact, match.end);
        }
      }
    }

    return best;
  }
}

class _ExtractionResult {
  final String summary;
  final List<String> contactIds;
  final List<UnresolvedName> unresolved;

  _ExtractionResult({
    required this.summary,
    required this.contactIds,
    this.unresolved = const [],
  });
}
