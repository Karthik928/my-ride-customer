import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../models/support_ticket_model.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/support_service.dart';
import '../widgets/support_state_views.dart';
import 'support_ticket_detail_screen.dart';

/// Raises a support ticket.
///
/// Categories come from the backend — they are never hardcoded here, because
/// support configures which ones customers may file under and what priority
/// each carries. The customer is identified by the bearer token, so there is
/// deliberately no customer field on this form.
///
/// [initialRideId] pre-attaches a trip, for when the rider arrives from a ride
/// they are complaining about. [initialRideLabel] is what to show for it until
/// they change it.
class CreateSupportTicketScreen extends StatefulWidget {
  final String? initialRideId;
  final String? initialRideLabel;

  const CreateSupportTicketScreen({
    super.key,
    this.initialRideId,
    this.initialRideLabel,
  });

  @override
  State<CreateSupportTicketScreen> createState() =>
      _CreateSupportTicketScreenState();
}

class _CreateSupportTicketScreenState extends State<CreateSupportTicketScreen> {
  final _formKey = GlobalKey<FormState>();
  final _subjectController = TextEditingController();
  final _descriptionController = TextEditingController();

  List<SupportCategory> _categories = const [];
  SupportCategory? _selected;

  bool _loadingCategories = true;
  bool _submitting = false;

  SupportError? _categoryError;

  String? _rideId;
  String? _rideLabel;

  @override
  void initState() {
    super.initState();
    _rideId = widget.initialRideId;
    _rideLabel = widget.initialRideLabel;
    _loadCategories();
  }

