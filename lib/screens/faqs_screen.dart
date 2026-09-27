import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/help_support_model.dart';
import '../services/storage_service.dart';
import '../services/support_service.dart';
import '../widgets/support_state_views.dart';
import 'create_support_ticket_screen.dart';

/// The icon and accent a FAQ category is drawn with.
///
/// Categories come from the backend, so this is a lookup with a sensible
/// default rather than an exhaustive switch — a category support adds later
/// still renders, just with the neutral question-mark treatment.
class FaqCategoryStyle {
  final IconData icon;
  final Color color;

  const FaqCategoryStyle(this.icon, this.color);

  static const _fallback =
      FaqCategoryStyle(Icons.help_outline_rounded, AppColors.slate);

  static const _byCategory = <String, FaqCategoryStyle>{
    'BOOKING':
        FaqCategoryStyle(Icons.local_taxi_rounded, AppColors.brandBlueDark),
    'PAYMENTS': FaqCategoryStyle(Icons.credit_card_rounded, AppColors.green),
    'FARES': FaqCategoryStyle(Icons.receipt_long_rounded, AppColors.amber),
    'CANCELLATIONS':
        FaqCategoryStyle(Icons.event_busy_rounded, AppColors.routeOrange),
    'WALLET':
        FaqCategoryStyle(Icons.account_balance_wallet_rounded, AppColors.purple),
    'PROMOTIONS':
        FaqCategoryStyle(Icons.card_giftcard_rounded, AppColors.indigo),
    'SAFETY':
        FaqCategoryStyle(Icons.health_and_safety_rounded, AppColors.redBright),
    'ACCOUNT': FaqCategoryStyle(Icons.person_outline_rounded, AppColors.slate),
    'SUPPORT':
        FaqCategoryStyle(Icons.support_agent_rounded, AppColors.brandPrimary),
    'RIDES': FaqCategoryStyle(Icons.route_rounded, AppColors.brandBlueDark),
  };

  static FaqCategoryStyle of(String category) =>
      _byCategory[category.toUpperCase()] ?? _fallback;
}

/// One expandable question card.
///
/// Lives here rather than inside the screen so Help & Support can show its
/// short preview with exactly the same row, instead of a second copy that
/// drifts from it.
class FaqTile extends StatelessWidget {
  final SupportFaq faq;
  final bool expanded;
  final VoidCallback onTap;

