class RideHistoryModel {
  final String rideId;
  final String pickupAddress;
  final String dropAddress;
  final double estimatedFare;
  final String status;
  final String paymentMethod;
  final String paymentStatus;
  final String createdAt;
  final String driverId;

  RideHistoryModel({
    required this.rideId,
    required this.pickupAddress,
    required this.dropAddress,
    required this.estimatedFare,
    required this.status,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.createdAt,
    required this.driverId,
  });

  factory RideHistoryModel.fromJson(Map<String, dynamic> json) {
    return RideHistoryModel(
      rideId: json['_id'] ?? '',
      pickupAddress: json['pickup']?['address']?.toString() ?? 'Pickup',
      dropAddress: json['drop']?['address']?.toString() ?? 'Drop',
      estimatedFare: (json['estimatedFare'] ?? 0).toDouble(),
      status: json['status'] ?? '',
      paymentMethod: json['paymentMethod'] ?? '',
      paymentStatus: json['paymentStatus'] ?? '',
      createdAt: json['createdAt'] ?? '',
      driverId: json['driverId'] ?? '',
    );
  }
}