  @override
  void dispose() {
    _subjectController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<String?> _token() async {
    final token = await StorageService.getToken();
    return (token == null || token.isEmpty) ? null : token;
  }

  Future<void> _loadCategories() async {
    setState(() {
      _loadingCategories = true;
      _categoryError = null;
    });

    final token = await _token();
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _loadingCategories = false;
        _categoryError = const SupportError(
          title: "You're signed out",
          message: "Please log in again to contact support.",
          icon: Icons.lock_outline_rounded,
        );
      });
      return;
    }

    try {
      final categories = await SupportService.getCategories(token);

      if (!mounted) return;

      setState(() {
        _categories = categories;
        // Keep the rider's choice if it survived the reload.
        _selected =
            categories.any((c) => c.code == _selected?.code) ? _selected : null;
        _loadingCategories = false;
      });
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;
      setState(() {
        _loadingCategories = false;
        _categoryError = SupportError.from(e);
      });
    }
  }

  Future<void> _pickRide() async {
    final picked = await showModalBottomSheet<_PickedRide>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => _RidePickerSheet(selectedRideId: _rideId),
    );

    if (picked == null || !mounted) return;

    setState(() {
      // A cleared selection comes back as an empty id.
      _rideId = picked.rideId.isEmpty ? null : picked.rideId;
      _rideLabel = picked.rideId.isEmpty ? null : picked.label;
    });
  }

  Future<void> _submit() async {
    // Guards a double tap while the first request is still in flight.
    if (_submitting) return;

    FocusScope.of(context).unfocus();

    if (_selected == null) {
      _showMessage("Please choose what your ticket is about");
      return;
    }

    if (!(_formKey.currentState?.validate() ?? false)) return;

    final token = await _token();
    if (token == null) {
      if (!mounted) return;
      _showMessage("Please log in again to contact support");
      return;
    }

    setState(() => _submitting = true);

    try {
      final ticket = await SupportService.createTicket(
        token: token,
        subject: _subjectController.text.trim(),
        description: _descriptionController.text.trim(),
        category: _selected!.code,
        rideId: _rideId,
      );

      if (!mounted) return;

      setState(() => _submitting = false);

      await _showCreatedDialog(ticket);

      if (!mounted) return;

      // Replace this form with the ticket, so backing out of the thread lands
      // on the ticket list rather than on a filled-in form.
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => SupportTicketDetailScreen(ticketId: ticket.ticketId),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (SupportError.isSessionExpired(e)) return;
      _showMessage(SupportError.from(e).message);
    }
  }

  Future<void> _showCreatedDialog(SupportTicket ticket) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.screenSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: AppColors.green),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                "Ticket created",
                style: TextStyle(color: dialogContext.textPrimary),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Our support team has your request and will reply here.",
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: dialogContext.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: dialogContext.soft(AppColors.brandPrimary),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "YOUR TICKET ID",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: dialogContext.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ticket.ticketId.isEmpty ? "—" : ticket.ticketId,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      color: dialogContext.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text("View ticket"),
          ),
        ],
      ),
    );
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Nothing is sent twice: while a ticket is being created the rider can
      // neither resubmit nor leave the screen out from under the request.
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: context.screenBackground,
        appBar: AppBar(
          backgroundColor: AppColors.brandPrimary,
          elevation: 0,
          centerTitle: true,
          iconTheme: const IconThemeData(color: AppColors.white),
          systemOverlayStyle: SystemUiOverlayStyle.light,
          title: const Text(
            "Raise a Ticket",
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: AppColors.white,
            ),
          ),
        ),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                _sectionLabel(context, "What is this about?"),
                const SizedBox(height: 10),
                _categorySection(context),
                const SizedBox(height: 22),
                _sectionLabel(context, "Tell us more"),
                const SizedBox(height: 10),
                _detailsCard(context),
                const SizedBox(height: 22),
                _sectionLabel(context, "Related ride (optional)"),
                const SizedBox(height: 10),
                _rideCard(context),
                const SizedBox(height: 26),
                _submitButton(context),
                const SizedBox(height: 12),
                Text(
                  "Support usually replies within 24 hours. You can follow "
                  "the conversation from My Support Tickets.",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Categories ─────────────────────────────────────────────────────────────

  Widget _categorySection(BuildContext context) {
    if (_loadingCategories) {
      return _cardWrap(
        context,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 34),
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    if (_categoryError != null) {
      return _cardWrap(
        context,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
          child: Column(
            children: [
              Icon(_categoryError!.icon, size: 30, color: context.textMuted),
              const SizedBox(height: 10),
              Text(
                _categoryError!.message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: context.textMuted,
                ),
              ),
              const SizedBox(height: 14),
              TextButton.icon(
                onPressed: _loadCategories,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text("Try again"),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.brandPrimary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_categories.isEmpty) {
      return _cardWrap(
        context,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
          child: Column(
            children: [
              Icon(Icons.inbox_rounded, size: 30, color: context.textMuted),
              const SizedBox(height: 10),
              Text(
                "No support categories are available right now. "
                "Please try again shortly.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: context.textMuted,
                ),
              ),
              const SizedBox(height: 14),
              TextButton.icon(
                onPressed: _loadCategories,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text("Reload"),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.brandPrimary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _cardWrap(
      context,
      Column(
        children: List.generate(_categories.length, (i) {
          final category = _categories[i];
          final selected = _selected?.code == category.code;

          return Column(
            children: [
              if (i != 0)
                Divider(height: 1, indent: 52, color: context.screenBorder),
              Material(
                color: AppColors.transparent,
                child: InkWell(
                  onTap: _submitting
                      ? null
                      : () => setState(() => _selected = category),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            selected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 20,
                            color: selected
                                ? AppColors.brandPrimary
                                : context.textMuted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                category.displayName,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: context.textPrimary,
                                ),
                              ),
                              if (category.description.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  category.description,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.35,
                                    color: context.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  // ── Subject / description ──────────────────────────────────────────────────

  Widget _detailsCard(BuildContext context) {
    return _cardWrap(
      context,
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(context, "Subject"),
            TextFormField(
              controller: _subjectController,
              enabled: !_submitting,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              maxLength: 100,
              style: TextStyle(color: context.textPrimary, fontSize: 15),
              decoration: _fieldDecor(
                context,
                "e.g. Charged twice for my ride",
              ).copyWith(counterText: ''),
              validator: (value) {
                final subject = value?.trim() ?? '';
                if (subject.isEmpty) return "Add a short subject";
                if (subject.length < 5) {
                  return "Use at least 5 characters";
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            _label(context, "Description"),
            TextFormField(
              controller: _descriptionController,
              enabled: !_submitting,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              minLines: 4,
              maxLines: 8,
              maxLength: 1000,
              style: TextStyle(color: context.textPrimary, fontSize: 15),
              decoration: _fieldDecor(
                context,
                "Tell us what happened, with any amounts, times or names "
                "that would help us look into it.",
              ),
              validator: (value) {
                final description = value?.trim() ?? '';
                if (description.isEmpty) {
                  return "Describe the issue so we can help";
                }
                if (description.length < 10) {
                  return "Please add a little more detail";
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }

  // ── Related ride ───────────────────────────────────────────────────────────

  Widget _rideCard(BuildContext context) {
    final attached = _rideId != null;

    return _cardWrap(
      context,
      Material(
        color: AppColors.transparent,
        child: InkWell(
          onTap: _submitting ? null : _pickRide,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: context.soft(AppColors.brandPrimary),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.directions_car_filled_outlined,
                    color: AppColors.brandPrimary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attached ? "Ride attached" : "Attach a ride",
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        attached
                            ? (_rideLabel ?? "Selected ride")
                            : "Pick the trip this is about, if there is one",
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textMuted,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (attached)
                  IconButton(
                    tooltip: "Remove ride",
                    onPressed: _submitting
                        ? null
                        : () => setState(() {
                              _rideId = null;
                              _rideLabel = null;
                            }),
                    icon: Icon(Icons.close_rounded, color: context.textMuted),
                  )
                else
                  Icon(Icons.chevron_right_rounded, color: context.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Submit ─────────────────────────────────────────────────────────────────

  Widget _submitButton(BuildContext context) {
    final blocked = _loadingCategories || _categories.isEmpty;

    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: (_submitting || blocked) ? null : _submit,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.brandPrimary,
          foregroundColor: AppColors.white,
          disabledBackgroundColor:
              AppColors.brandPrimary.withValues(alpha: 0.5),
          disabledForegroundColor: AppColors.white70,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _submitting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.white,
                ),
              )
            : const Text(
                "Submit ticket",
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  Widget _sectionLabel(BuildContext context, String text) => Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: context.textMuted,
        ),
      );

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

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: context.textMuted,
          ),
        ),
      );

  InputDecoration _fieldDecor(BuildContext context, String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: context.textMuted, fontSize: 14),
      filled: true,
      fillColor: context.screenSurfaceAlt,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: context.screenBorder),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: AppColors.brandPrimary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    );
  }
}

/// What the ride picker hands back. An empty [rideId] means "no ride".
class _PickedRide {
  final String rideId;
  final String label;

  const _PickedRide(this.rideId, this.label);
}

/// Picks one of the rider's past trips off the existing ride-history endpoint,
/// so the ticket can be tied to the trip it is about.
class _RidePickerSheet extends StatefulWidget {
  final String? selectedRideId;

  const _RidePickerSheet({this.selectedRideId});

  @override
  State<_RidePickerSheet> createState() => _RidePickerSheetState();
}

class _RidePickerSheetState extends State<_RidePickerSheet> {
  bool _loading = true;
  SupportError? _error;
  List<dynamic> _rides = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = const SupportError(
            title: "You're signed out",
            message: "Please log in again to see your rides.",
            icon: Icons.lock_outline_rounded,
          );
        });
        return;
      }

      final res = await ApiService.rideHistory(token);

      if (!mounted) return;

      setState(() {
        _rides = res["data"] is List ? res["data"] as List : const [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted || SupportError.isSessionExpired(e)) return;
      setState(() {
        _loading = false;
        _error = SupportError.from(e);
      });
    }
  }

  static String _labelFor(Map ride) {
    final pickup = ride["pickup"]?["address"]?.toString() ?? "Pickup";
    final drop = ride["drop"]?["address"]?.toString() ?? "Drop";
    return "$pickup → $drop";
  }

  static String _dateFor(Map ride) {
    final raw = ride["createdAt"]?.toString();
    if (raw == null || raw.isEmpty) return "";
    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return "";
    return DateFormat('d MMM yyyy, h:mm a').format(date);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: context.screenBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: context.screenBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Select a ride",
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: context.textPrimary,
                        ),
                      ),
                    ),
                    if (widget.selectedRideId != null)
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          const _PickedRide('', ''),
                        ),
                        child: const Text(
                          "Clear",
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(child: _body(context, scrollController)),
            ],
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, ScrollController controller) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (_error != null) {
      return SupportErrorView(error: _error!, onRetry: _load);
    }

    if (_rides.isEmpty) {
      return SupportEmptyView(
        icon: Icons.history_rounded,
        title: "No rides yet",
        message: "Once you've taken a ride you'll be able to attach it here.",
      );
    }

    return ListView.builder(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _rides.length,
      itemBuilder: (context, index) {
        final ride = _rides[index];
        if (ride is! Map) return const SizedBox.shrink();

        final rideId = ride["_id"]?.toString() ?? '';
        final selected = rideId == widget.selectedRideId;
        final status = ride["status"]?.toString().toUpperCase() ?? '';

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: AppColors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: rideId.isEmpty
                  ? null
                  : () => Navigator.pop(
                        context,
                        _PickedRide(rideId, _labelFor(ride)),
                      ),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.screenSurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: selected
                        ? AppColors.brandPrimary
                        : context.screenBorder,
                    width: selected ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _labelFor(ride),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: context.textPrimary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (status.isNotEmpty) ...[
                                Text(
                                  status == "COMPLETED"
                                      ? "Completed"
                                      : status == "CANCELLED"
                                          ? "Cancelled"
                                          : status,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: status == "CANCELLED"
                                        ? AppColors.error
                                        : AppColors.green,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  _dateFor(ride),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: context.textMuted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.chevron_right_rounded,
                      color:
                          selected ? AppColors.brandPrimary : context.textMuted,
                      size: selected ? 22 : 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
