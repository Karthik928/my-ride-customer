import 'package:flutter/material.dart';

import '../core/api_exception.dart';
import '../core/app_colors.dart';
import '../core/network_status.dart';
import '../core/screen_theme.dart';
import '../models/support_ticket_model.dart';
import '../services/support_service.dart';

/// Turns anything thrown by [SupportService] into something a rider can read.
///
/// Raw errors never reach this — an unrecognised exception falls back to the
/// same generic wording the rest of the app uses.
class SupportError {
  final String title;
  final String message;
  final IconData icon;

  const SupportError({
    required this.title,
    required this.message,
    required this.icon,
  });

  factory SupportError.from(Object error) {
    if (error is SupportException) {
      return SupportError(
        title: "Couldn't complete that",
        message: error.message,
        icon: Icons.info_outline_rounded,
      );
    }

    if (error is ApiException) {
      switch (error.status) {
        case NetworkStatus.offline:
          return const SupportError(
            title: "You're offline",
            message: "Check your internet connection and try again.",
            icon: Icons.wifi_off_rounded,
          );
        case NetworkStatus.timeout:
          return const SupportError(
            title: "That took too long",
            message: "The connection timed out. Please try again.",
            icon: Icons.schedule_rounded,
          );
        case NetworkStatus.serverError:
          return const SupportError(
            title: "Something went wrong",
            message:
                "We couldn't reach support just now. Please try again shortly.",
            icon: Icons.cloud_off_rounded,
          );
        case NetworkStatus.unauthorized:
        case NetworkStatus.online:
          return const SupportError(
            title: "Session expired",
            message: "Please log in again to continue.",
            icon: Icons.lock_clock_rounded,
          );
      }
    }

    return const SupportError(
      title: "Something went wrong",
      message: "Please try again in a moment.",
      icon: Icons.error_outline_rounded,
    );
  }

  /// An expired session is already being handled by the shared logout flow, so
  /// screens stay quiet rather than painting an error behind the dialog.
  static bool isSessionExpired(Object error) =>
      error is ApiException && error.status == NetworkStatus.unauthorized;
}

/// Centres a whole-screen state in the space it is given, while staying
/// scrollable so the pull-to-refresh above it still works — and so the content
/// scrolls rather than overflows on a short screen or with the keyboard up.
class _CenteredStateBody extends StatelessWidget {
  final List<Widget> children;

  const _CenteredStateBody({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Fills the viewport so Center has room to actually centre in, minus
        // the padding this scroll view already added. An unbounded parent
        // leaves nothing to centre against, so it just wraps its content.
        final available = constraints.maxHeight.isFinite
            ? (constraints.maxHeight - 48).clamp(0.0, double.infinity)
            : 0.0;

        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: available),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Full-screen failure with a retry, used while a screen has nothing to show.
class SupportErrorView extends StatelessWidget {
  final SupportError error;
  final VoidCallback onRetry;

  const SupportErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return _CenteredStateBody(
      children: [
        Icon(error.icon, size: 46, color: context.textMuted),
        const SizedBox(height: 14),
        Text(
          error.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          error.message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: context.textMuted,
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: SizedBox(
            height: 46,
            child: ElevatedButton.icon(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                foregroundColor: AppColors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text(
                "Try again",
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Nothing here yet", with the action that fills it.
class SupportEmptyView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const SupportEmptyView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return _CenteredStateBody(
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: context.screenSurface,
              shape: BoxShape.circle,
              border: Border.all(color: context.screenBorder),
            ),
            child: Icon(icon, size: 38, color: context.textMuted),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: context.textMuted,
          ),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 22),
          Center(
            child: SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                onPressed: onAction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.brandPrimary,
                  foregroundColor: AppColors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 19),
                label: Text(
                  actionLabel!,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The coloured status pill shown on every ticket.
class SupportStatusBadge extends StatelessWidget {
  final String status;
  final bool compact;

  const SupportStatusBadge({
    super.key,
    required this.status,
    this.compact = false,
  });

  /// Semantic accents only — these read the same in both themes.
  static Color colorFor(String status) {
    switch (status.toUpperCase()) {
      case SupportTicketStatus.open:
        return AppColors.brandBlueDark;
      case SupportTicketStatus.inProgress:
        return AppColors.amber;
      case SupportTicketStatus.resolved:
        return AppColors.green;
      case SupportTicketStatus.closed:
        return AppColors.slate;
      default:
        return AppColors.slate;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = colorFor(status);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: context.soft(color),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 6),
          Text(
            SupportTicketStatus.label(status),
            style: TextStyle(
              color: color,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Priority chip. Renders nothing for a ticket with no priority set.
class SupportPriorityChip extends StatelessWidget {
  final String priority;

  const SupportPriorityChip({super.key, required this.priority});

  static Color colorFor(String priority) {
    switch (priority.toUpperCase()) {
      case SupportTicketPriority.urgent:
        return AppColors.redBright;
      case SupportTicketPriority.high:
        return AppColors.routeOrange;
      case SupportTicketPriority.medium:
        return AppColors.amber;
      case SupportTicketPriority.low:
        return AppColors.green;
      default:
        return AppColors.slate;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (priority.trim().isEmpty) return const SizedBox.shrink();

    final color = colorFor(priority);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.flag_rounded, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          SupportTicketPriority.label(priority),
          style: TextStyle(
            color: context.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
