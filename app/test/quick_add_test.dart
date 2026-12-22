import 'package:cadence/models.dart';
import 'package:cadence/quick_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));
  final today = DateTime(2026, 12, 22); // mardi
  final projects = [Project.fromJson({'id': 7, 'name': 'Câblage Alasora', 'creator_id': 1, 'archived': 0})];
  final users = [User.fromJson({'id': 3, 'name': 'Rado Rakoto', 'email': 'r@t.mg', 'role': 'member', 'active': 1})];

  test('phrase complète', () {
    final q = parseQuick('Vérifier le switch demain 2h30 !haute #cablage @rado',
        today: today, projects: projects, users: users, canAssign: true);
    expect(q.title, 'Vérifier le switch');
    expect(q.due, '2026-12-23');
    expect(q.minutes, 150);
    expect(q.priority, 3);
    expect(q.projectId, 7);
    expect(q.assigneeId, 3);
    expect(q.warnings, isEmpty);
  });

  test('projet par un mot de son nom', () {
    expect(parseQuick('x #alasora', today: today, projects: projects).projectId, 7);
    expect(parseQuick('x #inconnu', today: today, projects: projects).warnings, isNotEmpty);
  });

  test('jours de la semaine et dates', () {
    expect(parseQuick('x vendredi', today: today).due, '2026-12-25');
    expect(parseQuick('x mardi', today: today).due, '2026-12-29', reason: 'le jour même passe à la semaine suivante');
    expect(parseQuick('x 15/01', today: today).due, '2027-01-15', reason: 'date passée : année suivante');
    expect(parseQuick('x 31/02', today: today).due, isNull);
    expect(parseQuick('x 31/02', today: today).title, 'x 31/02');
  });

  test('durées', () {
    expect(parseQuick('x 45min', today: today).minutes, 45);
    expect(parseQuick('x 1,5h', today: today).minutes, 90);
    expect(parseQuick('x 1j', today: today).minutes, 480);
  });

  test('un membre ne peut pas assigner', () {
    final q = parseQuick('x @rado', today: today, users: users);
    expect(q.assigneeId, isNull);
    expect(q.warnings.single, contains('responsable'));
  });
}
