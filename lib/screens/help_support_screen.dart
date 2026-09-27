import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/help_support_model.dart';
import '../services/storage_service.dart';
import '../services/support_service.dart';
import '../widgets/support_state_views.dart';
import 'create_support_ticket_screen.dart';
import 'faqs_screen.dart';
import 'support_tickets_screen.dart';

/// Help & Support.
///
/// The contact channels and the FAQ list both come from
/// `GET /api/customer/help-support`, so support can change a number or publish
/// an answer without an app release. The ticket routes below do not depend on
/// that call, which is why they stay on screen even when it fails — a rider
/// who cannot load the FAQs can still raise a ticket.
class HelpSupportScreen extends StatefulWidget {
  const HelpSupportScreen({super.key});

  @override
  State<HelpSupportScreen> createState() => _HelpSupportScreenState();
}

class _HelpSupportScreenState extends State<HelpSupportScreen> {
  /// How many answers are shown inline before the rider is sent to the full
  /// FAQ screen.
  static const _previewCount = 3;

  HelpSupportDetails? _details;

  bool _loading = true;
  SupportError? _error;

  /// Expanded preview rows, keyed on [SupportFaq.key].
  final Set<String> _expanded = <String>{};

  @override
  void initState() {
    super.initState();

    // Anything read earlier in this session is still good to paint while the
    // refresh below runs, rather than showing a spinner over details that
    // almost certainly have not changed.
    final cached = SupportService.cachedHelpSupport;
    if (cached != null) {
      _details = cached;
      _loading = false;
    }

    _load(silent: _details != null);
  }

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
        _details = details;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;

      final failure = SupportError.from(e);

      setState(() {
        _loading = false;
        // A failed refresh keeps the details already on screen — they are
        // still the right number to call.
        if (_details == null) _error = failure;
      });

