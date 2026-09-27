import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api_exception.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/cancel_reason.dart';
import '../models/ride_status.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import 'trip_widgets.dart';

/// Asks the rider why, then cancels the ride.
///
/// Resolves to true only once the backend has confirmed the cancellation —
/// false when the rider kept the ride, and never true for a request that was
/// refused or never got an answer. What follows a cancel (leaving the screen,
/// showing the ride as cancelled) is the caller's; the request, its spinner
/// and its errors all live here, so a failed attempt keeps the rider's choice
/// and trying again is one tap.
///
/// [status] is the ride's status as the caller last saw it, and picks which
/// reasons are offered — see [CancelReason.forStatus].
///
/// One sheet for every place a ride can be cancelled from, so they cannot
/// drift.
///
/// Drag-to-dismiss is off: a drag closes the sheet with a plain pop, straight
/// past the [PopScope] that holds it open while the request is in flight, and
/// a ride cancelled behind a closed sheet leaves the screen believing it is
/// still live. Back and taps outside still close it whenever nothing is.
Future<bool> showCancelRideSheet(
  BuildContext context, {
  required String rideId,
  required RideStatus status,
}) async {
  final cancelled = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AppColors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    builder: (_) => _CancelRideSheet(rideId: rideId, status: status),
  );
  return cancelled ?? false;
}

class _CancelRideSheet extends StatefulWidget {
  final String rideId;
  final RideStatus status;

  const _CancelRideSheet({required this.rideId, required this.status});

  @override
  State<_CancelRideSheet> createState() => _CancelRideSheetState();
}

class _CancelRideSheetState extends State<_CancelRideSheet> {
  static const _maxOther = 200;

  late final bool _beforeDriver = CancelReason.isBeforeDriver(widget.status);
  late final List<CancelReason> _reasons =
      CancelReason.forStatus(widget.status);

  CancelReason? _selected;
  final _otherText = TextEditingController();
  final _otherFocus = FocusNode();

  bool _submitting = false;

  /// Said in the sheet: a snackbar would open underneath it.
  String? _error;

  /// A reason is picked, and "Other" has something written in it.
  bool get _complete {
    final reason = _selected;
    if (reason == null) return false;
    return reason != CancelReason.other || _otherText.text.trim().isNotEmpty;
  }

  @override
  void dispose() {
    _otherText.dispose();
    _otherFocus.dispose();
    super.dispose();
  }

  void _select(CancelReason reason) {
    if (reason == _selected) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selected = reason;
      _error = null;
    });
    // Picking "Other" means there is something to type.
    if (reason == CancelReason.other) {
      _otherFocus.requestFocus();
    } else {
      _otherFocus.unfocus();
    }
  }

  Future<void> _submit() async {
    final reason = _selected;
    if (reason == null || !_complete || _submitting) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _submitting = true;
      _error = null;
    });

    String? error;
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        error = 'Please log in again to cancel this ride.';
      } else if (widget.rideId.isEmpty) {
        error = "This ride can't be cancelled right now.";
      } else {
        final res = await ApiService.cancelRide(
          token: token,
          rideId: widget.rideId,
          reason: reason.toWire(otherText: _otherText.text),
        );

        // An empty body is how the shared handler reports that it swallowed
        // an expired session and started the logout — nothing to say here
        // that the session dialog isn't already saying.
        if (res.isEmpty) {
          if (mounted) Navigator.pop(context, false);
          return;
        }

        // A refusal ("driver already arrived") comes back without throwing.
        // Only a confirmed cancellation may close this as cancelled — anything
        // else would tell the rider a still-live ride was called off.
        if (!ApiService.ok(res)) {
          final message = res['message']?.toString().trim() ?? '';
          error = message.isEmpty
              ? "Couldn't cancel the ride. Please try again."
              : message;
        }
      }
    } on NoInternetException {
      error = "You're offline. Check your connection and try again.";
    } on RequestTimeoutException {
      error = 'The connection is slow. Please try again.';
    } catch (e) {
      debugPrint('Ride cancel failed: $e');
      error = "Couldn't cancel the ride. Please try again.";
    }

    if (!mounted) return;
    if (error != null) {
      setState(() {
        _submitting = false;
        _error = error;
      });
      return;
    }

    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);

    return PopScope(
      // Back and a tap outside wait for the request: closing now would hide
      // whether the ride was cancelled or not.
      canPop: !_submitting,
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            // Clear of the keyboard when "Other" is being typed, and of the
            // system navigation bar when it isn't.
            media.viewInsets.bottom + media.padding.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              const SizedBox(height: 18),
              for (final reason in _reasons) ...[
                _ReasonTile(
                  label: reason.label,
                  selected: reason == _selected,
                  onTap: _submitting ? null : () => _select(reason),
                ),
                const SizedBox(height: 8),
              ],
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _selected == CancelReason.other
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _otherField(),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 8),
              _notice(),
              if (_error != null) ...[
                const SizedBox(height: 14),
                _errorRow(_error!),
              ],
              const SizedBox(height: 18),
              _actions(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: context.soft(AppColors.error, lightAlpha: .10),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.cancel_rounded,
            color: AppColors.error,
            size: 23,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Why are you cancelling?',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _beforeDriver
                    ? "We're still looking for a driver nearby."
                    : 'Your driver has already accepted this ride.',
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
    );
  }

  Widget _otherField() {
    final ink = brandInk(context);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );

    return TextField(
      controller: _otherText,
      focusNode: _otherFocus,
      enabled: !_submitting,
      minLines: 2,
      maxLines: 4,
      maxLength: _maxOther,
      textCapitalization: TextCapitalization.sentences,
      cursorColor: ink,
      // The confirm button follows whether there is anything written.
      onChanged: (_) => setState(() {}),
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: context.textPrimary,
      ),
      decoration: InputDecoration(
        hintText: 'Tell us why you are cancelling',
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

  /// The same caution each screen showed before the reasons were asked for.
  Widget _notice() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.soft(AppColors.amber, lightAlpha: .10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.amber.withValues(alpha: .25)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 15,
            color: AppColors.amber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _beforeDriver
                  ? 'Frequent cancellations may affect your account'
                  : 'Cancellation charges may apply',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.amber,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorRow(String message) {
    return Row(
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
            message,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.error,
            ),
          ),
        ),
      ],
    );
  }

  Widget _actions() {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 52,
            child: OutlinedButton(
              onPressed: _submitting ? null : () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: context.textPrimary,
                side: BorderSide(color: context.screenBorder, width: 1.5),
                shape: shape,
              ),
              child: Text(
                _beforeDriver ? 'Keep waiting' : 'Keep ride',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _complete && !_submitting ? _submit : null,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: AppColors.white,
                // Stays red while the request is out, so the spinner reads as
                // "cancelling" rather than as a button that switched off.
                disabledBackgroundColor:
                    _submitting ? AppColors.error : context.screenBorder,
                disabledForegroundColor: context.textMuted,
                shape: shape,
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
                      'Cancel ride',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One reason, picked like a radio button.
class _ReasonTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _ReasonTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = brandInk(context);

    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected
            ? context.soft(ink, lightAlpha: .08, darkAlpha: .20)
            : context.screenSurfaceAlt,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? ink : context.screenBorder,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: selected ? ink : AppColors.transparent,
                    shape: BoxShape.circle,
                    border: selected
                        ? null
                        : Border.all(color: context.screenBorder, width: 2),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: context.screenSurface,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
