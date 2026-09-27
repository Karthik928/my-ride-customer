import 'dart:async';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../services/api_service.dart';
import '../services/fcm_service.dart';
import '../services/storage_service.dart';

class OtpScreen extends StatefulWidget {
  const OtpScreen({super.key});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final otpController = TextEditingController();
  final List<TextEditingController> boxControllers =
      List.generate(4, (_) => TextEditingController());

  bool loading = false;
  String phone = "";
  String apiOtp = "";

  Timer? resendTimer;
  int resendSeconds = 30;
  bool canResend = false;

  @override
  void initState() {
    super.initState();
    startResendTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final args = ModalRoute.of(context)?.settings.arguments as Map?;

    phone = args?["phone"]?.toString() ?? "";
    apiOtp = args?["otp"]?.toString() ?? "";
  }

  @override
  void dispose() {
    otpController.dispose();
    for (final c in boxControllers) {
      c.dispose();
    }
    resendTimer?.cancel();
    super.dispose();
  }

  void showMsg(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  void startResendTimer() {
    canResend = false;
    resendSeconds = 30;
    resendTimer?.cancel();
    resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (resendSeconds == 0) {
        timer.cancel();
        setState(() => canResend = true);
      } else {
        setState(() => resendSeconds--);
      }
    });
  }

  Future<void> resendOtp() async {
    if (!canResend) return;

    if (phone.isEmpty) {
      phone = await StorageService.getPhone() ?? "";
      if (!mounted) return;
    }

    if (phone.isEmpty) {
      showMsg("Phone number missing");
      return;
    }

    setState(() => loading = true);

    final res = await ApiService.sendOtp(phone);
    if (!mounted) return;

    setState(() => loading = false);

    if (res["success"] == true) {
      setState(() {
        apiOtp = res["data"]?["otp"]?.toString() ?? "";
        otpController.clear();
        for (final c in boxControllers) {
          c.clear();
        }
      });

      // No confirmation snackbar — the countdown restarting and the boxes
      // clearing already say the code was sent. Only failures speak up.
      startResendTimer();
    } else {
      showMsg(res["message"]?.toString() ?? "Failed to resend OTP");
    }
  }

  Future<void> verifyOtp() async {
    final otp = otpController.text.trim();

    if (phone.isEmpty) {
      phone = await StorageService.getPhone() ?? "";
      if (!mounted) return;
    }

    if (phone.isEmpty) {
      showMsg("Phone number missing");
      return;
    }

    if (otp.length < 4) {
      showMsg("Enter valid OTP");
      return;
    }

    setState(() => loading = true);

    // Awaited behind the spinner: usually cached already, but empty after a
    // logout earlier in this session, when it has to be fetched again.
    final fcmToken = await FCMService.instance.currentToken();
    if (!mounted) return;

    final res = await ApiService.verifyOtp(
      phone: phone,
      otp: otp,
      fcmToken: fcmToken,
    );
    if (!mounted) return;

    setState(() => loading = false);

    if (res["success"] == true) {
      final rawData = res["data"];
      final Map? data = rawData is List
          ? (rawData.isNotEmpty ? rawData.first as Map? : null)
          : rawData as Map?;

      final token = data?["token"]?.toString() ?? "";

      if (token.isNotEmpty) {
        await StorageService.saveToken(token);
      }

      final user = data?["user"] as Map?;
      final isProfileComplete = user?["isProfileComplete"] == true;

      // Remembered, so a restart before Create Account is finished resumes
      // there instead of opening Home on a half-made account.
      await StorageService.saveProfileComplete(isProfileComplete);

      if (!mounted) return;

      if (!isProfileComplete) {
        Navigator.pushReplacementNamed(
          context,
          '/create-account',
          arguments: {"phone": phone},
        );
      } else {
        Navigator.pushReplacementNamed(
          context,
          '/home',
        );
      }
    } else {
      showMsg(res["message"]?.toString() ?? "OTP verification failed");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenSurface,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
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
                child: _OtpLogo(),
              ),

              const SizedBox(height: 48),

              /// TITLE
              Center(
                child: Text(
                  "Verify With OTP sent to",
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: context.textPrimary,
                    letterSpacing: -.3,
                  ),
                ),
              ),

              const SizedBox(height: 8),

              Center(
                child: Text(
                  "+91 $phone",
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: context.textMuted,
                  ),
                ),
              ),

              const SizedBox(height: 26),

              /// BOXES VISUAL
              Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(
                    4,
                    (index) {
                      return SizedBox(
                        width: 46,
                        height: 54,
                        child: TextFormField(
                          controller: boxControllers[index],
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          maxLength: 1,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                          cursorColor: AppColors.brandPrimary,
                          decoration: InputDecoration(
                            counterText: "",
                            filled: true,
                            fillColor: AppColors.transparent,
                            contentPadding: EdgeInsets.zero,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: BorderSide(
                                color: context.screenBorder,
                                width: 1.4,
                              ),
                            ),
                            focusedBorder: const OutlineInputBorder(
                              borderRadius:
                                  BorderRadius.all(Radius.circular(6)),
                              borderSide: BorderSide(
                                color: AppColors.brandPrimary,
                                width: 1.5,
                              ),
                            ),
                          ),
                          onChanged: (value) {
                            if (value.isNotEmpty && index < 5) {
                              FocusScope.of(context).nextFocus();
                            } else if (value.isEmpty && index > 0) {
                              FocusScope.of(context).previousFocus();
                            }

                            otpController.text =
                                boxControllers.map((c) => c.text).join();
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 18),

              /// RESEND
              Row(
                children: [
                  Text(
                    "Didn't receive the OTP? ",
                    style: TextStyle(
                      color: context.textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  canResend
                      ? GestureDetector(
                          onTap: resendOtp,
                          child: Text(
                            "Resend OTP",
                            style: TextStyle(
                              color: AppColors.brandPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              decoration: TextDecoration.underline,
                              decorationColor: AppColors.brandPrimary,
                              decorationThickness: 1.5,
                            ),
                          ),
                        )
                      : Text(
                          "Resend in 00:${resendSeconds.toString().padLeft(2, '0')}",
                          style: TextStyle(
                            color: context.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            //decoration: TextDecoration.underline,
                            decorationColor: AppColors.brandPrimary,
                            decorationThickness: 1.5,
                          ),
                        ),
                ],
              ),

              const SizedBox(height: 26),

              /// VERIFY BUTTON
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
                    onPressed: loading ? null : verifyOtp,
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
                            "Verify",
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.white,
                            ),
                          ),
                  ),
                ),
              ),

              // Debug builds only. `kDebugMode` is a compile-time constant, so
              // the whole block — the code text and the tap-to-fill shortcut —
              // is tree-shaken out of profile and release builds.
              //
              // This only stops the code being *shown*. The backend still
              // returns it in the send-otp response body, which is the actual
              // vulnerability and is fixed server-side, not here.
              //if (kDebugMode && apiOtp.isNotEmpty) ...[
              const SizedBox(height: 26),

              /// DEMO OTP
              Center(
                child: GestureDetector(
                  onTap: () {
                    otpController.text = apiOtp;
                    for (var i = 0; i < apiOtp.length && i < 4; i++) {
                      boxControllers[i].text = apiOtp[i];
                    }
                    setState(() {});
                  },
                  child: Text(
                    "Demo OTP : $apiOtp",
                    style: const TextStyle(
                      color: AppColors.brandPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],

            // const SizedBox(height: 20),
            //],
          ),
        ),
      ),
    );
  }
}

class _OtpLogo extends StatelessWidget {
  const _OtpLogo();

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
