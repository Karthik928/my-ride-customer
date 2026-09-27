import 'package:flutter/material.dart';

/// Single source of truth for every color used across the app.
/// Do NOT hardcode hex values in screens/widgets — reference AppColors instead.
class AppColors {
  AppColors._();

  // ---------------- BRAND (PRIMARY = NAVY for this project) ----------------
  // brandPrimary is THE main brand color — buttons, active states, headers,
  // primary CTAs, selected tabs, focused/primary UI elements.
  static const brandPrimary = Color(0xFF0C1E3E);
  static const brandPrimaryDark = Color(0xFF081428);
  static const brandPrimaryLight = Color(0xFF1E3A63);

  // Use for prominent PRIMARY surfaces (hero/summary cards, banners) —
  // anywhere a gradient is needed but the surface is a primary brand
  // element, not a small highlight.
  static const brandPrimaryGradient = [brandPrimaryDark, brandPrimary];

  // brandAccent is the SECONDARY/highlight color only — used where designs
  // explicitly call for the gold highlight (e.g. splash pin, "Always on
  // time" text, focus glow). Never use for primary buttons/CTAs or large
  // primary surfaces.
  static const brandAccent = Color(0xFFEDAC05);
  static const brandAccentDark = Color(0xFFC98F00);
  static const brandAccentGlow = Color(0xFFFFD54F);
  static const brandAccentMid = Color(0xFFF5D68C);

  static const brandGradient = [brandAccentDark, brandAccent];

  // ---------------- LIGHT THEME ----------------
  static const lightScaffoldBg = Color(0xFFF5F5F5);
  static const lightSurface = Colors.white;
  static const lightSurfaceAlt = Color(0xFFFFF8F0);
  static const lightBorder = Color(0xFFE5E7EB);

  static const lightTextPrimary = Color(0xFF111111);
  static const lightTextSecondary = Color(0xFF555555);
  static const lightTextMuted = Color(0xFF6B7280);

  // ---------------- DARK THEME ----------------
  static const darkScaffoldBg = Color(0xFF0D0D0D);
  static const darkSurface = Color(0xFF1A1A1A);
  static const darkSurfaceAlt = Color(0xFF222222);
  static const darkBorder = Color(0xFF333333);

  static const darkTextPrimary = Colors.white;
  static const darkTextSecondary = Color(0xFFCCCCCC);
  static const darkTextMuted = Color(0xFF999999);

  // ---------------- COMMON / UTILITY ----------------
  static const white = Colors.white;
  static const black = Colors.black;
  static const transparent = Colors.transparent;
  static const error = Color(0xFFE53935);
  static const errorSoft = Color(0xFFFEE2E2);

  // ---------------- STATUS / SEMANTIC ----------------
  static const brandOrangeSoft = Color(0xFFFFF3E0);
  static const green = Color(0xFF16A34A);
  static const greenSoft = Color(0xFFDCFCE7);
  static const amber = Color(0xFFD97706);
  static const amberSoft = Color(0xFFFEF3C7);
  static const purple = Color(0xFF7C3AED);
  static const purpleSoft = Color(0xFFF5F3FF);
  static const indigo = Color(0xFF6366F1);
  static const orange = Color(0xFFFB923C);

  static const routeOrange = Color(0xFFEA580C);
  static const routeOrangeSoft = Color(0xFFFFF7ED);

  // Brand accent blue — used for OTP badges, links, in-progress status
  static const brandBlue = Color(0xFF2EA7FF);
  static const brandBlueDark = Color(0xFF1E88E5);
  static const brandBlueSoft = Color(0xFFEFF6FF);
  static const blueDeep = Color(0xFF2563EB);

  // Bright red — SOS / destructive alerts (distinct from `error`)
  static const redBright = Color(0xFFEF4444);

  // WhatsApp's own green — only for the "share on WhatsApp" target, where the
  // brand colour is what makes the option recognisable at a glance.
  static const whatsApp = Color(0xFF25D366);

  // Bright amber — star ratings (distinct from `amber`)
  static const amberBright = Color(0xFFF59E0B);

  static const slate = Color(0xFF64748B);
  static const slateDark900 = Color(0xFF0F172A);
  static const slateDark700 = Color(0xFF334155);
  static const grey = Color(0xFF9E9E9E);
  static const greyLight = Color(0xFFF5F5F5);
  static const greyBorder = Color(0xFFE0E0E0);

  // Material `Colors.whiteNN` equivalents — for const contexts where
  // `AppColors.white.withValues(alpha: x)` can't be used.
  static const white70 = Color(0xB3FFFFFF);
  static const white60 = Color(0x99FFFFFF);
  static const white24 = Color(0x3DFFFFFF);

  // Ride-type gradient pairs (intercity screen)
  static const gradientPurpleStart = Color(0xFF6D6AF2);
  static const gradientPurpleEnd = Color(0xFF9A6BF0);
  static const gradientOrangeStart = Color(0xFFF97316);
  static const gradientOrangeEnd = Color(0xFFFBBF24);

  static const brandOrangeSurfaceDark = Color(0xFF3B2510);
  static const errorSurfaceDark = Color(0xFF3B1A1A);
  static const amberSurfaceDark = Color(0xFF3B2E0A);
  static const routeOrangeSurfaceDark = Color(0xFF3B1F0A);

  // ---------------- FOCUS / SHIMMER ----------------
  static const lightBorderFocus = Color(0xFFCDD2DB);
  static const darkBorderFocus = Color(0xFF475569);
  static const lightShimmerBase = Color(0xFFECEFF5);
  static const lightShimmerHigh = Color(0xFFFAFBFD);
  static const darkShimmerBase = Color(0xFF1E293B);
  static const darkShimmerHigh = Color(0xFF334155);

  static const shadowLight = Color(0x0F000000);
  static const shadowDarkGlow = brandPrimary;

  // Black overlays at fixed alpha — for `const BoxShadow`/`const Color`
  // contexts where `AppColors.black.withValues(alpha: x)` can't be const.
  static const overlayBlack07 = Color(0x12000000);
  static const overlayBlack10 = Color(0x1A000000);
  static const overlayBlack13 = Color(0x22000000);
  static const overlayBlack20 = Color(0x33000000);
}
