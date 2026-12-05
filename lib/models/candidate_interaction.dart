import 'package:bnpb/models/interaction.dart';

/// Review lifecycle of a staged time tracking candidate. `imported` and
/// `dismissed` rows act as tombstones that keep the decision synced across
/// devices without showing up in the staging queue again.
enum CandidateStatus { pending, drafted, imported, dismissed }

/// Parses a stored [CandidateStatus] name, falling back to [fallback].
CandidateStatus candidateStatusFromName(String? name,
        [CandidateStatus fallback = CandidateStatus.pending]) =>
    CandidateStatus.values.where((s) => s.name == name).firstOrNull ?? fallback;

/// An in-memory and staged representation of an exported time tracking row,
/// mapped to prospective BNPB contacts and fields for user review.
class CandidateInteraction {
  /// Creates a [CandidateInteraction].
  CandidateInteraction({
    required this.fingerprint,
    required this.occurredAt,
    required this.durationMinutes,
    required this.activityName,
    required this.summary,
    this.medium = 'In Person',
    required this.matchedContactIds,
    required this.rawComment,
    bool? selected,
    this.possibleDuplicateOf,
    this.duplicateReason,
    this.syncId,
    this.status = CandidateStatus.pending,
    this.updatedAt,
    this.deletedAt,
    this.createdInteractionSyncId,
    this.statusChangedAt,
  }) : selected = selected ??
            (rawComment.trim().isNotEmpty && matchedContactIds.isNotEmpty);

  /// SHA-256 fingerprint identifying this time tracking record for deduplication.
  final String fingerprint;

  /// Start timestamp of the tracked activity.
  ///
  /// Null only for migrated imported/dismissed tombstones whose source record
  /// was never staged (legacy preference fingerprints carry no timestamps).
  final DateTime? occurredAt;

  /// Duration in minutes, if available.
  final int? durationMinutes;

  /// Name of the activity from the time tracking export (e.g., "Contact").
  final String activityName;

  /// Human-readable summary editable by the user.
  String summary;

  /// Medium of the interaction (defaults to "In Person").
  String medium;

  /// Contact IDs matched from the comment or selected by the user.
  List<String> matchedContactIds;

  /// Raw comment string from the time tracking record.
  final String rawComment;

  /// Whether this candidate is selected for import.
  bool selected;

  /// ID of an existing interaction that this candidate possibly duplicates.
  String? possibleDuplicateOf;

  /// Explanation of why this candidate was flagged as a collision (e.g. time and attendee).
  String? duplicateReason;

  /// Cross-device identity of this candidate row. Generated when the row is
  /// first persisted; kept stable so sync payloads dedupe cleanly.
  final String? syncId;

  /// Current review status of this candidate.
  CandidateStatus status;

  /// Last local or remote modification of this row; drives sync conflicts.
  DateTime? updatedAt;

  /// Soft-delete marker, reserved so sync can express removals.
  DateTime? deletedAt;

  /// SyncId of the [Interaction] created when this candidate was imported.
  String? createdInteractionSyncId;

  /// When the review status last changed. Null for a never-decided pending
  /// row; an explicit reopen of a dismissed row stamps a newer value so the
  /// reopen can beat the old decision during sync.
  DateTime? statusChangedAt;

  /// Creates a copy of this [CandidateInteraction].
  CandidateInteraction copyWith({
    String? summary,
    String? medium,
    List<String>? matchedContactIds,
    bool? selected,
    String? possibleDuplicateOf,
    String? duplicateReason,
  }) {
    return CandidateInteraction(
      fingerprint: fingerprint,
      occurredAt: occurredAt,
      durationMinutes: durationMinutes,
      activityName: activityName,
      summary: summary ?? this.summary,
      medium: medium ?? this.medium,
      matchedContactIds: matchedContactIds ?? List.from(this.matchedContactIds),
      rawComment: rawComment,
      selected: selected ?? this.selected,
      possibleDuplicateOf: possibleDuplicateOf ?? this.possibleDuplicateOf,
      duplicateReason: duplicateReason ?? this.duplicateReason,
      syncId: syncId,
      status: status,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
      createdInteractionSyncId: createdInteractionSyncId,
      statusChangedAt: statusChangedAt,
    );
  }

  /// Converts this candidate into a committed [Interaction] entity.
  Interaction toInteraction() {
    return Interaction(
      occurredAt: occurredAt!,
      summary: summary,
      medium: medium,
      durationMinutes: durationMinutes,
      notes: rawComment.isNotEmpty ? rawComment : null,
      participantIds: List.from(matchedContactIds),
    );
  }

  /// Serializes this candidate to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'fingerprint': fingerprint,
      'occurredAt': occurredAt?.toIso8601String(),
      'durationMinutes': durationMinutes,
      'activityName': activityName,
      'summary': summary,
      'medium': medium,
      'matchedContactIds': matchedContactIds,
      'rawComment': rawComment,
      'selected': selected,
      'possibleDuplicateOf': possibleDuplicateOf,
      'duplicateReason': duplicateReason,
      'syncId': syncId,
      'status': status.name,
      'updatedAt': updatedAt?.toIso8601String(),
      'deletedAt': deletedAt?.toIso8601String(),
      'createdInteractionSyncId': createdInteractionSyncId,
      'statusChangedAt': statusChangedAt?.toIso8601String(),
    };
  }

  /// Deserializes a [CandidateInteraction] from JSON. Tolerates legacy
  /// payloads that predate the sync fields.
  factory CandidateInteraction.fromJson(Map<String, dynamic> json) {
    final rawComment = json['rawComment'] as String? ?? '';
    final matchedIds = (json['matchedContactIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    return CandidateInteraction(
      fingerprint: json['fingerprint'] as String,
      occurredAt: json['occurredAt'] == null
          ? null
          : DateTime.parse(json['occurredAt'] as String),
      durationMinutes: json['durationMinutes'] as int?,
      activityName: json['activityName'] as String,
      summary: json['summary'] as String,
      medium: (json['medium'] as String?) ?? 'In Person',
      matchedContactIds: matchedIds,
      rawComment: rawComment,
      selected: json['selected'] as bool? ??
          (rawComment.trim().isNotEmpty && matchedIds.isNotEmpty),
      possibleDuplicateOf: json['possibleDuplicateOf'] as String?,
      duplicateReason: json['duplicateReason'] as String?,
      syncId: json['syncId'] as String?,
      status: candidateStatusFromName(json['status'] as String?),
      updatedAt: json['updatedAt'] == null
          ? null
          : DateTime.parse(json['updatedAt'] as String),
      deletedAt: json['deletedAt'] == null
          ? null
          : DateTime.parse(json['deletedAt'] as String),
      createdInteractionSyncId: json['createdInteractionSyncId'] as String?,
      statusChangedAt: json['statusChangedAt'] == null
          ? null
          : DateTime.parse(json['statusChangedAt'] as String),
    );
  }
}
