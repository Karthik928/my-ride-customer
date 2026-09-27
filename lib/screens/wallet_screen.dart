import 'package:flutter/material.dart';
import 'package:myride/services/api_service.dart';
import 'package:myride/services/storage_service.dart';
import 'package:intl/intl.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';

class WalletScreen extends StatefulWidget {
  /// Shows a back arrow in the app bar. The wallet is a bottom-nav tab by
  /// default (nothing to go back to), but the booking flow pushes it as a
  /// route when the rider tops up mid-booking — that copy needs the arrow.
  final bool showBackButton;

  const WalletScreen({super.key, this.showBackButton = false});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

// ═══════════════════════════════════════════════════════════════════════════
//  ADD MONEY — DISABLED
//
//  Wallet top-up is switched off for now. Everything that adds money is
//  commented out rather than deleted, in four places in this file:
//    1. the _isAddingMoney flag (just below)
//    2. _handleAddMoney()
//    3. the "Add Money" button in _buildBalanceCard()
//    4. _QuickAction / _buildQuickActionsRow() and _AddMoneySheet at the end
//  Uncomment all four together to turn it back on — the wallet still shows
//  the balance and transactions meanwhile.
//
//  The matching entry points in view_fare_estimate_screen.dart are commented
//  out the same way.
// ═══════════════════════════════════════════════════════════════════════════

class _WalletScreenState extends State<WalletScreen> {
  bool _isLoading = true;
  // bool _isAddingMoney = false;
  String? _error;

  double _balance = 0;
  double _totalAdded = 0;
  double _totalSpent = 0;
  List<dynamic> _transactions = [];

  @override
  void initState() {
    super.initState();
    _loadWalletData();
  }

  /// Via StorageService, not SharedPreferences directly: the token moved to
  /// secure storage, so reading the old plaintext key here would find nothing.
  Future<String?> _getToken() => StorageService.getToken();

  Future<void> _loadWalletData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final token = await _getToken();

