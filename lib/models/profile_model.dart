import 'emergency_contact_model.dart';

export 'emergency_contact_model.dart';

/// Genders the profile endpoint accepts, with the label each is shown as.
class Gender {
  final String value;
  final String label;

  const Gender(this.value, this.label);

  static const male = Gender('MALE', 'Male');
  static const female = Gender('FEMALE', 'Female');
  static const other = Gender('OTHER', 'Other');

  static const all = [male, female, other];

  /// The gender for a stored value, or null when it is missing or unknown —
  /// an existing account may predate the field entirely.
  static Gender? fromValue(String? raw) {
    final key = raw?.trim().toUpperCase();
    if (key == null || key.isEmpty) return null;
    for (final gender in all) {
      if (gender.value == key) return gender;
    }
    return null;
  }

  /// What to show for a stored value when there is nothing to select — falls
  /// back to the raw string so an unexpected value is still visible.
  static String labelFor(String? raw) {
    final match = fromValue(raw);
    if (match != null) return match.label;
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? 'Not set' : trimmed;
  }
}

/// Who may be matched to drive the rider — the profile's `ridePreference`.
///
/// [femaleOnly] is offered to female riders only. [any] is what turning it
/// back off sends; it is the value rides already carry as their
/// `driverGenderPreference` when no preference is set.
abstract final class RidePreference {
  static const any = 'ANY';
  static const femaleOnly = 'FEMALE_ONLY';

  static bool isFemaleOnly(String? raw) =>
      raw?.trim().toUpperCase() == femaleOnly;

  /// Whether a rider of [gender] may choose [femaleOnly] at all.
  static bool offeredTo(String? gender) =>
      Gender.fromValue(gender)?.value == Gender.female.value;

  /// What to send to go from [current] to [wantFemaleOnly], or null when
  /// nothing changes. Update-profile is a partial update, so leaving the field
  /// out keeps whatever is saved — only a real change is ever sent.
  static String? change({
    required String current,
    required bool wantFemaleOnly,
  }) {
    if (isFemaleOnly(current) == wantFemaleOnly) return null;
    return wantFemaleOnly ? femaleOnly : any;
  }
}

class ProfileModel {
  final String id;
  final String name;
  final String phone;
  final String email;
  final String gender;

  /// `FEMALE_ONLY`, `ANY`, or empty on accounts that never set one.
  final String ridePreference;
  final String profileImage;
  final bool isProfileComplete;
  final String createdAt;

  /// Always present — an unset contact arrives with empty strings, not null.
  final EmergencyContact emergencyContact;

  ProfileModel({
    required this.id,
    required this.name,
    required this.phone,
    required this.email,
    required this.gender,
    this.ridePreference = '',
    required this.profileImage,
    required this.isProfileComplete,
    required this.createdAt,
    this.emergencyContact = const EmergencyContact(),
  });

  factory ProfileModel.fromJson(Map<String, dynamic> json) {
    return ProfileModel(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      phone: json['phone'] ?? '',
      email: json['email'] ?? '',
      gender: json['gender'] ?? '',
      ridePreference: json['ridePreference']?.toString() ?? '',
      profileImage: json['profileImage'] ?? '',
      isProfileComplete: json['isProfileComplete'] ?? false,
      createdAt: json['createdAt'] ?? '',
      emergencyContact: EmergencyContact.fromJson(
        json['emergencyContact'] is Map
            ? Map<String, dynamic>.from(json['emergencyContact'] as Map)
            : null,
      ),
    );
  }
}
