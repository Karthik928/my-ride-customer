import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/ride_status.dart';

/// Navy all but disappears on the dark theme's surfaces, so anything drawn in
/// the brand colour on a card switches to the brand blue there.
Color brandInk(BuildContext context) =>
    context.isDarkMode ? AppColors.brandBlue : AppColors.brandPrimary;

/// A driver's initials in a tinted circle — there is no driver photo to show.
class DriverAvatar extends StatelessWidget {
  final String name;
  final double radius;

  const DriverAvatar({super.key, required this.name, this.radius = 24});

  /// "K. Ramesh" → "KR", "Ramesh" → "R", "" → "?".
  static String initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .map((p) => p.replaceAll(RegExp(r'[^A-Za-z0-9]'), ''))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    final first = parts.first[0];
    final last = parts.length > 1 ? parts.last[0] : '';
    return (first + last).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final ink = brandInk(context);
    return CircleAvatar(
      radius: radius,
      backgroundColor: context.soft(ink, lightAlpha: .10),
      child: Text(
        initials(name),
        style: TextStyle(
          color: ink,
          fontWeight: FontWeight.w900,
          fontSize: radius * 0.62,
        ),
      ),
    );
  }
}

/// Who is driving and in what: initials, name, rating and vehicle, with the
/// plate on the right.
///
/// The name has its line to itself. With the rating beside it, a
/// two-word name was already truncating next to the plate.
class DriverSummary extends StatelessWidget {
  final String name;
  final String vehicle;
  final String plate;

  /// 0 hides it.
  final double rating;

  final double avatarRadius;

  const DriverSummary({
    super.key,
    required this.name,
    this.vehicle = '',
    this.plate = '',
    this.rating = 0,
    this.avatarRadius = 24,
  });

  @override
  Widget build(BuildContext context) {
    final details = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: context.textMuted,
    );

    return Row(
      children: [
        DriverAvatar(name: name, radius: avatarRadius),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Two lines before it gives up: a full name matters more than
              // a tidy row, and the plate beside it never yields.
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.25,
                  fontWeight: FontWeight.w900,
                  color: context.textPrimary,
                ),
              ),
              if (rating > 0 || vehicle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (rating > 0) ...[
                      const Icon(
                        Icons.star_rounded,
                        size: 15,
                        color: AppColors.amberBright,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        rating.toStringAsFixed(1),
                        style: details.copyWith(
                          fontWeight: FontWeight.w800,
                          color: context.textSecondary,
                        ),
                      ),
                      if (vehicle.isNotEmpty) Text('  ·  ', style: details),
                    ],
                    if (vehicle.isNotEmpty)
                      Flexible(
                        child: Text(
                          vehicle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: details,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        // The plate is what someone checks at the kerb, so it gets the
        // right-hand side to itself and is never the thing that truncates.
        if (plate.isNotEmpty) ...[
          const SizedBox(width: 10),
          PlateChip(plate),
        ],
      ],
    );
  }
}

/// The vehicle registration, styled as a plate — it is what someone checks at
/// the kerb, so it reads louder than the rest of the vehicle details.
class PlateChip extends StatelessWidget {
  final String plate;

  const PlateChip(this.plate, {super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Vehicle number $plate',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.screenBackground,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: context.textPrimary.withValues(alpha: 0.55),
            width: 1.5,
          ),
        ),
        child: Text(
          plate.toUpperCase(),
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 13,
            letterSpacing: 0.8,
            color: context.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// A ride's status as a small coloured chip.
class TripStatusChip extends StatelessWidget {
  final RideStatus status;

  const TripStatusChip(this.status, {super.key});

  static String label(RideStatus status) => switch (status) {
        RideStatus.searching => 'Finding driver',
        RideStatus.driverAssigned => 'Driver on the way',
        RideStatus.driverArrived => 'Driver arrived',
        RideStatus.ongoing => 'On trip',
        RideStatus.completed => 'Completed',
        RideStatus.cancelled => 'Cancelled',
        RideStatus.unknown => 'Live',
      };

  static Color color(RideStatus status) => switch (status) {
        RideStatus.driverArrived => AppColors.amber,
        RideStatus.completed => AppColors.slate,
        RideStatus.cancelled => AppColors.error,
        RideStatus.searching => AppColors.brandBlueDark,
        _ => AppColors.green,
      };

  @override
  Widget build(BuildContext context) {
    final accent = color(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: context.soft(accent, lightAlpha: .10, darkAlpha: .20),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
          ),
          const SizedBox(width: 6),
          Text(
            label(status),
            style: TextStyle(
              color: accent,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pickup and drop as a timeline — with any further pickups between them.
class TripRoute extends StatelessWidget {
  final String pickup;
  final String drop;
  final String pickupLabel;

  /// Pickups after the first, in the order they are collected, drawn between
  /// [pickup] and [drop]. Empty for a plain two-stop ride.
  final List<({String label, String address})> morePickups;

  /// Addresses wrap to this many lines before they ellipsize.
  final int maxLines;

  const TripRoute({
    super.key,
    required this.pickup,
    required this.drop,
    this.pickupLabel = 'PICKUP',
    this.morePickups = const [],
    this.maxLines = 2,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _stop(
          context,
          color: AppColors.green,
          label: pickupLabel,
          address: pickup.isEmpty ? 'Fetching address…' : pickup,
          connectorBelow: true,
        ),
        for (final stop in morePickups)
          _stop(
            context,
            color: AppColors.green,
            label: stop.label,
            // Nothing looks these up, so an empty one is not "fetching".
            address: stop.address.isEmpty ? 'Pickup point' : stop.address,
            connectorBelow: true,
          ),
        _stop(
          context,
          color: AppColors.error,
          label: 'DROP',
          address: drop.isEmpty ? 'Fetching address…' : drop,
        ),
      ],
    );
  }

  Widget _stop(
    BuildContext context, {
    required Color color,
    required String label,
    required String address,
    bool connectorBelow = false,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 16,
            child: Column(
              children: [
                const SizedBox(height: 3),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.screenSurface,
                    border: Border.all(color: color, width: 3.5),
                  ),
                ),
                if (connectorBelow)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        color: context.screenBorder,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: connectorBelow ? 14 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: context.textMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    address,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
