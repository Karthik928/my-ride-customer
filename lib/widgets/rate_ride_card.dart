import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import 'rating_modal.dart';

/// Rating a finished ride, in place: five stars to tap while it is unrated,
/// and what the rider gave it once it is.
///
/// Tapping a star opens the rating sheet with that many already chosen, so a
/// rider who only wants to give stars is one tap from done.
///
/// Controlled: the screen owns [rating] and is told through [onRated], so a
/// rating given anywhere else — the sheet that opens by itself after a ride —
/// shows here too.
class RateRideCard extends StatelessWidget {
  final String rideId;
  final String driverName;
  final String vehicle;

  /// Null until the ride has been rated.
  final int? rating;

  /// The ride is already rated or reviewed, even when [rating] is unknown —
  /// the backend can report a review without its score. Never asks again.
  final bool reviewed;

  /// What the rider wrote, when there is anything to show.
  final String review;

  final ValueChanged<int> onRated;

  const RateRideCard({
    super.key,
    required this.rideId,
    required this.driverName,
    required this.onRated,
    this.vehicle = '',
    this.rating,
    this.reviewed = false,
    this.review = '',
  });

  Future<void> _rate(BuildContext context, int stars) async {
    final submitted = await showRatingSheet(
      context,
      rideId: rideId,
      driverName: driverName,
      vehicle: vehicle,
      initialStars: stars,
    );
    if (submitted != null) onRated(submitted);
  }

  @override
  Widget build(BuildContext context) {
    final rated = reviewed || (rating != null && rating! > 0);

    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: rated
                ? context.screenBorder
                : AppColors.amberBright.withValues(alpha: 0.45),
          ),
        ),
        child: rated ? _rated(context) : _unrated(context),
      ),
    );
  }

  Widget _unrated(BuildContext context) {
    final driver = driverName.trim().isEmpty ? '' : driverName.trim();
    final first = driver.split(' ').first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _badge(context),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Rate your ride',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    first.isEmpty
                        ? 'Tap a star to tell us how it went'
                        : 'How was your trip with $first?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: context.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Center(
          child: StarRatingBar(
            value: 0,
            size: 40,
            onChanged: (stars) => _rate(context, stars),
          ),
        ),
      ],
    );
  }

  Widget _rated(BuildContext context) {
    final stars = rating != null && rating! > 0 ? rating : null;

    // Stars get a line of their own under the title, so neither they nor
    // the words ever have to squeeze beside each other on a narrow phone.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _badge(context),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You rated this ride',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (stars != null) ...[
                        StarRatingBar(value: stars, size: 17),
                        const SizedBox(width: 8),
                      ] else ...[
                        const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.green,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          stars == null
                              ? 'Thanks for the feedback'
                              : ratingLabel(stars),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: context.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (review.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.screenBackground,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '“${review.trim()}”',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w600,
                color: context.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _badge(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: context.soft(AppColors.amberBright, lightAlpha: .14),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.star_rounded,
        color: AppColors.amberBright,
        size: 22,
      ),
    );
  }
}
