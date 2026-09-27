import '../core/money.dart';

// ── Wire helpers ─────────────────────────────────────────────────────────────

/// Reads a number the backend may send as a number or as a string, and treats
/// anything unreadable as zero — a fare line that cannot be parsed must not
/// take the whole breakup down with it.
num _num(dynamic value) {
  if (value is num) return value;
  return num.tryParse(value?.toString() ?? '') ?? 0;
}

String _str(dynamic value) => value?.toString().trim() ?? '';

/// Null when absent or unparseable — every caller renders a dash rather than
/// guessing a date.
DateTime? _date(dynamic value) {
  final raw = value?.toString();
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

/// "ONE_WAY" → "One way", "INTERCITY" → "Intercity".
String titleCase(String value) => value
    .split(RegExp(r'[\s_]+'))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
    .join(' ');

// ── Fare ─────────────────────────────────────────────────────────────────────

/// One label/amount row of the fare breakup.
///
/// [amount] is signed: a discount is negative, so the column the rider reads
/// adds up to [RideFareBreakup.subtotal] by plain summation.
class RideFareLine {
  final String label;

  /// Secondary text under the label — "Covers up to ₹1,00,000", "5% of fare".
  final String? note;

  final num amount;

  /// Drawn in the positive/green treatment and written with a minus sign.
  final bool isDiscount;

  const RideFareLine({
    required this.label,
    required this.amount,
    this.note,
    this.isDiscount = false,
  });

  String get formattedAmount => signedMoney(amount);
}

/// The fare, itemised.
///
/// Every component is listed only when it is non-zero — a rider does not need
/// to read "Night charge ₹0" — with one deliberate exception:
/// [bookingAndConvenienceCharges], which is always shown so the platform fee is
/// never something the rider has to infer from a gap in the numbers.
class RideFareBreakup {
  /// The itemised rows, in the order they should be rendered.
  final List<RideFareLine> lines;

  /// What [lines] add up to.
  final num subtotal;

  /// What the ride actually cost — `finalFare` once it is set, and the
  /// estimate before that.
  final num total;

  /// [total] minus [subtotal]. Non-zero when the backend applied something it
  /// did not itemise, which it does today: a completed ride can come back with
  /// components summing to ₹1,430 and a final fare of ₹1,010. Rather than
  /// print a column that does not add up, the difference is shown as its own
  /// line — see [adjustmentLine].
  final num adjustment;

  /// True while the ride has not been settled, so the total is still the
  /// estimate rather than what was charged.
  final bool isEstimate;

  /// The platform fee, always rendered even at zero.
  final num bookingAndConvenienceCharges;

  const RideFareBreakup({
    required this.lines,
    required this.subtotal,
    required this.total,
    required this.adjustment,
    required this.isEstimate,
    required this.bookingAndConvenienceCharges,
  });

  /// Rounding noise is not an adjustment — anything under half a rupee is
  /// treated as the column adding up.
  bool get hasAdjustment => adjustment.abs() >= 0.5;

  /// The reconciling row, or null when the components already total.
  ///
  /// A negative difference is a discount in the rider's favour and says so; a
  /// positive one is named neutrally, because the backend has not told us what
  /// it is and inventing a reason would be worse than admitting we cannot name
  /// one.
  RideFareLine? get adjustmentLine {
    if (!hasAdjustment) return null;

    return adjustment < 0
        ? RideFareLine(
            label: 'Discount',
            amount: adjustment,
            isDiscount: true,
          )
        : RideFareLine(label: 'Other adjustments', amount: adjustment);
  }

  /// Nothing worth showing a breakup card for.
  bool get isEmpty => lines.isEmpty && total == 0;

  factory RideFareBreakup.fromJson(Map<String, dynamic> json) {
    final lines = <RideFareLine>[];

    void add(
      String label,
      num amount, {
      String? note,
      bool always = false,
      bool discount = false,
    }) {
      if (!always && amount == 0) return;
      lines.add(
        RideFareLine(
          label: label,
          amount: discount ? -amount.abs() : amount,
          note: note,
          isDiscount: discount,
        ),
      );
    }

    // `rideCharge` and `rideFare` are the same number under two names. Read
    // whichever is set rather than adding them together.
    final rideFare = _num(json['rideCharge']) != 0
        ? _num(json['rideCharge'])
        : _num(json['rideFare']);

    final extraKm = _num(json['extraKm']);
    final waitingMinutes = _num(json['waitingTimeMinutes']);
    final gstPercentage = _num(json['gstPercentage']);

    final parcel = _map(json['parcelDetails']);
    final insurance = _map(json['insurance']);

    // The newer combined field wins; the older `bookingFee` is the fallback so
    // a ride written before the rename still shows its fee — never both, which
    // would double-count it.
    final booking = _num(json['bookingFeesAndConvenienceCharges']) != 0
        ? _num(json['bookingFeesAndConvenienceCharges'])
        : _num(json['bookingFee']);

    final insuranceFee = _num(json['insuranceFee']) != 0
        ? _num(json['insuranceFee'])
        : _num(insurance['amount']);
    final coverage = _num(insurance['coverageAmount']);
    final insuranceLabel = _str(insurance['label']).isNotEmpty
        ? _str(insurance['label'])
        : 'Trip insurance';

    add('Ride fare', rideFare);
    add(
      extraKm > 0 ? 'Extra distance (${_plainNumber(extraKm)} km)' : 'Extra distance',
      _num(json['extraKmCharge']),
    );
    add('Night charge', _num(json['nightCharge']));
    add(
      waitingMinutes > 0
          ? 'Waiting charge (${_plainNumber(waitingMinutes)} min)'
          : 'Waiting charge',
      _num(json['waitingCharge']),
    );
    add('Toll charges', _num(json['tollCharges']));
    add('Parking charges', _num(json['parkingCharges']));
    add('Weight surcharge', _num(parcel['weightSurcharge']));
    add('Fragile handling', _num(parcel['fragileFee']));

    // Always shown — see the class doc.
    add('Booking & convenience fee', booking, always: true);

    add(
      gstPercentage > 0 ? 'GST (${_plainNumber(gstPercentage)}%)' : 'GST',
      _num(json['gstAmount']),
    );
    add(
      insuranceLabel,
      insuranceFee,
      note: coverage > 0 ? 'Covers up to ${money(coverage)}' : null,
    );
    add('Tip to driver', _num(json['tipAmount']));
    add(
      'Subscription discount',
      _num(json['subscriptionDiscount']),
      discount: true,
    );

    final subtotal = lines.fold<num>(0, (sum, line) => sum + line.amount);

    final finalFare = _num(json['finalFare']);
    final estimatedFare = _num(json['estimatedFare']);
    final total = finalFare != 0 ? finalFare : estimatedFare;

    return RideFareBreakup(
      lines: lines,
      subtotal: subtotal,
      total: total,
      adjustment: total - subtotal,
      isEstimate: finalFare == 0,
      bookingAndConvenienceCharges: booking,
    );
  }
}

/// 5 → "5", 2.5 → "2.5" — a whole number should not read "5.0 km".
String _plainNumber(num value) {
  final v = value.toDouble();
  return v == v.roundToDouble()
      ? v.toStringAsFixed(0)
      : v.toStringAsFixed(1).replaceAll(RegExp(r'0$'), '');
}

// ── Sub-objects ──────────────────────────────────────────────────────────────

class RideDriver {
  final String name;
  final String phone;
  final num rating;
  final num totalRides;

  const RideDriver({
    required this.name,
    required this.phone,
    required this.rating,
    required this.totalRides,
  });

  bool get hasPhone => phone.isNotEmpty;

  /// A ride that never found a driver has nothing to show in that card.
  bool get isEmpty => name.isEmpty && phone.isEmpty;

  factory RideDriver.fromJson(Map<String, dynamic> json) {
    final name = _str(json['name']).isNotEmpty
        ? _str(json['name'])
        : [_str(json['firstName']), _str(json['lastName'])]
            .where((p) => p.isNotEmpty)
            .join(' ');

    return RideDriver(
      name: name,
      phone: _str(json['phone']),
      rating: _num(json['rating']),
      totalRides: _num(json['totalRides']),
    );
  }
}

/// The vehicle, assembled from the two places the response describes it: the
/// category sits on `vehicleId` (MINI, 4 seats) and the actual car on
/// `driverId` (red Maruti Swift, TS08EQ5678).
class RideVehicle {
  final String categoryName;
  final String modelName;
  final String modelColor;
  final String number;
  final num capacity;

  const RideVehicle({
    required this.categoryName,
    required this.modelName,
    required this.modelColor,
    required this.number,
    required this.capacity,
  });

  bool get isEmpty =>
      categoryName.isEmpty && modelName.isEmpty && number.isEmpty;

  /// "Red Maruti Swift", or just the category when the driver record carries
  /// no model.
  String get displayName {
    final model = [modelColor, modelName].where((p) => p.isNotEmpty).join(' ');
    if (model.isNotEmpty) return model;
    return categoryName.isNotEmpty ? titleCase(categoryName) : 'Vehicle';
  }

  /// "MINI · 4 seats" — the second line under [displayName].
  String get subtitle {
    final parts = <String>[
      if (categoryName.isNotEmpty) categoryName.toUpperCase(),
      if (capacity > 0) '${_plainNumber(capacity)} seats',
    ];
    return parts.join(' · ');
  }

  factory RideVehicle.fromJson({
    required Map<String, dynamic> vehicle,
    required Map<String, dynamic> driver,
  }) {
    return RideVehicle(
      categoryName: _str(vehicle['name']),
      modelName: _str(driver['modelName']),
      modelColor: _str(driver['modelColor']),
      number: _str(driver['vehicleNumber']),
      capacity: _num(vehicle['capacity']),
    );
  }
}

class RidePayment {
  final String method;
  final String status;
  final num walletDeducted;
  final num remaining;

  const RidePayment({
    required this.method,
    required this.status,
    required this.walletDeducted,
    required this.remaining,
  });

  bool get isPaid => status.toUpperCase() == 'PAID';

  String get methodLabel => switch (method.toUpperCase()) {
        'CASH' => 'Cash',
        'ONLINE' => 'Online payment',
        'WALLET' => 'MyRide Wallet',
        'UPI' => 'UPI',
        '' => 'Payment',
        _ => titleCase(method),
      };

  String get statusLabel => status.isEmpty ? 'Unknown' : titleCase(status);

  /// A paid ride can still come back carrying the full fare in
  /// `remainingAmountToPay`, so the amount due is only believed while the ride
  /// is unpaid — otherwise a settled trip shows a balance that is not owed.
  bool get hasAmountDue => !isPaid && remaining > 0;

  factory RidePayment.fromJson(Map<String, dynamic> json) {
    return RidePayment(
      method: _str(json['paymentMethod']),
      status: _str(json['paymentStatus']),
      walletDeducted: _num(json['walletAmountDeducted']),
      remaining: _num(json['remainingAmountToPay']),
    );
  }
}

class RideInsurance {
  final bool included;
  final String label;
  final num amount;
  final num coverageAmount;

  const RideInsurance({
    required this.included,
    required this.label,
    required this.amount,
    required this.coverageAmount,
  });

  factory RideInsurance.fromJson(Map<String, dynamic> json) {
    return RideInsurance(
      included: json['included'] == true,
      label: _str(json['label']).isNotEmpty
          ? _str(json['label'])
          : 'Trip insurance',
      amount: _num(json['amount']),
      coverageAmount: _num(json['coverageAmount']),
    );
  }
}

class RideParcel {
  final String receiverName;
  final String receiverPhone;
  final String parcelType;
  final num weightKg;
  final bool isFragile;
  final String pickupInstructions;
  final String deliveryInstructions;

  const RideParcel({
    required this.receiverName,
    required this.receiverPhone,
    required this.parcelType,
    required this.weightKg,
    required this.isFragile,
    required this.pickupInstructions,
    required this.deliveryInstructions,
  });

  /// `parcelDetails` is present on every ride, mostly full of nulls — a cab
  /// trip carries one too. This is what separates a real parcel from that.
  bool get hasContent =>
      receiverName.isNotEmpty ||
      receiverPhone.isNotEmpty ||
      parcelType.isNotEmpty ||
      weightKg > 0 ||
      isFragile ||
      pickupInstructions.isNotEmpty ||
      deliveryInstructions.isNotEmpty;

  String get typeLabel =>
      parcelType.isEmpty ? 'Parcel' : titleCase(parcelType);

  String get weightLabel =>
      weightKg > 0 ? '${_plainNumber(weightKg)} kg' : '';

  factory RideParcel.fromJson(Map<String, dynamic> json) {
    return RideParcel(
      receiverName: _str(json['receiverName']),
      receiverPhone: _str(json['receiverPhone']),
      parcelType: _str(json['parcelType']),
      weightKg: _num(json['weightKg']),
      isFragile: json['isFragile'] == true,
      pickupInstructions: _str(json['pickupInstructions']),
      deliveryInstructions: _str(json['deliveryInstructions']),
    );
  }
}

// ── The ride ─────────────────────────────────────────────────────────────────

/// One ride as `GET /api/customers/ride/{rideId}` returns it.
///
/// The response carries far more than the screen shows (search radius, request
/// fan-out, route breadcrumbs); this is only what the details screen renders,
/// which is why unrelated keys are simply not read.
class RideDetails {
  final String id;

  /// The human reference — "RIDE592787". Distinct from [id], which is the
  /// Mongo `_id` the route is keyed on.
  final String rideId;

  final String status;
  final String category;
  final String tripType;
  final String serviceType;

  final String pickupAddress;
  final String dropAddress;

  /// Stops between the first pickup and the final drop, when the trip has any.
  final List<String> stops;

  final num distanceKm;

  /// Estimated trip length in minutes, as quoted at booking.
  final num estimatedMinutes;

  final DateTime? bookedAt;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final DateTime? scheduledPickupTime;
  final DateTime? returnDate;

  final RideDriver driver;
  final RideVehicle vehicle;
  final RidePayment payment;
  final RideFareBreakup fare;
  final RideInsurance? insurance;
  final RideParcel parcel;

  /// What the rider scored this trip, once they have rated it. Null until
  /// then — including when the backend writes a 0 for "not rated" — and also
  /// when the backend says the trip is reviewed without sending the score.
  final num? userRating;

  /// What the rider wrote with that rating, when the backend sends it.
  final String userReview;

  /// Whether the rider has already rated or reviewed this trip. This, not
  /// [userRating], decides whether the screen asks for a rating: the backend
  /// can say "reviewed" without the score. See [RideDetails._hasReviewed].
  final bool hasReviewed;

  final String cancelledBy;
  final String cancellationReason;

  final String pickupCity;
  final String dropCity;

  const RideDetails({
    required this.id,
    required this.rideId,
    required this.status,
    required this.category,
    required this.tripType,
    required this.serviceType,
    required this.pickupAddress,
    required this.dropAddress,
    required this.stops,
    required this.distanceKm,
    required this.estimatedMinutes,
    required this.bookedAt,
    required this.startedAt,
    required this.endedAt,
    required this.scheduledPickupTime,
    required this.returnDate,
    required this.driver,
    required this.vehicle,
    required this.payment,
    required this.fare,
    required this.insurance,
    required this.parcel,
    required this.userRating,
    this.userReview = '',
    this.hasReviewed = false,
    required this.cancelledBy,
    required this.cancellationReason,
    required this.pickupCity,
    required this.dropCity,
  });

  bool get isCompleted => status.toUpperCase() == 'COMPLETED';

  bool get isCancelled => status.toUpperCase() == 'CANCELLED';

  bool get isRated => hasReviewed;

  /// A finished trip the rider hasn't rated or reviewed — the one case the
  /// details screen asks for a rating.
  bool get canBeRated => isCompleted && !hasReviewed;

  /// Still running — the one state where calling the driver makes sense.
  bool get isActive => !isCompleted && !isCancelled;

  String get statusLabel => status.isEmpty ? 'Unknown' : titleCase(status);

  /// How long the trip actually took, from the two timestamps. Null while it
  /// is still running or when the backend never wrote them.
  Duration? get elapsed {
    final start = startedAt;
    final end = endedAt;
    if (start == null || end == null) return null;
    final diff = end.difference(start);
    return diff.isNegative ? null : diff;
  }

  /// Only the category decides this. `parcelDetails` is written onto every
  /// ride — an intercity cab comes back carrying `parcelType: "PACKAGE"` and a
  /// 1 kg weight — so trusting its contents would put a parcel card on a trip
  /// that never carried one.
  bool get isParcel => category.toUpperCase() == 'PARCEL';

  bool get isInsured =>
      insurance?.included == true || (insurance?.amount ?? 0) > 0;

  /// The pills under the header — "Intercity", "One way", "AC", "MINI".
  List<String> get tripTags => [
        if (category.isNotEmpty) titleCase(category),
        if (tripType.isNotEmpty) titleCase(tripType),
        if (serviceType.isNotEmpty) serviceType.toUpperCase(),
        if (vehicle.categoryName.isNotEmpty) vehicle.categoryName.toUpperCase(),
      ];

  factory RideDetails.fromJson(Map<String, dynamic> json) {
    final pickup = _map(json['pickup']);
    final drop = _map(json['drop']);
    final driver = _map(json['driverId']);
    final vehicle = _map(json['vehicleId']);

    final pickupPoints = _addresses(json['pickupPoints']);
    final dropPoints = _addresses(json['dropPoints']);

    final pickupAddress = _str(pickup['address']).isNotEmpty
        ? _str(pickup['address'])
        : (pickupPoints.isNotEmpty ? pickupPoints.first : '');
    final dropAddress = _str(drop['address']).isNotEmpty
        ? _str(drop['address'])
        : (dropPoints.isNotEmpty ? dropPoints.last : '');

    // Everything between the first pickup and the final drop is a stop the
    // rider added; the two ends are already shown on their own.
    final stops = <String>[
      ...pickupPoints.skip(1),
      ...dropPoints.take(dropPoints.isEmpty ? 0 : dropPoints.length - 1),
    ].where((a) => a.isNotEmpty && a != pickupAddress && a != dropAddress).toList();

    final insurance = _map(json['insurance']);
    final reviews = _reviewRecords(json);
    final reviewed = _hasReviewed(json, reviews);

    return RideDetails(
      id: _str(json['_id']),
      rideId: _str(json['rideId']),
      status: _str(json['status']),
      category: _str(json['category']),
      tripType: _str(json['tripType']),
      serviceType: _str(json['serviceType']),
      pickupAddress: pickupAddress,
      dropAddress: dropAddress,
      stops: stops,
      distanceKm: _num(json['distance']),
      estimatedMinutes: _num(json['duration']),
      bookedAt: _date(json['createdAt']),
      startedAt: _date(json['startedAt']),
      endedAt: _date(json['endedAt']),
      scheduledPickupTime: _date(json['scheduledPickupTime']),
      returnDate: _date(json['returnDate']),
      driver: RideDriver.fromJson(driver),
      vehicle: RideVehicle.fromJson(vehicle: vehicle, driver: driver),
      payment: RidePayment.fromJson(json),
      fare: RideFareBreakup.fromJson(json),
      insurance: insurance.isEmpty ? null : RideInsurance.fromJson(insurance),
      parcel: RideParcel.fromJson(_map(json['parcelDetails'])),
      userRating: _userRating(json, reviews, reviewed: reviewed),
      userReview: _userReview(json, reviews, reviewed: reviewed),
      hasReviewed: reviewed,
      cancelledBy: _str(json['cancelledBy']),
      cancellationReason: _str(json['cancellationReason']),
      pickupCity: _str(json['pickupCity']),
      dropCity: _str(json['dropCity']),
    );
  }

  // ── The rider's review ─────────────────────────────────────────────────────
  //
  // The backend reports it in several places at once:
  //
  //   • top-level flags — `isReviewed`, `isRated`, `hasReviewed`, `reviewGiven`
  //   • the review record — `customerReview`, null until the rider reviews,
  //     with `userReview` and `reviewDetails` as other spellings of the same
  //   • the score and text — `userRating` (a number or a record),
  //     `customerRating` and `review`
  //
  // Any one flag, record or score is enough to count the trip as reviewed.

  static const _reviewFlags = [
    'isReviewed',
    'isRated',
    'hasReviewed',
    'reviewGiven',
  ];

  /// The review records this response carries, wherever it put them.
  /// `userRating` counts when it is a record rather than a bare score.
  static List<Map<String, dynamic>> _reviewRecords(Map<String, dynamic> json) =>
      [
        for (final key in const [
          'customerReview',
          'userReview',
          'reviewDetails',
          'userRating',
        ])
          _map(json[key]),
      ].where((record) => record.isNotEmpty).toList();

  static bool _isTrue(dynamic value) =>
      value == true || value?.toString().toLowerCase() == 'true';

  /// A score from a bare number or a record (`{rating: 4, …}`). Zero or
  /// missing is "not rated": no one gives a trip no stars.
  static num? _score(dynamic raw) {
    final value = raw is Map ? (raw['rating'] ?? raw['stars']) : raw;
    if (value == null) return null;
    final score = _num(value);
    return score > 0 ? score.clamp(1, 5) : null;
  }

  static bool _hasReviewed(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> records,
  ) {
    if (_reviewFlags.any((key) => _isTrue(json[key]))) return true;
    for (final record in records) {
      if (_reviewFlags.any((key) => _isTrue(record[key]))) return true;
      if (_score(record) != null) return true;
    }
    return _score(json['userRating']) != null;
  }

  /// The rider's own score for the trip. `customerRating` is only read once
  /// the trip is known to be reviewed, since on its own the name could as
  /// well mean the driver's score for the customer.
  static num? _userRating(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> records, {
    required bool reviewed,
  }) {
    final bare = _score(json['userRating']);
    if (bare != null) return bare;
    for (final record in records) {
      final score = _score(record);
      if (score != null) return score;
    }
    return reviewed ? _score(json['customerRating']) : null;
  }

  /// What the rider wrote. Records first; the top-level `review` only once
  /// the trip is known to be reviewed.
  static String _userReview(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> records, {
    required bool reviewed,
  }) {
    for (final record in records) {
      final text = _str(record['review'] ?? record['comment']);
      if (text.isNotEmpty) return text;
    }
    // A plain string under `userReview` is the review text itself.
    final plain = json['userReview'];
    if (plain is String && plain.trim().isNotEmpty) return plain.trim();
    return reviewed ? _str(json['review']) : '';
  }

  static List<String> _addresses(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((p) => _str(p['address']))
        .where((a) => a.isNotEmpty)
        .toList();
  }
}
