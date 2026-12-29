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

  /// Run (maintenir) et Build (projets), comme dans le rapport de la semaine.
  static const run = Color(0xFF7F77DD);
  static const build = Color(0xFFD85A30);
}

/// Design plat : aplats de couleur, aucune ombre ni dégradé, mêmes coins et mêmes espacements partout.
class Flat {
  /// Coins des tuiles, cartes, panneaux et fenêtres.
  static const radius = 14.0;

  /// Coins des boutons, champs et petits éléments.
  static const radiusSmall = 10.0;

  /// Espace entre deux tuiles, et marge intérieure d'une tuile.
  static const gap = 12.0;
  static const pad = 16.0;

  /// Aplats francs des grandes tuiles, avec un texte blanc lisible (contraste d'au moins 5:1),
  /// les mêmes en mode clair et en mode sombre.
  static const plum = Color(0xFF7A2A66);
  static const coral = Color(0xFFC9330F);
  static const violet = Color(0xFF5B4FC4);
  static const green = Color(0xFF1F6B45);
  static const blue = Color(0xFF2F5DA8);
  static const teal = Color(0xFF0F6E73);
  static const amber = Color(0xFF8A5300);

  /// Couleur stable de chaque membre (pastille aux initiales).
  static const people = [plum, blue, green, violet, teal, amber, coral];
  static Color person(int id) => people[id.abs() % people.length];

  static BorderRadius get r => BorderRadius.circular(radius);
  static BorderRadius get rSmall => BorderRadius.circular(radiusSmall);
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

  /// Fond des tuiles et des cartes, posées à plat sur le fond de l'écran.
  Color get tile => _dark ? const Color(0xFF241C22) : Colors.white;

  /// Aplat neutre pour un encadré posé sur une tuile ou dans une fenêtre (code, aperçu, étapes).
  Color get soft => _dark ? const Color(0xFF2E252C) : const Color(0xFFF2EEF1);

