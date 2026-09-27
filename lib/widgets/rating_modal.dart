import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import 'trip_widgets.dart';

/// Asks the rider to rate a finished ride.
///
/// Resolves to the stars submitted, or null when the rider skipped or closed
/// the sheet. [initialStars] pre-selects a rating — the inline "Rate your ride"
/// card opens the sheet on whichever star was tapped.
///
/// One sheet for every place a ride can be rated from, so they cannot drift.
Future<int?> showRatingSheet(
  BuildContext context, {
  required String rideId,
  required String driverName,
  String vehicle = '',
  int initialStars = 0,
  bool dismissible = true,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    backgroundColor: AppColors.transparent,
    builder: (_) => _RatingSheet(
      rideId: rideId,
      driverName: driverName,
      vehicle: vehicle,
      initialStars: initialStars,
    ),
  );
}

/// "Poor" … "Excellent" — what each star count means, said back to the rider.
String ratingLabel(int stars) => switch (stars) {
      1 => 'Poor',
      2 => 'Below average',
      3 => 'Average',
      4 => 'Good',
      5 => 'Excellent',
      _ => '',
    };

class _RatingSheet extends StatefulWidget {
  final String rideId;
  final String driverName;
  final String vehicle;
  final int initialStars;

  const _RatingSheet({
    required this.rideId,
    required this.driverName,
    required this.vehicle,
    required this.initialStars,
  });

  @override
  State<_RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<_RatingSheet> {
  static const _maxComment = 200;

  /// What went well, for a good rating; what didn't, for a poor one. The
  /// rider picks from these instead of having to write it out.
  static const _praise = [
    'Safe driving',
    'On time',
    'Clean vehicle',
    'Polite driver',
    'Smooth ride',
    'Knew the route',
  ];
  static const _complaints = [
    'Rash driving',
    'Late pickup',
    'Unclean vehicle',
    'Rude behaviour',
    'Longer route',
    'Asked for extra cash',
  ];

  late int _stars = widget.initialStars.clamp(0, 5);
  final Set<String> _tags = {};
  final _comment = TextEditingController();

  bool _submitting = false;
  bool _done = false;
  String? _error;

  List<String> get _tagOptions => _stars >= 4 ? _praise : _complaints;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _setStars(int stars) {
    HapticFeedback.selectionClick();
    setState(() {
      _stars = stars;
      _error = null;
      // Praise doesn't belong on a two-star review, or a complaint on a five.
      _tags.retainAll(_tagOptions);
    });
  }

  void _toggleTag(String tag) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_tags.remove(tag)) _tags.add(tag);
    });
  }

  /// The tags, then whatever the rider wrote — one review string, which is all
  /// the endpoint takes.
  String get _review {
    final comment = _comment.text.trim();
    final tags = _tagOptions.where(_tags.contains).join(', ');
    if (tags.isEmpty) return comment;
    if (comment.isEmpty) return tags;
    return '$tags. $comment';
  }

  Future<void> _submit() async {
    if (_stars == 0 || _submitting) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _submitting = true;
      _error = null;
    });

    String? error;
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        error = 'Please log in again to rate this ride.';
      } else {
        final res = await ApiService.submitRating(
          token: token,
          rideId: widget.rideId,
          rating: _stars,
          review: _review,
        );
        if (!ApiService.ok(res)) {
          final message = res['message']?.toString().trim() ?? '';
          error = message.isEmpty ? "Couldn't submit your rating." : message;
        }
      }
    } catch (e) {
      debugPrint('Rating submit failed: $e');
      error = "Couldn't submit your rating. Please try again.";
    }

    if (!mounted) return;
    if (error != null) {
      setState(() {
        _submitting = false;
        _error = error;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _submitting = false;
      _done = true;
    });
    // Long enough to read "thank you", short enough not to be in the way.
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) Navigator.pop(context, _stars);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);

    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          10,
          20,
          // Clear of the keyboard when the comment box is focused, and of the
          // system navigation bar when it isn't.
          media.viewInsets.bottom + media.padding.bottom + 16,
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: _done ? _thanks() : _form(),
          ),
        ),
      ),
    );
  }

  Widget _form() {
    final driver = widget.driverName.trim().isEmpty
        ? 'your driver'
        : widget.driverName.trim();

    return Column(
      key: const ValueKey('form'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: context.screenBorder,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Center(child: DriverAvatar(name: driver, radius: 32)),
        const SizedBox(height: 14),
        Text(
          'How was your ride?',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.3,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          widget.vehicle.isEmpty
              ? 'Rate your trip with $driver'
              : 'Rate your trip with $driver · ${widget.vehicle}',
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: context.textMuted,
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: StarRatingBar(
            value: _stars,
            size: 46,
            onChanged: _submitting ? null : _setStars,
          ),
        ),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            _stars == 0 ? 'Tap a star to rate' : ratingLabel(_stars),
            key: ValueKey(_stars),
            textAlign: TextAlign.center,
            style: _stars == 0
                ? TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  )
                : TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: context.textPrimary,
                  ),
          ),
        ),
        // The rest only makes sense once there is a rating to explain.
        if (_stars > 0) ...[
          const SizedBox(height: 22),
          Text(
            _stars >= 4 ? 'What went well?' : 'What could be better?',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in _tagOptions)
                _TagChip(
                  label: tag,
                  selected: _tags.contains(tag),
                  onTap: _submitting ? null : () => _toggleTag(tag),
                ),
            ],
          ),
          const SizedBox(height: 16),
          _commentField(),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 17,
                color: AppColors.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 22),
        SizedBox(
          height: 54,
          child: FilledButton(
            onPressed: _stars == 0 || _submitting ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandPrimary,
              foregroundColor: AppColors.white,
              disabledBackgroundColor: context.screenBorder,
              disabledForegroundColor: context.textMuted,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: _submitting
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppColors.white,
                    ),
                  )
                : const Text(
                    'Submit rating',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
          ),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: context.textMuted,
            minimumSize: const Size.fromHeight(44),
          ),
          child: const Text(
            'Skip for now',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _commentField() {
    final ink = brandInk(context);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );

    return TextField(
      controller: _comment,
      enabled: !_submitting,
      minLines: 2,
      maxLines: 4,
      maxLength: _maxComment,
      textCapitalization: TextCapitalization.sentences,
      cursorColor: ink,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: context.textPrimary,
      ),
      decoration: InputDecoration(
        hintText: 'Tell us more (optional)',
        hintStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: context.textMuted,
        ),
        counterStyle: TextStyle(fontSize: 11.5, color: context.textMuted),
        filled: true,
        fillColor: context.screenBackground,
        contentPadding: const EdgeInsets.all(14),
        border: border(context.screenBorder),
        enabledBorder: border(context.screenBorder),
        disabledBorder: border(context.screenBorder),
        focusedBorder: border(ink, 1.5),
      ),
    );
  }

  Widget _thanks() {
    return Padding(
      key: const ValueKey('thanks'),
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.6, end: 1),
            duration: const Duration(milliseconds: 420),
            curve: Curves.elasticOut,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: context.soft(AppColors.green, lightAlpha: .12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: AppColors.green,
                size: 42,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Thanks for your feedback!',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w900,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'It helps us keep every MyRide ride great.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          StarRatingBar(value: _stars, size: 22),
        ],
      ),
    );
  }
}

