import 'package:flutter/material.dart';

/// MERK Crete Pro: the 231 palette, lighter (approved storyboard), with the
/// same Inter look and sizes as Crete / Pickup.
class MerkColors {
  static const accent = Color(0xFF3A9AD6); // 231 blue
  static const scaffold = Color(0xFFF2F5F8);
  static const ink = Color(0xFF0E0F12);
  static const muted = Color(0xFF5E6772);
  static const card = Color(0xFFE6F1F9);
  static const cardBorder = Color(0xFFCBE0EF);
  static const outline = Color(0xFFC5D2DC);
  static const mintButton = Color(0xFFCDE8F5); // soft blue
  static const slate = Color(0xFF3C434B);
  static const readOnly = Color(0xFFEEF1F4);
  static const hint = Color(0xFF9AA3AC);

  /// Timeline tile before stamping (231 blue) and after (old Field pink-red).
  static const tileBlue = Color(0xFF3A9AD6);
  static const stamped = Color(0xFFBD0051);
  static const fail = Color(0xFFC0392B);
  static const green = Color(0xFF3DBE7A);
  static const amber = Color(0xFFE8C84A);
}

TextTheme _flatText(TextTheme t) {
  TextStyle? f(TextStyle? s) => s?.copyWith(letterSpacing: 0);
  return t.copyWith(
    displayLarge: f(t.displayLarge), displayMedium: f(t.displayMedium), displaySmall: f(t.displaySmall),
    headlineLarge: f(t.headlineLarge), headlineMedium: f(t.headlineMedium), headlineSmall: f(t.headlineSmall),
    titleLarge: f(t.titleLarge), titleMedium: f(t.titleMedium), titleSmall: f(t.titleSmall),
    bodyLarge: f(t.bodyLarge), bodyMedium: f(t.bodyMedium), bodySmall: f(t.bodySmall),
    labelLarge: f(t.labelLarge), labelMedium: f(t.labelMedium), labelSmall: f(t.labelSmall),
  );
}

ThemeData merkTheme() {
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    // Storyboard / web text has no extra letter spacing (Material 3 adds some).
    textTheme: _flatText(Typography.material2021().black.apply(fontFamily: 'Inter')),
    colorScheme: ColorScheme.fromSeed(
      seedColor: MerkColors.accent,
      brightness: Brightness.light,
    ).copyWith(primary: MerkColors.accent),
    scaffoldBackgroundColor: MerkColors.scaffold,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: MerkColors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 18, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: MerkColors.accent,
        backgroundColor: Colors.white,
        minimumSize: const Size.fromHeight(56),
        side: const BorderSide(color: MerkColors.accent, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 18, fontWeight: FontWeight.w700),
      ),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: MerkColors.accent),
    snackBarTheme: const SnackBarThemeData(backgroundColor: MerkColors.slate, behavior: SnackBarBehavior.floating),
  );
}

const merkTitleStyle = TextStyle(
  fontSize: 28,
  fontWeight: FontWeight.w700,
  color: MerkColors.ink,
  letterSpacing: 0,
);

const merkSectionStyle = TextStyle(
  fontSize: 19,
  fontWeight: FontWeight.w700,
  color: MerkColors.ink,
  letterSpacing: 0,
);

InputDecoration merkInputDecoration({String? hint}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(
      fontWeight: FontWeight.w500,
      color: MerkColors.hint,
    ),
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: MerkColors.outline, width: 1.5),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: MerkColors.outline, width: 1.5),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: MerkColors.accent, width: 2),
    ),
  );
}

class MerkCard extends StatelessWidget {
  const MerkCard({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: MerkColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MerkColors.cardBorder),
      ),
      child: child,
    );
  }
}

class MerkLabel extends StatelessWidget {
  const MerkLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5, left: 2),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: MerkColors.muted,
        ),
      ),
    );
  }
}

/// Pinned back-arrow header, same idea as Master's MerkScreen.
class MerkHeader extends StatelessWidget {
  const MerkHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onBack,
  });

  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (onBack != null)
                IconButton(
                  tooltip: 'Back',
                  iconSize: 28,
                  color: MerkColors.accent,
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back),
                )
              else
                const SizedBox(width: 8, height: 48),
              Expanded(
                child: Text(title, style: merkTitleStyle),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 8, top: 2),
              child: subtitle!,
            ),
        ],
      ),
    );
  }
}
