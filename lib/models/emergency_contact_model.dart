/// The one person the rider wants called if something goes wrong on a trip.
///
/// The backend always sends the object, using "" for anything the rider has
/// not filled in yet — never null — so every field here defaults to "" and a
/// missing contact is an [isEmpty] one rather than a null model.
class EmergencyContact {
  final String name;
  final String phone;
  final String relation;

  const EmergencyContact({
    this.name = '',
    this.phone = '',
    this.relation = '',
  });

  factory EmergencyContact.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const EmergencyContact();
    return EmergencyContact(
      name: json['name']?.toString().trim() ?? '',
      phone: json['phone']?.toString().trim() ?? '',
      relation: json['relation']?.toString().trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'relation': relation,
      };

  /// Nothing worth calling. A relation on its own is not a contact, so only
  /// name and phone decide this.
  bool get isEmpty => name.isEmpty && phone.isEmpty;

  bool get isNotEmpty => !isEmpty;

  /// "Suresh Kumar (Father)" — the relation is dropped when unset.
  String get label => relation.isEmpty ? name : '$name ($relation)';

  EmergencyContact copyWith({
    String? name,
    String? phone,
    String? relation,
  }) {
    return EmergencyContact(
      name: name ?? this.name,
      phone: phone ?? this.phone,
      relation: relation ?? this.relation,
    );
  }

  /// Relations the picker offers. Free text is not accepted anywhere in the
  /// app, so the admin console sees a known set.
  static const relations = [
    'Father',
    'Mother',
    'Spouse',
    'Sibling',
    'Friend',
    'Other',
  ];
}