      // Nothing visibly changed in that case, so say why — a refresh that
      // quietly does nothing reads as the screen being broken.
      if (_details != null) _showMsg(failure.message);
    }
  }

  // -- Redirections ---------------------------------------------------------

  /// Opens a dialer / mail client / WhatsApp, and says so plainly when the
  /// device has nothing that handles it — a tap that silently does nothing
  /// reads as a broken button.
  Future<void> _launch(Uri? uri, String fallbackMsg) async {
    if (uri == null) {
      _showMsg(fallbackMsg);
      return;
    }

    try {
      final opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) _showMsg(fallbackMsg);
    } catch (_) {
      _showMsg(fallbackMsg);
    }
  }

  void _showMsg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    _showMsg("$label copied");
  }

  void _openFaqs() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FaqsScreen(initialFaqs: _details?.faqs),
      ),
    );
  }

  void _openNewTicket() {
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
          "Help & Support",
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: AppColors.white,
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(silent: _details != null),
        color: AppColors.brandPrimary,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            _heroCard(context),
            const SizedBox(height: 20),
            _sectionLabel(context, "Support tickets"),
            const SizedBox(height: 10),
            _ticketsCard(context),
            const SizedBox(height: 20),
            _sectionLabel(context, "Contact us"),
            const SizedBox(height: 10),
            _contactSection(context),
            const SizedBox(height: 20),
            _faqHeader(context),
            const SizedBox(height: 10),
            _faqSection(context),
            const SizedBox(height: 20),
            _messageCard(context),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  // -- Hero -------------------------------------------------------------

  Widget _heroCard(BuildContext context) {
    final platform = _details?.platformName ?? '';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: AppColors.brandGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: AppColors.brandPrimary.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.support_agent_rounded,
                color: AppColors.white, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "We're here to help",
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  platform.isEmpty
                      ? "Reach out anytime, we usually reply within a few hours"
                      : "$platform support is here anytime — we usually reply "
                          "within a few hours",
                  style: const TextStyle(
                      color: AppColors.white70, fontSize: 12, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // -- Support tickets ----------------------------------------------------

  /// Raising and following a ticket is the tracked route to support — the
  /// phone, email and WhatsApp options below are the unticketed ones, and all
  /// of them stay.
  Widget _ticketsCard(BuildContext context) {
    return _cardWrap(
      context,
      Column(
        children: [
          _tile(
            context: context,
            icon: Icons.confirmation_number_outlined,
            iconBg: context.soft(AppColors.brandPrimary),
            iconColor: AppColors.brandPrimary,
            title: "My Support Tickets",
            subtitle: "Track your requests and replies from our team",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SupportTicketsScreen()),
            ),
          ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.add_comment_outlined,
            iconBg: context.soft(AppColors.green),
            iconColor: AppColors.green,
            title: "Raise a new ticket",
            subtitle: "Report an issue with a ride, payment or your account",
            onTap: _openNewTicket,
          ),
        ],
      ),
    );
  }

  // -- Contact card -------------------------------------------------------

  /// Phone, email and WhatsApp exactly as support published them. A channel
  /// the backend left blank is left out rather than shown as a row that opens
  /// nothing.
  Widget _contactSection(BuildContext context) {
    final details = _details;

    if (details == null) {
      return _loading
          ? _loadingCard(context)
          : _retryCard(
              context,
              _error?.message ?? "We couldn't load our contact details.",
            );
    }

    if (details.hasNoContactChannel) {
      return _retryCard(
        context,
        "No contact channels are published right now. "
        "Raise a ticket and we'll come back to you here.",
      );
    }

    final rows = <Widget>[];

    void add(Widget row) {
      if (rows.isNotEmpty) rows.add(_divider(context));
      rows.add(row);
    }

    // if (details.hasPhone) {
    //   add(
    //     _tile(
    //       context: context,
    //       icon: Icons.call_rounded,
    //       iconBg: context.soft(AppColors.green),
    //       iconColor: AppColors.green,
    //       title: "Call support",
    //       subtitle: details.displayPhone,
    //       onTap: () => _launch(details.phoneUri, "Unable to open the dialer"),
    //       onLongPress: () => _copy(details.displayPhone, "Phone number"),
    //     ),
    //   );
    // }

    if (details.hasEmail) {
      add(
        _tile(
          context: context,
          icon: Icons.email_outlined,
          iconBg: context.soft(AppColors.brandPrimary),
          iconColor: AppColors.brandPrimary,
          title: "Email us",
          subtitle: details.supportEmail,
          onTap: () =>
              _launch(details.emailUri, "Unable to open your email app"),
          onLongPress: () => _copy(details.supportEmail, "Email address"),
        ),
      );
    }

    if (details.hasWhatsApp) {
      add(
        _tile(
          context: context,
          icon: Icons.chat_bubble_outline_rounded,
          iconBg: AppColors.purpleSoft,
          iconColor: AppColors.purple,
          title: "Chat on WhatsApp",
          subtitle: details.whatsAppNumber,
          onTap: () => _launch(details.whatsAppUri, "Unable to open WhatsApp"),
          onLongPress: () => _copy(details.whatsAppNumber, "WhatsApp number"),
        ),
      );
    }

    return _cardWrap(context, Column(children: rows));
  }

  // -- FAQ ------------------------------------------------------------------

  Widget _faqHeader(BuildContext context) {
    final count = _details?.faqs.length ?? 0;

    return Row(
      children: [
        Expanded(
          child: _sectionLabel(context, "Frequently asked questions"),
        ),
        if (count > _previewCount)
          GestureDetector(
            onTap: _openFaqs,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                "View all ($count)",
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.brandPrimary,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _faqSection(BuildContext context) {
    final details = _details;

    if (details == null) {
      return _loading
          ? _loadingCard(context)
          : _retryCard(
              context,
              _error?.message ?? "We couldn't load the FAQs.",
            );
    }

    if (details.faqs.isEmpty) {
      return _retryCard(
        context,
        "No FAQs have been published yet. Raise a ticket and our team will "
        "answer you directly.",
        showRetry: false,
      );
    }

    final preview = details.faqs.take(_previewCount).toList();

    return Column(
      children: [
        ...preview.map(
          (faq) => FaqTile(
            faq: faq,
            expanded: _expanded.contains(faq.key),
            onTap: () => setState(() {
              if (!_expanded.remove(faq.key)) _expanded.add(faq.key);
            }),
          ),
        ),
        if (details.faqs.length > _previewCount)
          _cardWrap(
            context,
            _tile(
              context: context,
              icon: Icons.menu_book_rounded,
              iconBg: context.soft(AppColors.brandBlueDark),
              iconColor: AppColors.brandBlueDark,
              title: "Browse all FAQs",
              subtitle:
                  "${details.faqs.length} answers, searchable by category",
              onTap: _openFaqs,
            ),
          ),
      ],
    );
  }

  // -- Message card -----------------------------------------------------------

  Widget _messageCard(BuildContext context) {
    return _cardWrap(
      context,
      Material(
        color: AppColors.transparent,
        child: InkWell(
          // Goes to the ticket form rather than a second mailto: a ticket is
          // tracked and answered in-app. Email is still offered above.
          onTap: _openNewTicket,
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
                        "Still need help?",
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

  // -- Inline section states --------------------------------------------------

  Widget _loadingCard(BuildContext context) {
    return _cardWrap(
      context,
      const SizedBox(
        height: 108,
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
    );
  }

  /// A section that could not load, without taking the whole screen down with
  /// it — the ticket routes above and below stay usable.
  Widget _retryCard(
    BuildContext context,
    String message, {
    bool showRetry = true,
  }) {
    return _cardWrap(
      context,
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded,
                    size: 18, color: context.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: context.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            if (showRetry)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _load(),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.brandPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text(
                    "Try again",
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // -- Helpers ---------------------------------------------------------------

  Widget _sectionLabel(BuildContext context, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
        color: context.textMuted,
      ),
    );
  }

  Widget _cardWrap(BuildContext context, Widget child) {
    return Material(
      color: AppColors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.screenBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }

  Widget _tile({
    required BuildContext context,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: iconColor, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style:
                          TextStyle(fontSize: 15, color: context.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: context.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: context.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider(BuildContext context) {
    return Divider(height: 1, indent: 64, color: context.screenBorder);
  }
}
