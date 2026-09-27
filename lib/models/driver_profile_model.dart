class DriverProfileModel {
  final String id;
  final String name;
  final String phone;
  final String profileImage;
  final String vehicleName;
  final String vehicleNumber;
  final double rating;
  final int totalRides;

  DriverProfileModel({
    required this.id,
    required this.name,
    required this.phone,
    required this.profileImage,
    required this.vehicleName,
    required this.vehicleNumber,
    required this.rating,
    required this.totalRides,
  });

  factory DriverProfileModel.fromJson(Map<String, dynamic> json) {
    return DriverProfileModel(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      phone: json['phone'] ?? '',
      profileImage: json['profileImage'] ?? '',
      vehicleName: json['vehicleType']?['name'] ?? '',
      vehicleNumber: json['vehicleNumber'] ?? '',
      rating: (json['rating'] ?? 0).toDouble(),
      totalRides: json['totalRides'] ?? 0,
    );
  }
}
