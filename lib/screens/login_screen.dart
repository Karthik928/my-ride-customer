import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  final phoneController = TextEditingController();

  bool loading = false;

  late AnimationController animationController;
  late Animation<double> fadeAnimation;
  late Animation<Offset> slideAnimation;

  @override
  void initState() {
    super.initState();

    animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    fadeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: animationController, curve: Curves.easeOut),
    );

    slideAnimation = Tween<Offset>(
      begin: const Offset(0, .12),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: animationController, curve: Curves.easeOutCubic),
    );

    animationController.forward();
  }

  @override
  void dispose() {
    phoneController.dispose();
    animationController.dispose();
    super.dispose();
  }

  void showMsg(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> sendOtp() async {
    FocusScope.of(context).unfocus();

    final phone = phoneController.text.trim();

    if (phone.length < 10) {
      showMsg("Enter valid mobile number");
      return;
    }

    setState(() => loading = true);

    final res = await ApiService.sendOtp(phone);
    if (!mounted) return;

    setState(() => loading = false);

    if (res["success"] == true) {
      await StorageService.savePhone(phone);

      // Only the debug-only "Demo OTP" helper on the next screen reads this,
      // and a response without an OTP is the correct production case — the
      // rider types the code they were sent. Defaulting to a fake "123456"
      // meant that helper confidently displayed a code that would never work.
      final otp = res["data"]?["otp"]?.toString();

      if (!mounted) return;

      Navigator.pushNamed(
        context,
        '/otp',
        arguments: {
          "phone": phone,
          if (otp != null && otp.isNotEmpty) "otp": otp,
        },
      );
    } else {
      showMsg(res["message"]?.toString() ?? "OTP failed");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenSurface,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: FadeTransition(
          opacity: fadeAnimation,
          child: SlideTransition(
            position: slideAnimation,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 40,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 10),

                    /// LOGO
                    const Center(
                      child: _BrandLogo(),
                    ),

                    const SizedBox(height: 56),

                    /// TITLE
                    Center(
                      child: Text(
                        "Welcome to MYRIDE",
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: context.textPrimary,
                          letterSpacing: -.3,
                        ),
                      ),
                    ),

                    const SizedBox(height: 6),

                    Center(
                      child: Text(
                        "Login with your mobile number",
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),

                    const SizedBox(height: 42),

                    /// MOBILE LABEL
                    Text(
                      "Mobile number",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),

                    const SizedBox(height: 14),

                    /// INPUT
                    Container(
                      height: 56,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: context.screenBorder,
                          width: 1.2,
                        ),
                        color: context.screenSurface,
                      ),
                      child: TextField(
                        controller: phoneController,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                        cursorColor: AppColors.brandPrimary,
                        decoration: InputDecoration(
                          counterText: "",
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 16,
                          ),
                          hintText: "+91 9876543210",
                          hintStyle: TextStyle(
                            color: context.textMuted,
                            fontWeight: FontWeight.w500,
                          ),
                          prefixIcon: Icon(
                            Icons.call,
                            size: 22,
                            color: context.textPrimary,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 34),

                    /// BUTTON
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          gradient: const LinearGradient(
                            colors: AppColors.brandGradient,
                          ),
                        ),
                        child: ElevatedButton(
                          onPressed: loading ? null : sendOtp,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.transparent,
                            shadowColor: AppColors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                          ),
                          child: loading
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    color: AppColors.white,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : const Text(
                                  "Get OTP",
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.white,
                                  ),
                                ),
                        ),
                      ),
                    ),

                    //const SizedBox(height: 30),

                    /// TERMS
                    // Text(
                    //   "Keep check box to agree all terms",
                    //   style: TextStyle(
                    //     color: context.textMuted,
                    //     fontSize: 13,
                    //     fontWeight: FontWeight.w500,
                    //   ),
                    // ),

                    //const Spacer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandLogo extends StatelessWidget {
  const _BrandLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/Icon.png',
      width: 150,
      height: 150,
      fit: BoxFit.contain,
    );
  }
}
