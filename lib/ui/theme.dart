import 'package:material_ui/material_ui.dart';

/// Палитра — как у остальных приложений А-Групп (портал, касса столовой, заправка): белый, золото, графит.
class C {
  static const bg = Color(0xFFFAF9F6);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceAlt = Color(0xFFF4F2ED);
  static const line = Color(0xFFECE9E2);
  static const lineStrong = Color(0xFFDEDAD1);
  static const ink = Color(0xFF1F2226);
  static const muted = Color(0xFF6D7277);
  static const gold = Color(0xFFD8B36D);
  static const goldText = Color(0xFFA07B33);
  static const goldSoft = Color(0xFFF3E6C9);
  static const goldTint = Color(0xFFFBF6EC);
  static const graphite = Color(0xFF343940);
  static const ok = Color(0xFF3D8A5C);
  static const okSoft = Color(0xFFE7F2EB);
  static const warn = Color(0xFFB07420);
  static const warnSoft = Color(0xFFFBF0DC);
  static const bad = Color(0xFFBF4A3F);
  static const badSoft = Color(0xFFFBE8E5);
  static const info = Color(0xFF3E6A8A);
  static const infoSoft = Color(0xFFE8F0F6);

  /// Отправлен в город.
  static const sent = Color(0xFF6B4FA0);
  static const sentSoft = Color(0xFFEFEAF7);
}

/// Шрифт Windows; на других системах Flutter подставит системный.
const font = 'Segoe UI';

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: C.gold,
    brightness: Brightness.light,
    primary: C.goldText,
    onPrimary: Colors.white,
    surface: C.surface,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: C.bg, fontFamily: font);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  OutlineInputBorder border(Color c, [double w = 1]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c, width: w));
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: C.ink, displayColor: C.ink),
    appBarTheme: const AppBarTheme(backgroundColor: C.bg, foregroundColor: C.ink, elevation: 0, scrolledUnderElevation: 0),
    dividerTheme: const DividerThemeData(color: C.line, thickness: 1, space: 1),
    cardTheme: CardThemeData(
      color: C.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: C.line)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.gold,
        foregroundColor: C.ink,
        disabledBackgroundColor: C.surfaceAlt,
        disabledForegroundColor: C.muted,
        minimumSize: const Size(64, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, fontFamily: font),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.ink,
        minimumSize: const Size(64, 46),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: const BorderSide(color: C.lineStrong),
        textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, fontFamily: font),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: C.goldText, textStyle: const TextStyle(fontWeight: FontWeight.w700, fontFamily: font)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: border(C.lineStrong),
      enabledBorder: border(C.lineStrong),
      focusedBorder: border(C.gold, 2),
      errorBorder: border(C.bad),
      labelStyle: const TextStyle(color: C.muted),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 15, fontWeight: FontWeight.w700, fontFamily: font)),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? C.graphite : C.surface),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? C.gold : C.ink),
        side: const WidgetStatePropertyAll(BorderSide(color: C.lineStrong)),
        shape: WidgetStatePropertyAll(shape),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: C.graphite, width: 560),
    dialogTheme: DialogThemeData(backgroundColor: C.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
    dataTableTheme: const DataTableThemeData(
      headingTextStyle: TextStyle(fontWeight: FontWeight.w700, color: C.muted, fontSize: 13),
      dataTextStyle: TextStyle(fontSize: 14, color: C.ink),
    ),
  );
}
