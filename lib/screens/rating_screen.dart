import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/rating_modal.dart';

class RatingScreen extends StatefulWidget {
  const RatingScreen({super.key});

  @override
  State<RatingScreen> createState() => _RatingScreenState();
}

class _RatingScreenState extends State<RatingScreen> {
  bool _loading = false;
  List<Map> _ratings = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ── fetch ─────────────────────────────────────────────────
  Future<void> _load() async {
    final token = await StorageService.getToken();
    if (!mounted || token == null || token.isEmpty) return;

    setState(() => _loading = true);

    try {
      final res = await ApiService.myRatings(token);

      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) {
        setState(() => _loading = false);
        return;
      }

      final raw = res["data"];
      setState(() {
        _loading = false;
        // whereType before the cast: an entry that is not a map would other-
        // wise throw here, out of reach of the catch below, on a body this
        // screen has no other reason to reject.
        _ratings = raw is List
            ? raw
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [];
      });
    } catch (e) {
      // myRatings throws on timeout, a dead connection or an unreadable body.
      // Unhandled, that left this screen on its spinner for good.
      debugPrint('Ratings load failed: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg("Couldn't load your ratings. Please try again.");
    }
  }

  void _showMsg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ── open post-rating modal ────────────────────────────────
  Future<void> _openRatingModal({
    required String rideId,
    required String driverName,
  }) async {
    // The sheet says thank you itself; all that is left is the refresh.
    final stars = await showRatingSheet(
      context,
      rideId: rideId,
      driverName: driverName,
    );
    if (stars != null && mounted) _load();
  }

  // ── build ─────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: context.screenSurface,
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
        ),
        title: const Text(
          "My Ratings",
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: context.screenBorder),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _ratings.isEmpty
              ? _EmptyState(
                  onRate: () =>
                      _openRatingModal(rideId: '', driverName: 'Driver'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _SummaryCard(ratings: _ratings),
                      const SizedBox(height: 14),
                      ..._ratings.map(
                        (r) => _RatingTile(
                          data: r,
                          onRate: () => _openRatingModal(
                            rideId:
                                (r["rideId"] as Map?)?["_id"]?.toString() ?? "",
                            driverName: "Driver",
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// SUMMARY CARD
// ══════════════════════════════════════════════════════════════

class _SummaryCard extends StatelessWidget {
  final List<Map> ratings;
  const _SummaryCard({required this.ratings});

  @override
  Widget build(BuildContext context) {
    final avg =
        ratings.fold<double>(0, (s, r) => s + (r["rating"] as num).toDouble()) /
            ratings.length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.blueDeep, AppColors.brandBlue],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.blueDeep.withValues(alpha: .25),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          // avg number
          Text(
            avg.toStringAsFixed(1),
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w900,
              color: AppColors.white,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // star row
                Row(
                  children: List.generate(
                      5,
                      (i) => Icon(
                            i < avg.round()
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: AppColors.white,
                            size: 18,
                          )),
                ),
                const SizedBox(height: 6),
                Text(
                  "${ratings.length} rating${ratings.length == 1 ? '' : 's'} given",
                  style: TextStyle(
                      color: AppColors.white.withValues(alpha: .7),
                      fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// SINGLE RATING TILE
// ══════════════════════════════════════════════════════════════

class _RatingTile extends StatelessWidget {
  final Map data;
  final VoidCallback onRate;
  const _RatingTile({required this.data, required this.onRate});

  @override
  Widget build(BuildContext context) {
    final int stars = (data["rating"] as num?)?.toInt() ?? 0;
    final String review = data["review"]?.toString() ?? "";
    final rideObj = data["rideId"] is Map ? data["rideId"] as Map : null;
    final String fare = rideObj?["finalFare"]?.toString() ?? "—";
    final String rideId = rideObj?["_id"]?.toString() ?? "";

    // ── parse date ────────────────────────────────────────
    String formattedDate = "";
    if (data["createdAt"] != null) {
      try {
        final dt = DateTime.parse(data["createdAt"].toString()).toLocal();
        formattedDate = "${dt.day.toString().padLeft(2, '0')}/"
            "${dt.month.toString().padLeft(2, '0')}/"
            "${dt.year}";
      } catch (e) {
        debugPrint('Could not parse rating date: $e');
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── top row: stars + fare + date ─────────────────
          Row(
            children: [
              // Stars
              Row(
                children: List.generate(
                    5,
                    (i) => Icon(
                          i < stars
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: AppColors.amberBright,
                          size: 18,
                        )),
              ),
              const Spacer(),
              // Fare
              Text(
                "₹$fare",
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (formattedDate.isNotEmpty) ...[
                Text(
                  "  ·  $formattedDate",
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondary,
                  ),
                ),
              ],
            ],
          ),

          // ── review text ───────────────────────────────────
          if (review.isNotEmpty) ...[
            Divider(height: 18, color: context.screenBorder),
            Row(
              children: [
                const Icon(Icons.format_quote_rounded,
                    size: 16, color: AppColors.brandBlue),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    review,
                    style: TextStyle(
                      fontSize: 13,
                      color: context.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],

          // ── ride ID footer ────────────────────────────────
          if (rideId.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: context.screenBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.screenBorder),
              ),
              child: Text(
                "Ride · ...${rideId.length > 6 ? rideId.substring(rideId.length - 6) : rideId}",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: context.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// EMPTY STATE
// ══════════════════════════════════════════════════════════════

class _EmptyState extends StatelessWidget {
  final VoidCallback onRate;
  const _EmptyState({required this.onRate});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                color: AppColors.amberBright.withValues(alpha: .10),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.star_outline_rounded,
                  size: 48, color: AppColors.amberBright),
            ),
            const SizedBox(height: 20),
            const Text(
              "No Ratings Yet",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              "Your submitted ratings will appear here after your rides.",
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppColors.grey, fontSize: 13, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