  /// Aplat prune clair pour un encadré qui attire l'œil sans alarmer (conseil, solution, garde).
  Color get accentSoft => _dark ? const Color(0xFF3A2034) : const Color(0xFFF6E4F0);
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final canvas = dark ? const Color(0xFF120E11) : const Color(0xFFF2EEF1);
  final tile = dark ? const Color(0xFF241C22) : Colors.white;
  final line = dark ? const Color(0xFF3A2F37) : const Color(0xFFE2D9DF);
  final scheme = ColorScheme.fromSeed(
    seedColor: Brand.accent,
    brightness: b,
    primary: dark ? Brand.accentDark : Brand.accent,
    onPrimary: dark ? const Color(0xFF45113A) : Colors.white,
    primaryContainer: dark ? const Color(0xFF5E2350) : const Color(0xFFF6DDEE),
    onPrimaryContainer: dark ? const Color(0xFFFFD7F0) : const Color(0xFF3D0B32),
    surface: canvas,
    onSurface: dark ? const Color(0xFFF1E9EE) : const Color(0xFF1D181C),
    onSurfaceVariant: dark ? const Color(0xFFBDB0B8) : const Color(0xFF5B5059),
    surfaceContainerLowest: tile,
    surfaceContainerLow: dark ? const Color(0xFF1B1519) : const Color(0xFFE9E3E7),
    surfaceContainer: tile,
    surfaceContainerHigh: tile,
    surfaceContainerHighest: dark ? const Color(0xFF352B32) : const Color(0xFFE9E2E7),
    outlineVariant: line,
    surfaceTint: Colors.transparent,
  );
  final small = RoundedRectangleBorder(borderRadius: Flat.rSmall);
  final big = RoundedRectangleBorder(borderRadius: Flat.r);
  // Menus et listes déroulantes : un trait fin au lieu d'une ombre.
  final floating = RoundedRectangleBorder(borderRadius: Flat.rSmall, side: BorderSide(color: line));
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: b);
  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    shadowColor: Colors.transparent,
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.3),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: canvas,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      // Titre à gauche sur toutes les pages et tous les systèmes, comme sur les onglets.
      centerTitle: false,
      // Taille explicite : le style de la barre ne reçoit pas les tailles de la typographie.
      titleTextStyle: TextStyle(fontSize: 22, height: 1.27, fontWeight: FontWeight.w800, color: scheme.onSurface, letterSpacing: -.2),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: dark ? const Color(0xFF2E252C) : const Color(0xFFF2EEF1),
      border: OutlineInputBorder(borderRadius: Flat.rSmall, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: Flat.rSmall, borderSide: BorderSide(color: line)),
      focusedBorder: OutlineInputBorder(borderRadius: Flat.rSmall, borderSide: BorderSide(color: scheme.primary, width: 2)),
      errorBorder: OutlineInputBorder(borderRadius: Flat.rSmall, borderSide: BorderSide(color: scheme.error)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: Flat.rSmall, borderSide: BorderSide(color: scheme.error, width: 2)),
    ),
    cardTheme: CardThemeData(elevation: 0, margin: EdgeInsets.zero, color: tile, surfaceTintColor: Colors.transparent, shape: big),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(0, 44), elevation: 0, shape: small)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), shape: small, side: BorderSide(color: line, width: 1.5)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ElevatedButton.styleFrom(elevation: 0, shape: small)),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: small)),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      shape: big,
    ),
    chipTheme: ChipThemeData(
      elevation: 0,
      pressElevation: 0,
      showCheckmark: false,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      backgroundColor: scheme.surfaceContainerHighest,
      selectedColor: scheme.primary,
      // Le texte d'une puce choisie passe en blanc sur l'aplat prune.
      labelStyle: TextStyle(
          fontWeight: FontWeight.w600, color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface)),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 18),
    ),
    navigationBarTheme: NavigationBarThemeData(
      elevation: 0,
      backgroundColor: tile,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: small,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? scheme.onSurface : scheme.onSurfaceVariant)),
    ),
    navigationRailTheme: NavigationRailThemeData(elevation: 0, indicatorShape: small),
    dialogTheme: DialogThemeData(elevation: 0, backgroundColor: tile, surfaceTintColor: Colors.transparent, shape: big),
    bottomSheetTheme: BottomSheetThemeData(
      elevation: 0,
      modalElevation: 0,
      backgroundColor: tile,
      modalBackgroundColor: tile,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Flat.radius))),
    ),
    popupMenuTheme: PopupMenuThemeData(elevation: 0, color: tile, surfaceTintColor: Colors.transparent, shape: floating),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(tile),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(floating),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(tile),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(floating),
      ),
    ),
    snackBarTheme: SnackBarThemeData(elevation: 0, shape: small),
    // Boutons à segments (statut, type de tâche) : le choix est un aplat prune, les autres un simple trait.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
        side: BorderSide(color: line, width: 1.5),
        shape: small,
      ),
    ),
    // Listes dépliables : pas de trait qui apparaît en les ouvrant.
    expansionTileTheme: const ExpansionTileThemeData(shape: Border(), collapsedShape: Border()),
    tabBarTheme: TabBarThemeData(dividerColor: line, indicatorSize: TabBarIndicatorSize.label),
    datePickerTheme: DatePickerThemeData(elevation: 0, backgroundColor: tile, surfaceTintColor: Colors.transparent, shape: big),
    timePickerTheme: TimePickerThemeData(elevation: 0, backgroundColor: tile, shape: big),
    checkboxTheme: CheckboxThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5))),
    badgeTheme: BadgeThemeData(backgroundColor: Brand.hot, textColor: Colors.white),
    tooltipTheme: TooltipThemeData(decoration: BoxDecoration(color: dark ? const Color(0xFFE9E2E7) : const Color(0xFF2B2229), borderRadius: Flat.rSmall)),
    progressIndicatorTheme: ProgressIndicatorThemeData(linearTrackColor: scheme.surfaceContainerHighest, linearMinHeight: 6),
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    listTileTheme: const ListTileThemeData(shape: RoundedRectangleBorder()),
  );
}
