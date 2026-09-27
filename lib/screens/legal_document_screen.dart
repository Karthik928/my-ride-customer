import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../services/api_service.dart';

enum LegalDocumentType { privacy, terms }

class LegalDocumentScreen extends StatefulWidget {
  final LegalDocumentType type;

  const LegalDocumentScreen({super.key, required this.type});

  @override
  State<LegalDocumentScreen> createState() => _LegalDocumentScreenState();
}

class _LegalDocumentScreenState extends State<LegalDocumentScreen> {
  bool loading = true;
  bool hasError = false;
  String errorMessage = "";
  String title = "";
  String content = "";
  String? updatedAt;

  String get _appBarTitle => widget.type == LegalDocumentType.privacy
      ? "Privacy Policy"
      : "Terms & Conditions";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      hasError = false;
    });

    try {
      final res = widget.type == LegalDocumentType.privacy
          ? await ApiService.getPrivacyPolicy()
          : await ApiService.getTermsAndConditions();

      if (!mounted) return;

      if (res["success"] == true && res["data"] is Map) {
        final data = Map<String, dynamic>.from(res["data"]);
        setState(() {
          title = data["title"]?.toString() ?? _appBarTitle;
          content = data["content"]?.toString() ?? "";
          updatedAt = data["updatedAt"]?.toString();
          loading = false;
        });
      } else {
        setState(() {
          loading = false;
          hasError = true;
          errorMessage =
              res["message"]?.toString() ?? "Unable to load $_appBarTitle";
        });
      }
    } catch (e) {
      // These endpoints throw on timeout, a dead connection or an unreadable
      // body. Unhandled, that left this screen on its spinner for good and the
      // hasError branch below unreachable — the retry it offers never appeared.
      debugPrint('Legal document load failed: $e');
      if (!mounted) return;
      setState(() {
        loading = false;
        hasError = true;
        errorMessage = "Couldn't load $_appBarTitle. Please try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        centerTitle: true,
        title: Text(
          _appBarTitle,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.white,
          ),
        ),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : hasError
              ? _buildError(context)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
                    children: [
                      if (title.isNotEmpty) ...[
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      if (updatedAt != null) ...[
                        Text(
                          "Last updated ${_formatDate(updatedAt!)}",
                          style: TextStyle(
                              fontSize: 12.5, color: context.textMuted),
                        ),
                        const SizedBox(height: 20),
                      ],
                      ..._buildContentBlocks(context, content),
                    ],
                  ),
                ),
    );
  }

  Widget _buildError(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 80),
        Icon(Icons.error_outline_rounded, color: context.textMuted, size: 44),
        const SizedBox(height: 16),
        Text(
          errorMessage,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.5, color: context.textMuted),
        ),
        const SizedBox(height: 20),
        Center(
          child: OutlinedButton(
            onPressed: _load,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.brandPrimary,
              side: const BorderSide(color: AppColors.brandPrimary),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            ),
            child: const Text("Retry",
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    );
  }

  String _formatDate(String iso) {
    try {
      final d = DateTime.parse(iso).toLocal();
      const months = [
        "Jan",
        "Feb",
        "Mar",
        "Apr",
        "May",
        "Jun",
        "Jul",
        "Aug",
        "Sep",
        "Oct",
        "Nov",
        "Dec",
      ];
      return "${d.day} ${months[d.month - 1]} ${d.year}";
    } catch (_) {
      return iso;
    }
  }

  // -- Content parsing (handles the <p> + "# " + "**bold**" mix from API) --

  List<Widget> _buildContentBlocks(BuildContext context, String raw) {
    if (raw.trim().isEmpty) return [];

    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    final paragraphMatches =
        RegExp(r'<p>(.*?)</p>', dotAll: true).allMatches(normalized).toList();

    final blocksRaw = paragraphMatches.isNotEmpty
        ? paragraphMatches.map((m) => m.group(1) ?? "").toList()
        : [normalized];

    final widgets = <Widget>[];

    for (final block in blocksRaw) {
      final lines = block
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();

      for (final line in lines) {
        if (line.startsWith('# ')) {
          widgets.add(Padding(
            padding: const EdgeInsets.only(bottom: 10, top: 4),
            child: Text(
              line.substring(2).trim(),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
          ));
        } else {
          widgets.add(Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: RichText(text: _parseInline(context, line)),
          ));
        }
      }
    }

    return widgets;
  }

  TextSpan _parseInline(BuildContext context, String line) {
    final baseStyle = TextStyle(
      fontSize: 14.5,
      height: 1.55,
      color: context.textPrimary.withValues(alpha: 0.87),
    );

    final spans = <TextSpan>[];
    final boldPattern = RegExp(r'\*\*(.+?)\*\*');
    int lastEnd = 0;

    for (final match in boldPattern.allMatches(line)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: line.substring(lastEnd, match.start),
          style: baseStyle,
        ));
      }
      spans.add(TextSpan(
        text: match.group(1),
        style: baseStyle.copyWith(fontWeight: FontWeight.w700),
      ));
      lastEnd = match.end;
    }

    if (lastEnd < line.length) {
      spans.add(TextSpan(text: line.substring(lastEnd), style: baseStyle));
    }

    return TextSpan(children: spans);
  }
}
