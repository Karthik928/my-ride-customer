import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/ride_stop.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import 'help_support_screen.dart';
import 'ride_details_screen.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen>
    with AutomaticKeepAliveClientMixin {
  bool loading = false;
  List rides = [];

  // Semantic accent colors only — not theme-dependent
  static const _green = AppColors.green;
  static const _red = AppColors.error;
  static const _blue = AppColors.brandPrimary;

  /// Approx height reserved so list content never sits behind the floating
  /// nav bar rendered by MainNavigationScreen on top of this screen.
  static const double _floatingNavClearance = 110;

  @override
  bool get wantKeepAlive => true;

  Future<void> loadHistory() async {
    final token = await StorageService.getToken();
    // Reading the token is asynchronous, so the screen can be gone by the time
    // it comes back — every setState below is guarded for the same reason.
    if (!mounted || token == null || token.isEmpty) return;

    setState(() => loading = true);

    try {
      final res = await ApiService.rideHistory(token);
      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) {
        setState(() => loading = false);
        return;
      }

      setState(() {
        loading = false;
        rides = res["data"] is List ? res["data"] : [];
      });
    } catch (e) {
      // rideHistory throws on timeout, a dead connection or an unreadable
      // body. Unhandled, that left this screen on its spinner for good.
      debugPrint('Ride history load failed: $e');
      if (!mounted) return;
      setState(() => loading = false);
      _showMsg("Couldn't load your rides. Pull down to retry.");
    }
  }

  void _showMsg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void initState() {
    super.initState();
    loadHistory();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        centerTitle: true,
        automaticallyImplyLeading: false,
        title: const Text(
          "Ride History",
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.white,
          ),
        ),
        actions: [
          IconButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const HelpSupportScreen()),
            ),
            icon:
                const Icon(Icons.support_agent_rounded, color: AppColors.white),
            tooltip: 'Help & Support',
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: loading
                ? Center(
                    child: CircularProgressIndicator(
                      color: context.textPrimary,
                      strokeWidth: 2,
                    ),
                  )
                : rides.isEmpty
                    ? _buildEmptyState(context)
                    : RefreshIndicator(
                        onRefresh: loadHistory,
                        color: _blue,
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            4,
                            16,
                            16 +
                                _floatingNavClearance +
                                MediaQuery.of(context).padding.bottom,
                          ),
                          children: [
                            _buildSummaryCard(context),
                            const SizedBox(height: 20),
                            Text(
                              "Recent trips",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: context.textMuted,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ...rides.map((e) => _buildRideTile(context, e)),
                          ],
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  // ── Summary Card ───────────────────────────────────────────────────────────

  Widget _buildSummaryCard(BuildContext context) {
    final completed = rides
        .where((r) => r["status"]?.toString().toUpperCase() == "COMPLETED")
        .length;
    final cancelled = rides
        .where((r) => r["status"]?.toString().toUpperCase() == "CANCELLED")
        .length;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: AppColors.brandPrimaryGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _blue.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          // Total
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "TOTAL TRIPS",
                  style: TextStyle(
                    color: AppColors.white60,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "${rides.length}",
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
          // Divider
          Container(
            width: 1,
            height: 40,
            color: AppColors.white24,
            margin: const EdgeInsets.symmetric(horizontal: 16),
          ),
          // Completed
          _summaryPill(
            context,
            icon: Icons.check_circle_outline_rounded,
            label: "Done",
            count: completed,
            color: _green,
          ),
          const SizedBox(width: 10),
          // Cancelled
          _summaryPill(
            context,
            icon: Icons.cancel_outlined,
            label: "Cancelled",
            count: cancelled,
            color: _red,
          ),
        ],
      ),
    );
  }

  Widget _summaryPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required int count,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Icon(icon, color: AppColors.white, size: 16),
          const SizedBox(height: 4),
          Text(
            "$count",
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.white60,
              fontSize: 9,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ── Ride Tile ──────────────────────────────────────────────────────────────

  Widget _buildRideTile(BuildContext context, dynamic ride) {
    final status = ride["status"]?.toString() ?? "COMPLETED";
    final isCompleted = status.toUpperCase() == "COMPLETED";
    final rideId = ride["_id"]?.toString() ?? "";
    final amount = ride["finalFare"]?.toString() ?? "0";
    final distance = (double.tryParse(ride["distance"]?.toString() ?? "0") ?? 0)
        .toStringAsFixed(1);
    final duration = ride["duration"]?.toString() ?? "0";
    final paymentMethod = ride["paymentMethod"]?.toString() ?? "CASH";

    final pickup = ride["pickup"];
    final drop = ride["drop"];
    final pickupAddress =
        pickup?["address"]?.toString() ?? ride["city"]?.toString() ?? "—";
    final dropAddress =
        drop?["address"]?.toString() ?? ride["city"]?.toString() ?? "—";
    // Pickups after the first, drawn between pickup and drop. The first entry
    // of `pickupPoints` is the pickup itself.
    final morePickups = RideStop.listFrom(ride["pickupPoints"])
        .skip(1)
        .map((p) => p.address.isEmpty ? "—" : p.address)
        .toList();

    String formattedTime = "";
    String formattedDate = "";
    if (ride["createdAt"] != null) {
      try {
        final dt = DateTime.parse(ride["createdAt"].toString()).toLocal();
        final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
        final minute = dt.minute.toString().padLeft(2, '0');
        final period = dt.hour >= 12 ? 'PM' : 'AM';
        formattedTime = "$hour:$minute $period";

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final msgDay = DateTime(dt.year, dt.month, dt.day);
        if (msgDay == today) {
          formattedDate = "Today";
        } else if (today.difference(msgDay).inDays == 1) {
          formattedDate = "Yesterday";
        } else {
          const months = [
            'Jan',
            'Feb',
            'Mar',
            'Apr',
            'May',
            'Jun',
            'Jul',
            'Aug',
            'Sep',
            'Oct',
            'Nov',
            'Dec'
          ];
          formattedDate = "${months[dt.month - 1]} ${dt.day}";
        }
      } catch (_) {
        formattedTime = "—";
      }
    }

    final accent = isCompleted ? _green : _red;

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => RideDetailsScreen(rideId: rideId)),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.screenBorder),
          boxShadow: context.screenShadow,
        ),
        child: Column(
          children: [
            // ── Top: status strip ──────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.soft(accent),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(17)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: accent),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isCompleted ? "Completed" : "Cancelled",
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (formattedTime.isNotEmpty)
                    Text(
                      "$formattedDate · $formattedTime",
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
            ),

            // ── Middle: route ───────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Dot line
                    SizedBox(
                      width: 18,
                      child: Column(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: _green, width: 2),
                            ),
                          ),
                          Expanded(
                            child: Container(
                              width: 1.5,
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              color: context.screenBorder,
                            ),
                          ),
                          for (var i = 0; i < morePickups.length; i++) ...[
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: _green, width: 2),
                              ),
                            ),
                            Expanded(
                              child: Container(
                                width: 1.5,
                                margin: const EdgeInsets.symmetric(vertical: 3),
                                color: context.screenBorder,
                              ),
                            ),
                          ],
                          Icon(Icons.location_on_rounded,
                              color: _red, size: 14),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Addresses
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pickupAddress,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 10),
                          for (final address in morePickups) ...[
                            Text(
                              address,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: context.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 10),
                          ],
                          Text(
                            dropAddress,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    // Fare
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          "₹$amount",
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: context.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // ── Bottom: meta row ────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.screenBorder)),
              ),
              child: Row(
                children: [
                  _metaChip(context, Icons.route_rounded, "$distance km"),
                  const SizedBox(width: 12),
                  _metaChip(context, Icons.timer_outlined,
                      "${duration.split('.')[0]} min"),
                  const SizedBox(width: 12),
                  _metaChip(context, Icons.payments_outlined, paymentMethod),
                  const Spacer(),
                  Text(
                    "View details",
                    style: TextStyle(
                      color: _blue,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: _blue, size: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metaChip(BuildContext context, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: _blue, size: 13),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: context.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ── Empty State ────────────────────────────────────────────────────────────

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: context.screenSurface,
              shape: BoxShape.circle,
              border: Border.all(color: context.screenBorder),
            ),
            child:
                Icon(Icons.history_rounded, size: 40, color: context.textMuted),
          ),
          const SizedBox(height: 16),
          Text(
            "No rides yet",
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "Your ride history will appear here",
            style: TextStyle(
              color: context.textMuted,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
