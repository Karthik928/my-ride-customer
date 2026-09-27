import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/support_ticket_model.dart';
import '../services/storage_service.dart';
import '../services/support_service.dart';
import '../widgets/support_state_views.dart';
import 'ride_details_screen.dart';

/// One support ticket and its conversation.
///
/// [ticketId] is the human reference ("SUP-ABC123") — the one every support
/// endpoint is addressed by, not the Mongo `_id`.
class SupportTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const SupportTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<SupportTicketDetailScreen> createState() =>
      _SupportTicketDetailScreenState();
}

class _SupportTicketDetailScreenState extends State<SupportTicketDetailScreen> {
  final _scrollController = ScrollController();
  final _messageController = TextEditingController();
  final _messageFocus = FocusNode();

  SupportTicket? _ticket;
  bool _loading = true;
  bool _sending = false;
  SupportError? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _messageController.dispose();
    _messageFocus.dispose();
    super.dispose();
  }

  Future<String?> _token() async {
    final token = await StorageService.getToken();
    return (token == null || token.isEmpty) ? null : token;
  }

  /// [silent] refreshes under the rider — used after sending a reply, where
  /// swapping the thread for a spinner would be jarring.
  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    final token = await _token();
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = const SupportError(
          title: "You're signed out",
          message: "Please log in again to view your support tickets.",
          icon: Icons.lock_outline_rounded,
        );
      });
      return;
    }

    try {
      final ticket = await SupportService.getTicket(
        token: token,
        ticketId: widget.ticketId,
      );

      if (!mounted) return;

      setState(() {
        _ticket = ticket;
        _loading = false;
        _error = null;
      });

      _scrollToLatest();
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;
      setState(() {
        _loading = false;
        // A failed silent refresh keeps the thread that is already on screen.
        if (!silent || _ticket == null) _error = SupportError.from(e);
      });
      if (silent && _ticket != null) {
        _showMessage(SupportError.from(e).message);
      }
    }
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _send() async {
    // Blocks a second tap while the first reply is still in flight.
    if (_sending) return;

    final message = _messageController.text.trim();

    // Whitespace alone is not a message.
    if (message.isEmpty) return;

    final ticket = _ticket;
    if (ticket == null || ticket.isClosed) return;

    final token = await _token();
    if (token == null) {
      if (!mounted) return;
      _showMessage("Please log in again to reply");
      return;
    }

    setState(() => _sending = true);

    try {
      await SupportService.addMessage(
        token: token,
        ticketId: ticket.ticketId,
        message: message,
      );

      if (!mounted) return;

      _messageController.clear();
      setState(() => _sending = false);

      // The add-message response does not carry the updated thread, so the
      // ticket is re-read rather than patched locally.
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      if (SupportError.isSessionExpired(e)) return;
      _showMessage(SupportError.from(e).message);
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final ticket = _ticket;

    return Scaffold(
      backgroundColor: context.screenBackground,
      // Lets the composer ride above the keyboard instead of being covered.
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: AppColors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        title: Text(
          widget.ticketId.isEmpty ? "Support Ticket" : widget.ticketId,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            color: AppColors.white,
          ),
        ),
        actions: [
          IconButton(
            tooltip: "Refresh",
            onPressed: _loading ? null : () => _load(silent: _ticket != null),
            icon: const Icon(Icons.refresh_rounded, color: AppColors.white),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : _error != null
                ? SupportErrorView(error: _error!, onRetry: _load)
                : ticket == null
                    ? SupportEmptyView(
                        icon: Icons.inbox_rounded,
                        title: "Ticket unavailable",
                        message:
                            "We couldn't load this ticket. Please try again.",
                        actionLabel: "Reload",
                        onAction: _load,
                      )
                    : Column(
                        children: [
                          Expanded(child: _thread(context, ticket)),
                          _composer(context, ticket),
                        ],
                      ),
      ),
    );
  }

  // ── Thread ─────────────────────────────────────────────────────────────────

  Widget _thread(BuildContext context, SupportTicket ticket) {
    final messages = ticket.chronologicalMessages;

    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      color: AppColors.brandPrimary,
      child: ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        children: [
          _summaryCard(context, ticket),
          if (ticket.resolution.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            _resolutionCard(context, ticket),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Text(
                "CONVERSATION",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: context.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Divider(height: 1, color: context.screenBorder),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (messages.isEmpty)
            _noMessagesYet(context)
          else
            ...messages.map((m) => _messageBubble(context, m)),
        ],
      ),
    );
  }

  Widget _noMessagesYet(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.screenBorder),
      ),
      child: Column(
        children: [
          Icon(
            Icons.mark_chat_unread_outlined,
            size: 28,
            color: context.textMuted,
          ),
          const SizedBox(height: 10),
          Text(
            "No replies yet",
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            "Our support team will respond here. You can add more details "
            "any time below.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: context.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageBubble(BuildContext context, SupportTicketMessage message) {
    final mine = message.isFromCustomer;

    final bubbleColor = mine ? AppColors.brandPrimary : context.screenSurface;
    final textColor = mine ? AppColors.white : context.textPrimary;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment:
                mine ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (!mine) ...[
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: context.soft(AppColors.brandAccent),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.support_agent_rounded,
                    size: 13,
                    color: AppColors.brandAccentDark,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                message.displayName,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: context.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(mine ? 16 : 4),
                bottomRight: Radius.circular(mine ? 4 : 16),
              ),
              border: mine ? null : Border.all(color: context.screenBorder),
            ),
            child: Text(
              message.message,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: textColor,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _formatMessageTime(message.createdAt),
            style: TextStyle(fontSize: 10.5, color: context.textMuted),
          ),
        ],
      ),
    );
  }

  // ── Summary ────────────────────────────────────────────────────────────────

  Widget _summaryCard(BuildContext context, SupportTicket ticket) {
    return Container(
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            color: context.screenSurfaceAlt,
            child: Row(
              children: [
                SupportStatusBadge(status: ticket.status),
                const Spacer(),
                SupportPriorityChip(priority: ticket.priority),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ticket.subject.isEmpty ? "Support request" : ticket.subject,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                    color: context.textPrimary,
                  ),
                ),
                if (ticket.description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    ticket.description,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: context.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _detailRow(
                  context,
                  Icons.sell_outlined,
                  "Category",
                  ticket.categoryLabel,
                ),
                _detailRow(
                  context,
                  Icons.confirmation_number_outlined,
                  "Ticket ID",
                  ticket.ticketId.isEmpty ? "—" : ticket.ticketId,
                ),
                _detailRow(
                  context,
                  Icons.event_outlined,
                  "Raised on",
                  _formatFullDate(ticket.createdAt),
                ),
                if (ticket.hasRide) _rideRow(context, ticket.rideId),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _resolutionCard(BuildContext context, SupportTicket ticket) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.soft(AppColors.green),
        borderRadius: BorderRadius.circular(16),
        border:
            Border.all(color: context.soft(AppColors.green, lightAlpha: .3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.task_alt_rounded,
                size: 16,
                color: AppColors.green,
              ),
              const SizedBox(width: 6),
              Text(
                "Resolution",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            ticket.resolution,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: context.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: context.textMuted),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: context.textMuted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rideRow(BuildContext context, String rideId) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => RideDetailsScreen(rideId: rideId)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(
                Icons.directions_car_filled_outlined,
                size: 15,
                color: context.textMuted,
              ),
              const SizedBox(width: 10),
              Text(
                "Related ride",
                style: TextStyle(fontSize: 12.5, color: context.textMuted),
              ),
              const Spacer(),
              const Text(
                "View ride",
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.brandPrimary,
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.brandPrimary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Composer ───────────────────────────────────────────────────────────────

  Widget _composer(BuildContext context, SupportTicket ticket) {
    if (ticket.isClosed) return _closedNotice(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: context.screenSurface,
        border: Border(top: BorderSide(color: context.screenBorder)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _messageController,
              focusNode: _messageFocus,
              enabled: !_sending,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              // Keeps the send button's enabled state in step with the field.
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 14.5, color: context.textPrimary),
              decoration: InputDecoration(
                hintText: "Write a reply…",
                hintStyle: TextStyle(color: context.textMuted, fontSize: 14),
                counterText: '',
                filled: true,
                fillColor: context.screenSurfaceAlt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide(color: context.screenBorder),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(22)),
                  borderSide:
                      BorderSide(color: AppColors.brandPrimary, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _sendButton(context),
        ],
      ),
    );
  }

  Widget _sendButton(BuildContext context) {
    // Empty or whitespace-only text can never be sent, and the button is dead
    // while a reply is in flight.
    final canSend = !_sending && _messageController.text.trim().isNotEmpty;

    return SizedBox(
      width: 46,
      height: 46,
      child: Material(
        color: canSend
            ? AppColors.brandPrimary
            : AppColors.brandPrimary.withValues(alpha: 0.4),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: canSend ? _send : null,
          child: Center(
            child: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.white,
                    ),
                  )
                : const Icon(
                    Icons.send_rounded,
                    size: 19,
                    color: AppColors.white,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _closedNotice(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: context.screenSurface,
        border: Border(top: BorderSide(color: context.screenBorder)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: context.soft(AppColors.slate),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.lock_outline_rounded,
              size: 17,
              color: context.textMuted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "This ticket is closed",
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  "Replies are turned off. Raise a new ticket if you still "
                  "need help.",
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Formatting ─────────────────────────────────────────────────────────────

  static String _formatFullDate(DateTime? date) {
    if (date == null) return "—";
    return DateFormat('d MMM yyyy, h:mm a').format(date);
  }

  /// "10:04 AM" for today, "Yesterday, 10:04 AM", else "16 Sep, 10:04 AM".
  static String _formatMessageTime(DateTime? date) {
    if (date == null) return "";

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final time = DateFormat('h:mm a').format(date);

    if (day == today) return time;
    if (today.difference(day).inDays == 1) return "Yesterday, $time";
    return "${DateFormat('d MMM').format(date)}, $time";
  }
}