/// Five stars. Tappable when [onChanged] is set; a read-only display
/// otherwise.
class StarRatingBar extends StatelessWidget {
  final int value;
  final double size;
  final ValueChanged<int>? onChanged;

  const StarRatingBar({
    super.key,
    required this.value,
    this.size = 40,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final empty = context.textMuted.withValues(alpha: 0.55);

    return Semantics(
      label: value == 0 ? 'Not rated' : '$value out of 5 stars',
      excludeSemantics: onChanged == null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= 5; i++)
            _star(context, i, filled: i <= value, empty: empty),
        ],
      ),
    );
  }

  Widget _star(
    BuildContext context,
    int stars, {
    required bool filled,
    required Color empty,
  }) {
    final icon = AnimatedScale(
      scale: filled && onChanged != null ? 1.08 : 1,
      duration: const Duration(milliseconds: 150),
      child: Icon(
        filled ? Icons.star_rounded : Icons.star_outline_rounded,
        size: size,
        color: filled ? AppColors.amberBright : empty,
      ),
    );

    if (onChanged == null) return icon;

    return Semantics(
      button: true,
      label: '$stars ${stars == 1 ? 'star' : 'stars'}',
      excludeSemantics: true,
      child: InkResponse(
        onTap: () => onChanged!(stars),
        radius: size * 0.7,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.08),
          child: icon,
        ),
      ),
    );
  }
}

/// A quick-pick reason. Readable in both states — the old grey-on-grey chip
/// hid its own label.
class _TagChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _TagChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = brandInk(context);
    final foreground = selected ? ink : context.textPrimary;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? context.soft(ink, lightAlpha: .10, darkAlpha: .20)
            : context.screenSurface,
        clipBehavior: Clip.antiAlias,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? ink : context.screenBorder,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    selected ? Icons.check_rounded : Icons.add_rounded,
                    key: ValueKey(selected),
                    size: 16,
                    color: selected ? ink : context.textMuted,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