  const FaqTile({
    super.key,
    required this.faq,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final style = FaqCategoryStyle.of(faq.category);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: expanded
              ? style.color.withValues(alpha: .35)
              : context.screenBorder,
        ),
        boxShadow: context.screenShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: AppColors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: context.soft(style.color),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(style.icon, size: 18, color: style.color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            faq.question,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.35,
                              fontWeight: FontWeight.w700,
                              color: context.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            faq.categoryLabel.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: style.color,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: expanded ? style.color : context.textMuted,
                      ),
                    ),
                  ],
                ),
                AnimatedCrossFade(
                  firstChild: const SizedBox(width: double.infinity),
                  secondChild: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Divider(height: 1, color: context.screenBorder),
                        const SizedBox(height: 10),
                        Text(
                          faq.answer,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  crossFadeState: expanded
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  duration: const Duration(milliseconds: 200),
                  sizeCurve: Curves.easeOutCubic,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every published FAQ, searchable and filterable by category.
///
/// Reads the same help-support payload the Help & Support screen does, so it
/// works when opened on its own — but when Help & Support hands its
/// already-loaded list over in [initialFaqs], no second request is made.
class FaqsScreen extends StatefulWidget {
  /// FAQs the caller already has. Null means "fetch them".
  final List<SupportFaq>? initialFaqs;

  const FaqsScreen({super.key, this.initialFaqs});

  @override
  State<FaqsScreen> createState() => _FaqsScreenState();
}

class _FaqsScreenState extends State<FaqsScreen> {
  final _searchController = TextEditingController();

  List<SupportFaq> _faqs = const [];

  /// Keyed on [SupportFaq.key] rather than list index, so expanding a row and
  /// then filtering does not leave a different question open.
  final Set<String> _expanded = <String>{};

  bool _loading = true;
  SupportError? _error;

  String _query = '';

  /// Null for "All". Otherwise a backend category code.
  String? _category;

  @override
  void initState() {
    super.initState();

    final preloaded =
        widget.initialFaqs ?? SupportService.cachedHelpSupport?.faqs;

    if (preloaded != null && preloaded.isNotEmpty) {
      _faqs = preloaded;
      _loading = false;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// [silent] keeps what is on screen while refreshing, so a pull-to-refresh
  /// does not blank the list it was pulled on.
  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      // The endpoint is public; the token is sent only when there is one.
      final token = await StorageService.getToken();

      final details = await SupportService.getHelpSupport(
        token: (token == null || token.isEmpty) ? null : token,
      );

      if (!mounted) return;

      setState(() {
        _faqs = details.faqs;
        // A category that no longer exists would filter everything away.
        if (_category != null && !details.categories.contains(_category)) {
          _category = null;
        }
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;

      final failure = SupportError.from(e);

      setState(() {
        _loading = false;
        // A refresh that fails keeps the FAQs already on screen — they are
        // still perfectly good answers.
        if (_faqs.isEmpty) _error = failure;
      });

      if (_faqs.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(failure.message)),
        );
      }
    }
  }

  /// Distinct categories in display order — the same rule the model uses, run
  /// over whatever list this screen was handed.
  List<String> get _categories {
    final seen = <String>[];
    for (final faq in _faqs) {
      if (faq.category.isNotEmpty && !seen.contains(faq.category)) {
        seen.add(faq.category);
      }
    }
    return seen;
  }

  List<SupportFaq> get _visible => _faqs
      .where((f) => _category == null || f.category == _category)
      .where((f) => f.matches(_query))
      .toList();

  void _openTicket() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CreateSupportTicketScreen()),
    );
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
          "FAQs",
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: AppColors.white,
          ),
        ),
      ),
      body: Column(
        children: [
          if (!_loading && _error == null && _faqs.isNotEmpty) _header(context),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  // ── Header: search + category chips ────────────────────────────────────────

  Widget _header(BuildContext context) {
    final categories = _categories;

    return Container(
      color: context.screenSurface,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        children: [
          Container(
            decoration: BoxDecoration(
              color: context.screenSurfaceAlt,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: context.screenBorder),
            ),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 14, color: context.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                hintText: "Search questions",
                hintStyle: TextStyle(fontSize: 14, color: context.textMuted),
                prefixIcon: Icon(Icons.search_rounded,
                    size: 20, color: context.textMuted),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: Icon(Icons.close_rounded,
                            size: 18, color: context.textMuted),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          ),
          if (categories.length > 1) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _categoryChip(context, null, "All"),
                  ...categories.map(
                    (c) => _categoryChip(context, c, _labelFor(c)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The chip's wording comes from an actual entry in that category, so the
  /// label rule lives in one place — the model.
  String _labelFor(String category) => _faqs
      .firstWhere(
        (f) => f.category == category,
        orElse: () => SupportFaq(
          id: '',
          question: '',
          answer: '',
          category: category,
          displayOrder: 0,
        ),
      )
      .categoryLabel;

  Widget _categoryChip(BuildContext context, String? category, String label) {
    final selected = _category == category;
    final color = category == null
        ? AppColors.brandPrimary
        : FaqCategoryStyle.of(category).color;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _category = selected ? null : category),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? color : context.screenSurfaceAlt,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? color : context.screenBorder),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected ? AppColors.white : context.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  // ── Body ───────────────────────────────────────────────────────────────────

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

    if (_faqs.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.brandPrimary,
        child: SupportEmptyView(
          icon: Icons.quiz_outlined,
          title: "No questions yet",
          message: "We haven't published any FAQs yet. Raise a ticket and our "
              "team will answer you directly.",
          actionLabel: "Create Support Ticket",
          onAction: _openTicket,
        ),
      );
    }

    final visible = _visible;

    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(silent: true),
        color: AppColors.brandPrimary,
        child: SupportEmptyView(
          icon: Icons.search_off_rounded,
          title: "No matching questions",
          message: _query.trim().isEmpty
              ? "Nothing is filed under this category yet. Try another one."
              : "Nothing matched what you typed. Try a different word, or "
                  "raise a ticket and we'll answer it directly.",
          actionLabel: "Create Support Ticket",
          onAction: _openTicket,
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      color: AppColors.brandPrimary,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount: visible.length + 1,
        itemBuilder: (context, index) {
          if (index >= visible.length) return _stillNeedHelpCard(context);

          final faq = visible[index];

          return FaqTile(
            faq: faq,
            expanded: _expanded.contains(faq.key),
            onTap: () => setState(() {
              if (!_expanded.remove(faq.key)) _expanded.add(faq.key);
            }),
          );
        },
      ),
    );
  }

  Widget _stillNeedHelpCard(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.screenBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: AppColors.transparent,
        child: InkWell(
          onTap: _openTicket,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: context.soft(AppColors.brandPrimary),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.edit_note_rounded,
                      color: AppColors.brandPrimary, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Didn't find your answer?",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Raise a ticket and we'll get back to you here",
                        style:
                            TextStyle(fontSize: 12, color: context.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: context.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
