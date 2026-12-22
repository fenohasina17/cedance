import 'package:cadence/api.dart';
import 'package:cadence/main.dart';
import 'package:cadence/models.dart';
import 'package:cadence/store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> task(int id, String title, {int prio = 2, String status = 'todo', String? due, int steps = 0, int done = 0}) => {
      'id': id, 'title': title, 'description': '', 'project_id': null, 'routine_id': null, 'assignee_id': 1, 'creator_id': 1,
      'priority': prio, 'status': status, 'progress': 0, 'minutes': 60, 'due': due, 'created_at': '2026-12-22T05:00:00Z',
      'done_at': null, 'comments': 0, 'files': 0, 'help': 0, 'steps': steps, 'steps_done': done, 'spent': 0,
    };

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('écran de connexion', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final s = AppState(await SharedPreferences.getInstance());
    await tester.pumpWidget(CadenceApp(state: s));
    expect(find.text('Connexion'), findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
  });

  testWidgets('écran de connexion sur iPhone (encoche, sans débordement)', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556); // iPhone 6,1 pouces
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 177, bottom: 102);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final s = AppState(await SharedPreferences.getInstance());
    await tester.pumpWidget(CadenceApp(state: s));
    expect(find.text('Connexion'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ma journée : tâches, étapes et ajout rapide', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final s = AppState(await SharedPreferences.getInstance());
    final today = DateTime.now().toIso8601String().substring(0, 10);
    s.api = Api('http://localhost', token: 'jeton');
    s.boot = Boot.fromJson({
      'me': {'id': 1, 'name': 'Hery Ra', 'email': 'f@t.mg', 'role': 'admin', 'active': 1, 'mail_on': 1, 'must_change': 0, 'timer': null},
      'mail': false, 'push': false, 'maxFile': 1048576, 'today': today,
      'users': [{'id': 1, 'name': 'Hery Ra', 'email': 'f@t.mg', 'role': 'admin', 'active': 1}],
      'projects': [], 'routines': [], 'help': [], 'notifs': [], 'unread': 0,
      'tasks': [task(1, 'Sauvegarde ERP', prio: 4, due: today, steps: 5, done: 2), task(2, 'Inventaire', status: 'doing')],
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.textContaining(RegExp(r'^(Bonjour|Bonsoir) Hery$')), findsOneWidget);
    expect(find.text('Sauvegarde ERP'), findsOneWidget);
    expect(find.text('2/5 étapes'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Vérifier le switch demain 2h !haute');
    await tester.pump();
    expect(find.text('Demain'), findsWidgets);
    expect(find.text('Priorité haute'), findsOneWidget);
  });
}
