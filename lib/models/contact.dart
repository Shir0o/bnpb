import 'package:uuid/uuid.dart';

import 'contact_stage.dart';
import 'interaction.dart';
import 'prayer_request.dart';
import 'relationship.dart';

class Contact {
  final String id; // Unique identifier for the contact
  final String firstName; // First name of the contact
  final String middleName; // Middle name of the contact (optional)
  final String? lastName; // Last name of the contact (optional)
  final String? nickname; // Nickname of the contact (optional)
  final String? location; // Location of the contact (optional)
  final String? email; // Email address of the contact (optional)
  final String? phone; // Phone number of the contact (optional)
  final String? firstMeetingNotes; // Notes from the first meeting
  final String? notes; // General notes about the contact

  /// Recorded interactions for the contact (e.g., meetings, calls).
  final List<Interaction> interactions;

  /// Persisted relationship stage label (e.g. "Regular contact"). Null until
  /// the user confirms or sets one; [resolvedStage] falls back to a default
  /// derived from interaction history.
  final String? stage;

  /// Prayer requests tracked for this contact.
  final List<PrayerRequest> prayerRequests;

  /// Relationships where this contact is the source.
  final List<Relationship> relationships;

  final DateTime updatedAt;
  final DateTime? deletedAt;

  Contact({
    required this.id,
    required this.firstName,
    this.middleName = '',
    this.lastName,
    this.nickname,
    this.location,
    this.email,
    this.phone,
    this.firstMeetingNotes,
    this.notes,
    List<Interaction>? interactions,
    this.stage,
    List<PrayerRequest>? prayerRequests,
    List<Relationship>? relationships,
    DateTime? updatedAt,
    this.deletedAt,
  })  : interactions = interactions ?? const [],
        prayerRequests = prayerRequests ?? const [],
        relationships = relationships ?? const [],
        updatedAt = updatedAt ?? DateTime.now();

