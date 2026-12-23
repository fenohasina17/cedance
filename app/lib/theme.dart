import 'package:material_ui/material_ui.dart';

/// Couleurs reprises de l'application web : prune, corail pour l'urgent.
class Brand {
  static const side = Color(0xFF4A1D3F);
  static const sideDark = Color(0xFF2B1326);
  static const accent = Color(0xFF7A2A66);
  static const accentDark = Color(0xFFE39ACD);
  static const coral = Color(0xFFFF5A36);
  static const peach = Color(0xFFFFB8A3);
  static const hot = Color(0xFFC9330F);
  static const hotDark = Color(0xFFFF8A6B);
  static const ok = Color(0xFF1F6B45);
  static const okDark = Color(0xFF7FD0A5);
}

/// Couleur de la bande de priorité : corail urgente, ambre haute, violet normale, gris basse.
Color prioColor(int p) => switch (p) {
      4 => const Color(0xFFD85A30),
      3 => const Color(0xFFBA7517),
      2 => const Color(0xFF7F77DD),
      _ => const Color(0xFFB3B3B3),
    };

extension BrandColors on ColorScheme {
  bool get _dark => brightness == Brightness.dark;
  Color get hot => _dark ? Brand.hotDark : Brand.hot;
  Color get hotBg => _dark ? const Color(0xFF4A2018) : const Color(0xFFFFE9E2);
  Color get ok => _dark ? Brand.okDark : Brand.ok;
  Color get warn => _dark ? const Color(0xFFF2C46B) : const Color(0xFF8A5300);
  Color get warnBg => _dark ? const Color(0xFF3D2E12) : const Color(0xFFFFF1D6);
  Color get side => _dark ? Brand.sideDark : Brand.side;
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: Brand.accent,
    brightness: b,
    primary: dark ? Brand.accentDark : Brand.accent,
    surface: dark ? const Color(0xFF1A1218) : Colors.white,
  );
  final border = OutlineInputBorder(borderRadius: BorderRadius.circular(8));
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    inputDecorationTheme: InputDecorationTheme(border: border, isDense: true),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: dark ? const Color(0xFF2D2029) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: dark ? const Color(0xFF3D2C38) : const Color(0xFFE6DBE2)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    ),
    dividerTheme: DividerThemeData(color: dark ? const Color(0xFF3D2C38) : const Color(0xFFE6DBE2)),
  );
}
