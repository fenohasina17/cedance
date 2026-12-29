import 'package:cadence/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Contraste WCAG entre deux couleurs : 4,5 pour du texte courant, 3 pour un grand texte ou un graphique.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return ((la > lb ? la : lb) + .05) / ((la > lb ? lb : la) + .05);
}

void main() {
  for (final b in Brightness.values) {
    test('Design plat, mode ${b == Brightness.dark ? 'sombre' : 'clair'} : texte lisible, aucune ombre', () {
      final t = buildTheme(b);
      final cs = t.colorScheme;
      for (final (name, fg, bg) in [
        ('texte sur le fond', cs.onSurface, t.scaffoldBackgroundColor),
        ('texte sur une tuile', cs.onSurface, cs.tile),
        ('texte secondaire sur une tuile', cs.onSurfaceVariant, cs.tile),
        ('texte secondaire sur le fond', cs.onSurfaceVariant, t.scaffoldBackgroundColor),
        ('texte secondaire sur une étiquette', cs.onSurfaceVariant, cs.surfaceContainerHighest),
        ('couleur principale sur une tuile', cs.primary, cs.tile),
        ('texte sur un bouton plein', cs.onPrimary, cs.primary),
        ('urgent sur une tuile', cs.hot, cs.tile),
        ('urgent sur son fond', cs.hot, cs.hotBg),
        ('réussi sur une tuile', cs.ok, cs.tile),
        ('texte blanc sur le bandeau', Colors.white, cs.side),
        ('texte sur un encadré neutre', cs.onSurface, cs.soft),
        ('texte secondaire sur un encadré neutre', cs.onSurfaceVariant, cs.soft),
        ('texte sur un encadré prune', cs.onSurface, cs.accentSoft),
        ('texte secondaire sur un encadré prune', cs.onSurfaceVariant, cs.accentSoft),
        ('couleur principale sur un encadré prune', cs.primary, cs.accentSoft),
        ('alerte sur son fond', cs.warn, cs.warnBg),
      ]) {
        expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: name);
      }
      expect(t.cardTheme.elevation, 0);
      expect(t.appBarTheme.scrolledUnderElevation, 0);
      expect(t.navigationBarTheme.elevation, 0);
      expect(t.floatingActionButtonTheme.elevation, 0);
      expect(t.dialogTheme.elevation, 0);
      expect(t.bottomSheetTheme.modalElevation, 0);
      expect(t.popupMenuTheme.elevation, 0);
      expect(t.datePickerTheme.elevation, 0);
      expect(t.timePickerTheme.elevation, 0);
      // Titres alignés à gauche partout, y compris sur iPhone et Mac.
      expect(t.appBarTheme.centerTitle, isFalse);
    });
  }

  test('Aplats francs des grandes tuiles et pastilles des membres : texte blanc lisible', () {
    for (final c in [Flat.plum, Flat.coral, Flat.violet, Flat.green, Flat.blue, Flat.teal, Flat.amber, ...Flat.people]) {
      expect(contrast(Colors.white, c), greaterThanOrEqualTo(4.5), reason: '$c');
    }
  });

  test('Code couleur des priorités inchangé', () {
    expect(prioColor(4), const Color(0xFFD85A30));
    expect(prioColor(3), const Color(0xFFBA7517));
    expect(prioColor(2), const Color(0xFF7F77DD));
    expect(prioColor(1), const Color(0xFFB3B3B3));
  });
}