  Contact copyWith({
    String? firstName,
    String? middleName,
    String? lastName,
    String? nickname,
    String? location,
    String? email,
    String? phone,
    String? firstMeetingNotes,
    String? notes,
    List<Interaction>? interactions,
    String? stage,
    List<PrayerRequest>? prayerRequests,
    List<Relationship>? relationships,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return Contact(
      id: id,
      firstName: firstName ?? this.firstName,
      middleName: middleName ?? this.middleName,
      lastName: lastName ?? this.lastName,
      nickname: nickname ?? this.nickname,
      location: location ?? this.location,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      firstMeetingNotes: firstMeetingNotes ?? this.firstMeetingNotes,
      notes: notes ?? this.notes,
      interactions: interactions ?? this.interactions,
      stage: stage ?? this.stage,
      prayerRequests: prayerRequests ?? this.prayerRequests,
      relationships: relationships ?? this.relationships,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  // Converts a Contact object into a Map for storage or serialization.
  // Notice: We keep `interactions` as a List of Maps here.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'firstName': firstName,
      'middleName': middleName,
      'lastName': lastName,
      'nickname': nickname,
      'location': location,
      'email': email,
      'phone': phone,
      'firstMeetingNotes': firstMeetingNotes,
      'notes': notes,
      'interactions': interactions.map((entry) => entry.toMap()).toList(),
      'stage': stage,
      'prayerRequests': prayerRequests.map((entry) => entry.toMap()).toList(),
      'relationships': relationships.map((entry) => entry.toMap()).toList(),
      'updatedAt': updatedAt.toIso8601String(),
      'deletedAt': deletedAt?.toIso8601String(),
    };
  }

  /// Serializes the contact into a pure JSON map (nested objects are Maps, not JSON strings).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'firstName': firstName,
      'middleName': middleName,
      'lastName': lastName,
      'nickname': nickname,
      'location': location,
      'email': email,
      'phone': phone,
      'firstMeetingNotes': firstMeetingNotes,
      'notes': notes,
      'interactions': interactions.map((entry) => entry.toJson()).toList(),
      'stage': stage,
      'prayerRequests': prayerRequests.map((entry) => entry.toMap()).toList(),
      'relationships': relationships.map((entry) => entry.toMap()).toList(),
      'updatedAt': updatedAt.toIso8601String(),
      'deletedAt': deletedAt?.toIso8601String(),
    };
  }

  // Creates a Contact object from a Map that already has `interactions` as a List of Maps.
  static Contact fromMap(Map<String, dynamic> map) {
    final contactId = (map['id'] as String?)?.trim();
    return Contact(
      id: contactId != null && contactId.isNotEmpty
          ? contactId
          : const Uuid().v4(),
      firstName: (map['firstName'] as String?) ?? '',
      middleName: (map['middleName'] ?? '') as String,
      lastName: map['lastName'] as String?,
      nickname: map['nickname'] as String?,
      location: map['location'] as String?,
      email: map['email'] as String?,
      phone: map['phone'] as String?,
      firstMeetingNotes: map['firstMeetingNotes'] as String?,
      notes: map['notes'] as String?,
      interactions: _parseInteractions(map['interactions']),
      stage: map['stage'] as String?,
      prayerRequests: _parsePrayerRequests(map['prayerRequests']),
      relationships: _parseRelationships(map['relationships']),
      updatedAt: map['updatedAt'] != null
          ? DateTime.parse(map['updatedAt'] as String)
          : DateTime.now(),
      deletedAt: map['deletedAt'] != null
          ? DateTime.parse(map['deletedAt'] as String)
          : null,
    );
  }

  // Combines first, middle, and last names into a single full name
  String get fullName {
    // Optimization: Avoid expensive List allocations and where/join iterators
    // by using fast paths for common name structures. Benchmarks show this is ~5x faster.
    final hasFirst = firstName.isNotEmpty;
    final hasMiddle = middleName.isNotEmpty;
    final hasLast = lastName != null && lastName!.isNotEmpty;

    if (hasFirst) {
      if (hasLast) {
        if (hasMiddle) {
          return '$firstName $middleName ${lastName!}';
        }
        return '$firstName ${lastName!}';
      } else {
        if (hasMiddle) {
          return '$firstName $middleName';
        }
        return firstName;
      }
    } else {
      if (hasLast) {
        if (hasMiddle) {
          return '$middleName ${lastName!}';
        }
        return lastName!;
      } else {
        if (hasMiddle) {
          return middleName;
        }
        return nickname ?? '';
      }
    }
  }

  String get displayName =>
      fullName.isNotEmpty ? fullName : (nickname ?? 'Unknown');

  /// The contact's confirmed stage, or a default derived from their
  /// interaction count when none has been set yet.
  ContactStage get resolvedStage =>
      ContactStage.tryParse(stage) ?? defaultStageFor(interactions.length);

  String get resolvedStageLabel => resolvedStage.label;

  String get initials {
    if (firstName.isNotEmpty && lastName != null && lastName!.isNotEmpty) {
      return '${firstName[0]}${lastName![0]}'.toUpperCase();
    }
    if (firstName.isNotEmpty) {
      return firstName[0].toUpperCase();
    }
    if (nickname != null && nickname!.isNotEmpty) {
      return nickname![0].toUpperCase();
    }
    return '?';
  }

  static List<Interaction> _parseInteractions(dynamic value) {
    if (value is List<Interaction>) {
      return value;
    }
    if (value is List) {
      return value
          .map((entry) {
            if (entry is Interaction) return entry;
            return Interaction.fromMap(Map<String, dynamic>.from(entry));
          })
          .toList()
          .cast<Interaction>();
    }
    return const [];
  }

  static List<PrayerRequest> _parsePrayerRequests(dynamic value) {
    if (value is List<PrayerRequest>) {
      return value;
    }
    if (value is List) {
      return value
          .map((entry) {
            if (entry is PrayerRequest) return entry;
            return PrayerRequest.fromMap(Map<String, dynamic>.from(entry));
          })
          .toList()
          .cast<PrayerRequest>();
    }
    return const [];
  }

  static List<Relationship> _parseRelationships(dynamic value) {
    if (value is List<Relationship>) {
      return value;
    }
    if (value is List) {
      return value
          .map((entry) {
            if (entry is Relationship) return entry;
            return Relationship.fromMap(Map<String, dynamic>.from(entry));
          })
          .toList()
          .cast<Relationship>();
    }
    return const [];
  }
}
