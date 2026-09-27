import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/ride_details_model.dart' show RideDetails;
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/rate_ride_card.dart';
import '../widgets/rating_modal.dart';
import '../widgets/trip_widgets.dart';

class RideCompletedScreen extends StatefulWidget {
  const RideCompletedScreen({super.key});

  @override
  State<RideCompletedScreen> createState() => _RideCompletedScreenState();
}

class _RideCompletedScreenState extends State<RideCompletedScreen> {
  late final Map _args;
  late final double _amount;
  late final String _pickup;

  /// Addresses of the pickups after the first, in order. Empty for a
  /// single-pickup ride.
  late final List<String> _morePickups;
  late final String _drop;
  late final String _distance;
  late final String _duration;
  late final String _payment;
  late final String _rideId;
  late final String _driverName;
  late final String _vehicle;

  /// The stars the rider gave, once they have. Null until then — and also when
  /// the ride is reviewed on record without a score.
  int? _rating;

  /// Already rated or reviewed — here, or before this screen opened. Once
  /// true, the rider is never asked again.
  bool _reviewed = false;

  /// What the rider wrote, when the record carries it.
  String _review = '';

  /// Route arguments are read once. This callback fires again every time an
  /// inherited dependency changes — including when the rating sheet pushes on
  /// top of this route — and the fields below can only be written once.
  bool _argsLoaded = false;
  bool _ratingPrompted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsLoaded) return;
    _argsLoaded = true;

    _args = (ModalRoute.of(context)?.settings.arguments as Map?) ?? {};
    _amount = double.tryParse(_args["amount"]?.toString() ?? "") ?? 0.0;
    _pickup = _args["pickup"]?.toString() ?? "Pickup Location";
    final more = _args["morePickups"];
    _morePickups = more is List
        ? [
            for (final a in more)
              a?.toString().trim().isNotEmpty == true
                  ? a.toString().trim()
                  : "Pickup Location",
          ]
        : const [];
    _drop = _args["drop"]?.toString() ?? "Drop Location";
    _distance = _args["distance"]?.toString() ?? "N/A";
    _duration = _args["duration"]?.toString() ?? "N/A";
    _payment = _args["payment"]?.toString() ?? "Cash";
    _rideId = _args["rideId"]?.toString() ?? "";
    _driverName = _args["driverName"]?.toString() ?? "Your Driver";
    _vehicle = _args["vehicle"]?.toString() ?? "";

    // Tracking hands over what the settled ride record says, when it has it.
    if (_args["reviewed"] == true) {
      _reviewed = true;
      _rating = (_args["userRating"] as num?)?.round();
      _review = _args["userReview"]?.toString() ?? "";
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_ratingPrompted) {
        _ratingPrompted = true;
        _maybePromptRating();
      }
    });
  }

  /// Asks for a rating once, as the trip ends — but only for a trip that has
  /// none yet.
  ///
  /// The server is asked first. This screen opens again whenever tracking
  /// closes out a finished ride — after a restart, or from an old
  /// notification — and a rider who already rated it, here or from Ride
  /// Details, must never be made to rate the same trip twice. If the check
  /// itself fails, the rider is asked as before.
  Future<void> _maybePromptRating() async {
    if (_reviewed || _rating != null) return;

    final record = await _fetchRecord();
    if (!mounted) return;

    if (record != null && record.hasReviewed) {
      setState(() {
        _reviewed = true;
        _rating = record.userRating?.round();
        _review = record.userReview;
      });
      return;
    }
    _promptRating();
  }

  /// The ride as the server has it now, or null when it cannot be read.
  /// Bounded, so a slow link delays the question by seconds, not minutes.
  Future<RideDetails?> _fetchRecord() async {
    if (_rideId.isEmpty) return null;
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) return null;
      final res = await ApiService.rideDetails(token: token, rideId: _rideId)
          .timeout(const Duration(seconds: 6));
      final data = res['data'];
      if (res['success'] != true || data is! Map) return null;
      return RideDetails.fromJson(Map<String, dynamic>.from(data));
    } catch (e) {
      debugPrint('Ride completed: review check failed: $e');
      return null;
    }
  }

  /// Rate or skip — a tap on the dimmed background doesn't count as either.
  /// Skipped, the card on this screen is still there to rate from.
  Future<void> _promptRating() async {
    final stars = await showRatingSheet(
      context,
      rideId: _rideId,
      driverName: _driverName,
      vehicle: _vehicle,
      dismissible: false,
    );
    if (mounted && stars != null) {
      setState(() {
        _rating = stars;
        _reviewed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const SizedBox(height: 24),
            // ── success icon ─────────────────────────────────
            Center(
              child: Container(
                width: 118,
                height: 118,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.green.withValues(alpha: .12),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.green.withValues(alpha: .18),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: AppColors.green,
                  size: 76,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "Ride Completed",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "Thank you for riding with MyRide",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.textMuted,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 28),
            _fareCard(context, _amount),
            const SizedBox(height: 18),
            _routeCard(context, _pickup, _drop),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: _miniCard(context, _distance, "Distance")),
                const SizedBox(width: 10),
                Expanded(child: _miniCard(context, _duration, "Duration")),
                const SizedBox(width: 10),
                Expanded(child: _miniCard(context, _payment, "Payment")),
              ],
            ),
            const SizedBox(height: 18),
            _driverCard(context, _args),
            const SizedBox(height: 18),
            RateRideCard(
              rideId: _rideId,
              driverName: _driverName,
              vehicle: _vehicle,
              rating: _rating,
              reviewed: _reviewed,
              review: _review,
              onRated: (stars) => setState(() {
                _rating = stars;
                _reviewed = true;
              }),
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 56,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/home',
                    (route) => false,
                  );
                },
                child: const Text(
                  "Back To Home",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fareCard(BuildContext context, double amount) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _card(context, radius: 24),
      child: Column(
        children: [
          Text("Total Fare",
              style: TextStyle(
                  color: context.textSecondary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            "₹${amount.toStringAsFixed(0)}",
            style: TextStyle(
              fontSize: 42,
              fontWeight: FontWeight.w900,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            "Settled via $_payment",
            style: TextStyle(
              color: context.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _routeCard(BuildContext context, String pickup, String drop) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _card(context),
      child: Column(
        children: [
          _routeRow(context, Icons.circle, AppColors.green,
              _morePickups.isEmpty ? "Pickup" : "Pickup 1", pickup),
          for (var i = 0; i < _morePickups.length; i++) ...[
            Divider(height: 26, color: context.screenBorder),
            _routeRow(context, Icons.circle, AppColors.green, "Pickup ${i + 2}",
                _morePickups[i]),
          ],
          Divider(height: 26, color: context.screenBorder),
          _routeRow(context, Icons.location_on_rounded, AppColors.redBright,
              "Drop", drop),
        ],
      ),
    );
  }

  Widget _routeRow(BuildContext context, IconData icon, Color color,
      String title, String value) {
    return Row(
      children: [
        // The pickup dot is drawn smaller than the drop pin.
        Icon(icon, color: color, size: icon == Icons.circle ? 12 : 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: TextStyle(color: context.textMuted, fontSize: 12)),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w900)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _miniCard(BuildContext context, String value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: _card(context, radius: 16),
      child: Column(
        children: [
          Text(value,
              style: const TextStyle(fontWeight: FontWeight.w900),
              textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(label,
              style: TextStyle(color: context.textMuted, fontSize: 12),
              textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _driverCard(BuildContext context, Map args) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _card(context),
      child: DriverSummary(
        name: _driverName,
        rating: double.tryParse(args["driverRating"]?.toString() ?? "") ?? 0,
        vehicle: _vehicle,
        plate: args["vehicleNumber"]?.toString() ?? "",
      ),
    );
  }

  BoxDecoration _card(BuildContext context, {double radius = 20}) {
    return BoxDecoration(
      color: context.screenSurface,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: context.screenBorder),
      boxShadow: context.screenShadow,
    );
  }
}

