import 'package:material_ui/material_ui.dart';

/// Authentic OBS Studio "Yami" Dark Theme tokens.
class ObsColors {
  static const bgApp = Color(0xFF181A1E);
  static const bgBase = Color(0xFF1F2126);
  static const bgDock = Color(0xFF262930);
  static const bgDockHeader = Color(0xFF2E323A);
  static const bgSurface = Color(0xFF2F333C);
  static const bgSurfaceHover = Color(0xFF383D48);
  static const bgInput = Color(0xFF17191D);
  static const bgCanvas = Color(0xFF090A0D);

  static const border = Color(0xFF3A3F4A);
  static const borderSubtle = Color(0xFF2E323B);
  static const borderStrong = Color(0xFF4A505E);

  static const textPrimary = Color(0xFFEAECEF);
  static const textSecondary = Color(0xFF9CA3AF);
  static const textMuted = Color(0xFF6E7684);

  static const accent = Color(0xFF2E66B8);
  static const accentHover = Color(0xFF3974CA);
  static const liveRed = Color(0xFFD93838);
  static const recRed = Color(0xFFC93038);
  static const previewGreen = Color(0xFF2CA865);
  static const warnAmber = Color(0xFFD4A72C);
  static const demoBlue = Color(0xFF5A9CF8);
}

ThemeData buildObsTheme() {
  const base = ColorScheme.dark(
    primary: ObsColors.accent,
    secondary: ObsColors.accent,
    surface: ObsColors.bgDock,
    error: ObsColors.liveRed,
    onPrimary: Colors.white,
    onSurface: ObsColors.textPrimary,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: base,
    scaffoldBackgroundColor: ObsColors.bgBase,
    canvasColor: ObsColors.bgDock,
    dividerColor: ObsColors.border,
    appBarTheme: const AppBarTheme(
      backgroundColor: ObsColors.bgDockHeader,
      foregroundColor: ObsColors.textPrimary,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ObsColors.bgInput,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: const BorderSide(color: ObsColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: const BorderSide(color: ObsColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: const BorderSide(color: ObsColors.accent, width: 1.4),
      ),
      labelStyle: const TextStyle(color: ObsColors.textSecondary, fontSize: 12),
      hintStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ObsColors.bgDockHeader,
      indicatorColor: ObsColors.accent.withValues(alpha: 0.25),
      height: 60,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final active = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 10.5,
          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
          color: active ? Colors.white : ObsColors.textSecondary,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final active = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 20,
          color: active ? Colors.white : ObsColors.textSecondary,
        );
      }),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: ObsColors.bgDock,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: ObsColors.borderStrong),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: ObsColors.bgDock,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF232730),
      contentTextStyle: const TextStyle(color: ObsColors.textPrimary, fontSize: 12.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: ObsColors.borderStrong),
      ),
    ),
  );
}
