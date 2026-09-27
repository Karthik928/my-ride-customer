import 'package:flutter/material.dart';

import '../core/app_colors.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  SHIMMER
//
//  Loading placeholders shaped like the content they stand in for, with a soft
//  highlight sweeping across them. One sweep drives a whole [Shimmer] subtree,
//  so every box inside it moves in step instead of pulsing on its own clock.
// ══════════════════════════════════════════════════════════════════════════════

/// Sweeps a highlight across every [ShimmerBox] (or any opaque shape) below
/// it. Read by screen readers as a single "Loading" rather than as the empty
/// boxes it is made of.
///
/// Honours the system's reduce-motion setting: the boxes stay, the sweep does
/// not.
class Shimmer extends StatefulWidget {
  final Widget child;

  /// What a screen reader announces in place of the placeholders.
  final String semanticsLabel;

  const Shimmer({
    super.key,
    required this.child,
    this.semanticsLabel = 'Loading',
  });

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? AppColors.darkShimmerBase : AppColors.lightShimmerBase;
    final high = dark ? AppColors.darkShimmerHigh : AppColors.lightShimmerHigh;

    return Semantics(
      label: widget.semanticsLabel,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _ctrl,
          child: widget.child,
          builder: (context, child) => ShaderMask(
            // Paints the gradient only where the child is opaque, so the
            // boxes carry the sweep and the gaps between them stay clear.
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [base, high, base],
              stops: const [0.35, 0.5, 0.65],
              transform: _SweepTransform(_ctrl.value),
            ).createShader(bounds),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Slides the gradient from fully off the left edge to fully off the right.
class _SweepTransform extends GradientTransform {
  final double t;

  const _SweepTransform(this.t);

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (2 * t - 1), 0, 0);
}

/// One placeholder shape. Its own colour never shows — the enclosing
/// [Shimmer] paints over it — so it only needs to be opaque.
class ShimmerBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  final BoxShape shape;

  const ShimmerBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  }) : shape = BoxShape.rectangle;

  /// A circle [size] across — an avatar, a radio button.
  const ShimmerBox.circle({super.key, required double size})
      : width = size,
        height = size,
        radius = 0,
        shape = BoxShape.circle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.black,
        shape: shape,
        borderRadius:
            shape == BoxShape.circle ? null : BorderRadius.circular(radius),
      ),
    );
  }
}

/// Stand-in for a vehicle picker list — art, name, fare and radio on each row,
/// laid out like the rows it will be replaced by so nothing jumps when the
/// fares land.
class VehicleListSkeleton extends StatelessWidget {
  final int rows;

  /// Whether each row has a second line under the name (seats, ETA…).
  final bool withSubtitle;

  const VehicleListSkeleton({
    super.key,
    this.rows = 3,
    this.withSubtitle = false,
  });

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      semanticsLabel: 'Loading vehicles',
      child: Column(
        children: [
          for (var i = 0; i < rows; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  const ShimmerBox(width: 38, height: 38, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Varied widths read as names, not as a grid of bars.
                        ShimmerBox(width: 120.0 - i * 18, height: 13),
                        if (withSubtitle) ...[
                          const SizedBox(height: 6),
                          const ShimmerBox(width: 64, height: 9),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const ShimmerBox(width: 46, height: 15),
                  const SizedBox(width: 8),
                  const ShimmerBox.circle(size: 20),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
