import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/support_ticket_model.dart';
import '../services/storage_service.dart';
import '../services/support_service.dart';
import '../widgets/support_state_views.dart';
import 'create_support_ticket_screen.dart';
import 'support_ticket_detail_screen.dart';

/// Every support ticket the rider has raised, newest first.
///
/// Reached from Help & Support. Pages through the list endpoint as the rider
/// scrolls, and copes with a backend that answers without a `pagination`
/// object by treating what came back as the only page.
class SupportTicketsScreen extends StatefulWidget {
  const SupportTicketsScreen({super.key});

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  static const _pageSize = 10;

  final _scrollController = ScrollController();

  final List<SupportTicket> _tickets = [];

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 1;

  /// Null for "All". Otherwise one of [SupportTicketStatus].
  String? _statusFilter;

  SupportError? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  Future<String?> _token() async {
    final token = await StorageService.getToken();
    return (token == null || token.isEmpty) ? null : token;
  }

  /// First page, or a pull-to-refresh. [silent] keeps the existing list on
  /// screen while refreshing instead of flashing the spinner.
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
          message: "Please log in again to see your support tickets.",
          icon: Icons.lock_outline_rounded,
        );
      });
      return;
    }

    try {
      final page = await SupportService.getTickets(
        token: token,
        page: 1,
        limit: _pageSize,
        statusFilter: _statusFilter,
      );

      if (!mounted) return;

      setState(() {
        _tickets
          ..clear()
          ..addAll(page.tickets);
        _page = 1;
        _hasMore = page.hasMore;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;

      // A 404 here is the backend saying there is nothing to list — for a
      // rider who has never raised a ticket that is an empty inbox, not a
      // failure, so it gets the empty state and its create action.
      final notFound = e is SupportException && e.isNotFound;

      setState(() {
        _loading = false;
        if (notFound) {
          _tickets.clear();
          _page = 1;
          _hasMore = false;
          _error = null;
        } else {
          _error = SupportError.from(e);
        }
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;

    final token = await _token();
    if (token == null) return;

    setState(() => _loadingMore = true);

    try {
      final next = _page + 1;

      final page = await SupportService.getTickets(
        token: token,
        page: next,
        limit: _pageSize,
        statusFilter: _statusFilter,
      );

      if (!mounted) return;

      setState(() {
        // Guard against a backend that ignores `page` and replays page one.
        final seen = _tickets.map((t) => t.ticketId).toSet();
        _tickets.addAll(
          page.tickets.where((t) => !seen.contains(t.ticketId)),
        );
        _page = next;
        _hasMore = page.hasMore && page.tickets.isNotEmpty;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        // A failed page-two must not wipe the tickets already on screen.
        _hasMore = false;
      });
      // A 404 past the last page just means there was nothing more to fetch.
      final notFound = e is SupportException && e.isNotFound;
      if (!notFound && !SupportError.isSessionExpired(e)) {
        _showMessage(SupportError.from(e).message);
      }
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openCreate() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateSupportTicketScreen()),
    );

    // The create screen hands control to the detail screen, so by the time it
    // pops there may be a new ticket and a new reply to pick up.
    if (created == true && mounted) await _load(silent: true);
  }

  Future<void> _openTicket(SupportTicket ticket) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupportTicketDetailScreen(ticketId: ticket.ticketId),
      ),
    );

    if (mounted) await _load(silent: true);
  }

  void _applyFilter(String? status) {
    if (_statusFilter == status) return;
    setState(() => _statusFilter = status);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: AppColors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        title: const Text(
          "My Support Tickets",
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: AppColors.white,
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreate,
        backgroundColor: AppColors.brandPrimary,
        foregroundColor: AppColors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          "New ticket",
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          _filterBar(context),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (_error != null) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.brandPrimary,
        child: SupportErrorView(error: _error!, onRetry: _load),
      );
    }

    if (_tickets.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.brandPrimary,
        child: SupportEmptyView(
          icon: Icons.confirmation_number_outlined,
          title: _statusFilter == null
              ? "No support tickets yet"
              : "No ${SupportTicketStatus.label(_statusFilter!).toLowerCase()} tickets",
          message: _statusFilter == null
              ? "When you raise an issue with a ride, a payment or your "
                  "account, you'll be able to follow it here."
              : "Try a different filter, or raise a new ticket and we'll "
                  "take a look.",
          actionLabel: "Create Support Ticket",
          onAction: _openCreate,
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      color: AppColors.brandPrimary,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        itemCount: _tickets.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _tickets.length) return _loadMoreFooter(context);
          return _ticketTile(context, _tickets[index]);
        },
      ),
    );
  }

  // ── Filters ────────────────────────────────────────────────────────────────

  Widget _filterBar(BuildContext context) {
    final filters = <MapEntry<String?, String>>[
      const MapEntry(null, "All"),
      ...SupportTicketStatus.all.map(
        (s) => MapEntry<String?, String>(s, SupportTicketStatus.label(s)),
      ),
    ];

    return Container(
      color: context.screenSurface,
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: filters.map((filter) {
            final selected = _statusFilter == filter.key;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () => _applyFilter(filter.key),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.brandPrimary
                        : context.screenSurfaceAlt,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: selected
                          ? AppColors.brandPrimary
                          : context.screenBorder,
                    ),
                  ),
                  child: Text(
                    filter.value,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.white : context.textSecondary,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  // ── Tiles ──────────────────────────────────────────────────────────────────

  Widget _loadMoreFooter(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: _loadingMore
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton(
                onPressed: _loadMore,
                child: const Text(
                  "Load more",
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.brandPrimary,
                  ),
                ),
              ),
      ),
    );
  }

  /// One flat card rather than three stacked bands. The old tile gave the
  /// reference, the subject and the meta a padded strip each — two of them
  /// tinted or ruled — which cost about 45px of chrome per row and left a gap
  /// wherever a short value sat next to a right-aligned one. Everything now
  /// shares a single padding, and the meta line runs left to right with no
  /// [Spacer] holding the two ends apart.
  Widget _ticketTile(BuildContext context, SupportTicket ticket) {
    final hasCategory = ticket.categoryLabel.trim().isNotEmpty;
    final hasPriority = ticket.priority.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Material(
        color: AppColors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openTicket(ticket),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Reference and status — the two things that identify the row.
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ticket.ticketId.isEmpty
                            ? "Support ticket"
                            : ticket.ticketId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: context.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SupportStatusBadge(status: ticket.status, compact: true),
                  ],
                ),
                const SizedBox(height: 6),

                // The subject carries the row — everything else supports it.
                Text(
                  ticket.subject.isEmpty ? "—" : ticket.subject,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),

                // One line of preview. The full text is a tap away, so a
                // second line only added height to every card in the list.
                if (ticket.description.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    ticket.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: context.textMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 10),

                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          if (hasCategory)
                            Flexible(
                              child: _metaChip(
                                context,
                                Icons.sell_outlined,
                                ticket.categoryLabel,
                              ),
                            ),
                          if (hasCategory && hasPriority) _metaDot(context),
                          if (hasPriority)
                            SupportPriorityChip(priority: ticket.priority),
                          if (hasCategory || hasPriority) _metaDot(context),
                          Flexible(
                            child: Text(
                              _formatUpdated(ticket.lastActivityAt),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: context.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: context.textMuted,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Separator between meta values, so they read as one line instead of three
  /// islands pushed apart by empty space.
  Widget _metaDot(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          "·",
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: context.textMuted,
          ),
        ),
      );

  Widget _metaChip(BuildContext context, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: AppColors.brandPrimary, size: 13),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  /// "Updated Today", "Updated Yesterday", else "Updated 16 Sep".
  static String _formatUpdated(DateTime? date) {
    if (date == null) return "—";

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);

    if (day == today) return "Updated ${DateFormat('h:mm a').format(date)}";
    if (today.difference(day).inDays == 1) return "Updated yesterday";
    return "Updated ${DateFormat('d MMM').format(date)}";
  }
}