    if (token == null) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = "You're not logged in.";
      });
      return;
    }

    try {
      final results = await Future.wait([
        ApiService.getWallet(token),
        ApiService.getWalletTransactions(token),
      ]);
      // ...rest unchanged
      final walletRes = results[0];
      final txnRes = results[1];

      if (!mounted) return;

      // One setState for the whole update. These fields used to be written
      // directly and only the loading flag went through setState — which
      // happened to repaint them because both ran in the same synchronous
      // stretch, not because anything guaranteed it.
      setState(() {
        if (walletRes["success"] == true && walletRes["data"] != null) {
          final wallet = walletRes["data"] as Map<String, dynamic>;
          _balance = (wallet["balance"] ?? 0).toDouble();
          _totalAdded = (wallet["totalAdded"] ?? 0).toDouble();
          _totalSpent = (wallet["totalSpent"] ?? 0).toDouble();
        }

        if (txnRes["success"] == true) {
          _transactions = txnRes["data"] as List<dynamic>;
        }

        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = "Couldn't load wallet. Pull down to retry.";
      });
    }
  }

  // ── Add money — disabled, see the note at the top of the file ────────────
  // Future<void> _handleAddMoney() async {
  //   final result = await showModalBottomSheet<Map<String, dynamic>>(
  //     context: context,
  //     backgroundColor: AppColors.transparent,
  //     isScrollControlled: true,
  //     builder: (_) => const _AddMoneySheet(),
  //   );
  //
  //   if (result == null) return; // sheet dismissed
  //
  //   final amount = result["amount"] as double;
  //   final paymentMethod = result["paymentMethod"] as String;
  //   final token = await _getToken();
  //
  //   if (token == null) return;
  //
  //   setState(() => _isAddingMoney = true);
  //
  //   try {
  //     final res = await ApiService.addWalletMoney(
  //       token: token,
  //       amount: amount,
  //       paymentMethod: paymentMethod,
  //     );
  //
  //     if (!mounted) return;
  //
  //     if (res["success"] == true) {
  //       ScaffoldMessenger.of(context).showSnackBar(
  //         SnackBar(
  //           content: Text(res["message"] ?? "Money added successfully"),
  //           backgroundColor: AppColors.green,
  //         ),
  //       );
  //       await _loadWalletData(); // refresh balance + transactions
  //     } else {
  //       ScaffoldMessenger.of(context).showSnackBar(
  //         SnackBar(
  //           content: Text(res["message"] ?? "Failed to add money"),
  //           backgroundColor: AppColors.error,
  //         ),
  //       );
  //     }
  //   } catch (e) {
  //     if (!mounted) return;
  //     ScaffoldMessenger.of(context).showSnackBar(
  //       const SnackBar(
  //         content: Text("Something went wrong. Please try again."),
  //         backgroundColor: AppColors.error,
  //       ),
  //     );
  //   } finally {
  //     if (mounted) setState(() => _isAddingMoney = false);
  //   }
  // }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        elevation: 0,
        centerTitle: true,
        automaticallyImplyLeading: false,
        leading: widget.showBackButton
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded,
                    color: AppColors.white),
                onPressed: () => Navigator.maybePop(context),
              )
            : null,
        title: const Text(
          'Wallet',
          style: TextStyle(color: AppColors.white, fontWeight: FontWeight.w600),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadWalletData,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 80),
                      Center(
                        child: Text(
                          _error!,
                          style: TextStyle(color: context.textSecondary),
                        ),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildBalanceCard(context),
                        // const SizedBox(height: 24),
                        // Text(
                        //   'Quick Actions',
                        //   style: TextStyle(
                        //     fontSize: 16,
                        //     fontWeight: FontWeight.w700,
                        //     color: context.textPrimary,
                        //   ),
                        // ),
                        // const SizedBox(height: 12),
                        // _buildQuickActionsRow(context),
                        const SizedBox(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Recent Transactions',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: context.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildTransactionsList(context),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildBalanceCard(BuildContext context) {
    final formatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Wallet Balance',
                    style:
                        TextStyle(fontSize: 14, color: context.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatter.format(_balance),
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.brandPrimary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_rounded,
                  color: AppColors.brandPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _statChip('Added', formatter.format(_totalAdded)),
              const SizedBox(width: 10),
              _statChip('Spent', formatter.format(_totalSpent)),
            ],
          ),
          // ── Add money button — disabled, see the note at the top ──────────
          // const SizedBox(height: 20),
          // SizedBox(
          //   width: double.infinity,
          //   child: ElevatedButton.icon(
          //     onPressed: _isAddingMoney ? null : _handleAddMoney,
          //     style: ElevatedButton.styleFrom(
          //       backgroundColor: AppColors.brandPrimary,
          //       padding: const EdgeInsets.symmetric(vertical: 14),
          //       shape: RoundedRectangleBorder(
          //         borderRadius: BorderRadius.circular(14),
          //       ),
          //     ),
          //     icon: _isAddingMoney
          //         ? const SizedBox(
          //             width: 18,
          //             height: 18,
          //             child: CircularProgressIndicator(
          //               strokeWidth: 2,
          //               color: AppColors.white,
          //             ),
          //           )
          //         : const Icon(Icons.add, color: AppColors.white),
          //     label: Text(
          //       _isAddingMoney ? 'Adding...' : 'Add Money',
          //       style: const TextStyle(
          //         color: AppColors.white,
          //         fontWeight: FontWeight.w600,
          //       ),
          //     ),
          //   ),
          // ),
        ],
      ),
    );
  }

  Widget _statChip(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: context.screenBackground,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11, color: context.textMuted),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Quick actions — disabled ─────────────────────────────────────────────
  // Its call site in build() was already commented out before top-up was
  // switched off; the row leads with Add Money, so it stays off with it.
  // Widget _buildQuickActionsRow(BuildContext context) {
  //   final actions = [
  //     (_QuickAction(
  //         Icons.add_circle_outline_rounded, 'Add Money', _handleAddMoney)),
  //     (_QuickAction(Icons.send_rounded, 'Send Money', null)),
  //     (_QuickAction(Icons.receipt_long_rounded, 'Transactions', null)),
  //     (_QuickAction(Icons.percent_rounded, 'Offers', null)),
  //   ];
  //
  //   return Row(
  //     children: actions
  //         .map(
  //           (a) => Expanded(
  //             child: Padding(
  //               padding: const EdgeInsets.symmetric(horizontal: 4),
  //               child: InkWell(
  //                 onTap: a.onTap,
  //                 borderRadius: BorderRadius.circular(16),
  //                 child: Container(
  //                   padding: const EdgeInsets.symmetric(vertical: 14),
  //                   decoration: BoxDecoration(
  //                     color: context.screenSurface,
  //                     borderRadius: BorderRadius.circular(16),
  //                     border: Border.all(
  //                       color: context.textMuted.withValues(alpha: 0.2),
  //                     ),
  //                   ),
  //                   child: Column(
  //                     children: [
  //                       Icon(a.icon, color: AppColors.brandPrimary, size: 22),
  //                       const SizedBox(height: 6),
  //                       Text(
  //                         a.label,
  //                         textAlign: TextAlign.center,
  //                         style: TextStyle(
  //                           fontSize: 11,
  //                           fontWeight: FontWeight.w600,
  //                           color: context.textPrimary,
  //                         ),
  //                       ),
  //                     ],
  //                   ),
  //                 ),
  //               ),
  //             ),
  //           ),
  //         )
  //         .toList(),
  //   );
  // }

  Widget _buildTransactionsList(BuildContext context) {
    if (_transactions.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Icon(Icons.receipt_long_outlined,
                color: context.textMuted, size: 32),
            const SizedBox(height: 8),
            Text(
              'No transactions yet',
              style: TextStyle(color: context.textSecondary),
            ),
          ],
        ),
      );
    }

    final formatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹');
    final dateFormatter = DateFormat('MMM d, h:mm a');

    return Column(
      children: _transactions.map((txn) {
        final isCredit = txn["transactionType"] == "CREDIT";
        final amount = (txn["amount"] ?? 0).toDouble();
        DateTime? createdAt;
        try {
          createdAt = DateTime.parse(txn["createdAt"]);
        } catch (e) {
          debugPrint('Could not parse transaction date: $e');
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.screenSurface,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: AppColors.black.withValues(alpha: 0.05),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: (isCredit ? AppColors.green : AppColors.error)
                      .withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isCredit
                      ? Icons.arrow_downward_rounded
                      : Icons.arrow_upward_rounded,
                  color: isCredit ? AppColors.green : AppColors.error,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      txn["description"] ?? txn["type"] ?? 'Transaction',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: context.textPrimary,
                      ),
                    ),
                    if (createdAt != null)
                      Text(
                        dateFormatter.format(createdAt),
                        style: TextStyle(
                          fontSize: 11,
                          color: context.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                '${isCredit ? '+' : '-'}${formatter.format(amount)}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: isCredit ? AppColors.green : AppColors.error,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

// class _QuickAction {
//   final IconData icon;
//   final String label;
//   final VoidCallback? onTap;
//   _QuickAction(this.icon, this.label, this.onTap);
// }

// /// Bottom sheet for entering amount + payment method when adding money.
// class _AddMoneySheet extends StatefulWidget {
//   const _AddMoneySheet();
//
//   @override
//   State<_AddMoneySheet> createState() => _AddMoneySheetState();
// }
//
// class _AddMoneySheetState extends State<_AddMoneySheet> {
//   final _amountController = TextEditingController();
//   String _selectedMethod = 'UPI';
//
//   final _methods = const ['UPI', 'CARD', 'NETBANKING'];
//
//   @override
//   void dispose() {
//     _amountController.dispose();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return Padding(
//       padding: EdgeInsets.only(
//         bottom: MediaQuery.of(context).viewInsets.bottom,
//       ),
//       child: Container(
//         padding: const EdgeInsets.all(20),
//         decoration: BoxDecoration(
//           color: context.screenSurface,
//           borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
//         ),
//         child: Column(
//           mainAxisSize: MainAxisSize.min,
//           crossAxisAlignment: CrossAxisAlignment.start,
//           children: [
//             Text(
//               'Add Money',
//               style: TextStyle(
//                 fontSize: 18,
//                 fontWeight: FontWeight.w700,
//                 color: context.textPrimary,
//               ),
//             ),
//             const SizedBox(height: 16),
//             TextField(
//               controller: _amountController,
//               keyboardType:
//                   const TextInputType.numberWithOptions(decimal: true),
//               decoration: InputDecoration(
//                 prefixText: '₹ ',
//                 hintText: 'Enter amount',
//                 border: OutlineInputBorder(
//                   borderRadius: BorderRadius.circular(12),
//                 ),
//               ),
//             ),
//             const SizedBox(height: 16),
//             Text(
//               'Payment Method',
//               style: TextStyle(
//                 fontSize: 13,
//                 fontWeight: FontWeight.w600,
//                 color: context.textSecondary,
//               ),
//             ),
//             const SizedBox(height: 8),
//             Wrap(
//               spacing: 8,
//               children: _methods.map((m) {
//                 final selected = _selectedMethod == m;
//                 return ChoiceChip(
//                   label: Text(m),
//                   selected: selected,
//                   onSelected: (_) => setState(() => _selectedMethod = m),
//                   selectedColor: AppColors.brandPrimary.withValues(alpha: 0.15),
//                   labelStyle: TextStyle(
//                     color:
//                         selected ? AppColors.brandPrimary : context.textPrimary,
//                     fontWeight: FontWeight.w600,
//                   ),
//                 );
//               }).toList(),
//             ),
//             const SizedBox(height: 20),
//             SizedBox(
//               width: double.infinity,
//               child: ElevatedButton(
//                 style: ElevatedButton.styleFrom(
//                   backgroundColor: AppColors.brandPrimary,
//                   padding: const EdgeInsets.symmetric(vertical: 14),
//                   shape: RoundedRectangleBorder(
//                     borderRadius: BorderRadius.circular(14),
//                   ),
//                 ),
//                 onPressed: () {
//                   final amount = double.tryParse(_amountController.text.trim());
//                   if (amount == null || amount <= 0) {
//                     ScaffoldMessenger.of(context).showSnackBar(
//                       const SnackBar(content: Text('Enter a valid amount')),
//                     );
//                     return;
//                   }
//                   Navigator.of(context).pop({
//                     'amount': amount,
//                     'paymentMethod': _selectedMethod,
//                   });
//                 },
//                 child: const Text(
//                   'Continue',
//                   style: TextStyle(
//                       color: AppColors.white, fontWeight: FontWeight.w600),
//                 ),
//               ),
//             ),
//             const SizedBox(height: 8),
//           ],
//         ),
//       ),
//     );
//   }
// }
