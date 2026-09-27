/// One end of a parcel booking — where it is collected from or delivered to,
/// and who the rider should contact there.
class ParcelPoint {
  final double lat;
  final double lng;

  /// Formatted address from Places / reverse geocoding.
  final String address;

  final String contactName;
  final String contactPhone;

  /// "Floor/Door No, Building" — prepended to the address the rider sees.
  final String houseInfo;

  /// Serviced city this point falls in, resolved by reverse geocoding. Empty
  /// until the lookup runs, or when the point is outside every serviced city.
  final String cityId;
  final String cityName;

  const ParcelPoint({
    required this.lat,
    required this.lng,
    required this.address,
    this.contactName = '',
    this.contactPhone = '',
    this.houseInfo = '',
    this.cityId = '',
    this.cityName = '',
  });

  /// A point is only usable once someone can be reached at it.
  bool get hasContact =>
      contactName.trim().isNotEmpty && contactPhone.trim().length >= 10;

  /// What the rider should see — door/floor first, since that is what they
  /// need once they are at the address.
  String get fullAddress {
    final house = houseInfo.trim();
    return house.isEmpty ? address : '$house, $address';
  }

  /// Shape expected by `pickupPoints` / `dropPoints` on /api/rides/create.
  Map<String, dynamic> toPointJson() => {
        'lat': lat,
        'lng': lng,
        'address': fullAddress,
      };

  ParcelPoint copyWith({
    double? lat,
    double? lng,
    String? address,
    String? contactName,
    String? contactPhone,
    String? houseInfo,
    String? cityId,
    String? cityName,
  }) {
    return ParcelPoint(
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      address: address ?? this.address,
      contactName: contactName ?? this.contactName,
      contactPhone: contactPhone ?? this.contactPhone,
      houseInfo: houseInfo ?? this.houseInfo,
      cityId: cityId ?? this.cityId,
      cityName: cityName ?? this.cityName,
    );
  }
}

/// Parcel types the backend accepts. `PACKAGE` is its default.
class ParcelType {
  final String value;
  final String label;

  const ParcelType(this.value, this.label);

  static const all = [
    ParcelType('PACKAGE', 'Package'),
    ParcelType('DOCUMENT', 'Document'),
    ParcelType('ELECTRONICS', 'Electronics'),
    ParcelType('CLOTHES', 'Clothes'),
    ParcelType('FOOD', 'Food'),
    ParcelType('OTHER', 'Other'),
  ];
}
