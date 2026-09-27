import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';

/// A map set into the page as a rounded card, with controls floating in its
/// corners.
///
/// Used where the map is one part of a scrolling screen rather than the whole
/// of it — live tracking and a shared trip.
class MapCard extends StatelessWidget {
  final double height;
  final Widget map;
  final Widget? topLeft;
  final Widget? topRight;
  final Widget? bottomRight;

  const MapCard({
    super.key,
    required this.height,
    required this.map,
    this.topLeft,
    this.topRight,
    this.bottomRight,
  });

  /// The map sits in a scrolling page. Without an eager recogniser a drag on
  /// it scrolls the page instead of panning the map. Pass this to the
  /// GoogleMap's `gestureRecognizers`.
  static final Set<Factory<OneSequenceGestureRecognizer>> gestures = {
    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
  };

  /// Keeps markers clear of the corner controls, and the Google logo clear of
  /// the rounded corners. Pass this to the GoogleMap's `padding`.
  static const EdgeInsets mapPadding = EdgeInsets.fromLTRB(10, 60, 10, 10);

  /// Room for the camera around what it is fitted to.
  static const double fitPadding = 44;

  /// About 44% of the screen, within sensible bounds.
  static double heightFor(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.44).clamp(280.0, 440.0);

  @override
  Widget build(BuildContext context) {
    const radius = 22.0;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(radius),
        // Shadows don't read on the dark theme; a hairline does.
        border: context.isDarkMode
            ? Border.all(color: context.screenBorder)
            : null,
        boxShadow: context.isDarkMode
            ? null
            : [
                BoxShadow(
                  color: AppColors.black.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            Positioned.fill(child: map),
            if (topLeft != null)
              Positioned(
                top: 12,
                left: 12,
                // Leaves the top-right corner to its own control.
                right: topRight != null ? 80 : 12,
                child: Align(alignment: Alignment.topLeft, child: topLeft),
              ),
            if (topRight != null)
              Positioned(top: 12, right: 12, child: topRight!),
            if (bottomRight != null)
              Positioned(bottom: 12, right: 12, child: bottomRight!),
          ],
        ),
      ),
    );
  }
}

/// A white chip floating over a map: a coloured dot and a short status.
class MapStatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const MapStatusChip({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.45),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: context.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A round white control floating over a map.
class MapRoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const MapRoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink =
        context.isDarkMode ? AppColors.brandBlue : AppColors.brandPrimary;
    return Tooltip(
      message: tooltip,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.black.withValues(alpha: 0.12),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: context.screenSurface,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: 44,
              child: Icon(icon, color: ink, size: 20),
            ),
          ),
        ),
      ),
    );
  }
}
