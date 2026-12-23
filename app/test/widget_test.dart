import 'package:cadence/api.dart';
import 'package:cadence/main.dart';
import 'package:cadence/models.dart';
import 'package:cadence/screens/shell.dart';
import 'package:cadence/store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> task(int id, String title,
        {int prio = 2,
        String status = 'todo',
        String? due,
        int steps = 0,
        int done = 0}) =>
    {
      'id': id,
      'title': title,
      'description': '',
      'project_id': null,
      'routine_id': null,
      'assignee_id': 1,
      'creator_id': 1,
      'priority': prio,
      'status': status,
      'progress': 0,
      'minutes': 60,
      'due': due,
      'created_at': '2026-12-22T05:00:00Z',
      'done_at': null,
      'comments': 0,
      'files': 0,
      'help': 0,
      'steps': steps,
      'steps_done': done,
      'spent': 0,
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

  testWidgets('écran de connexion sur iPhone (encoche, sans débordement)',
      (tester) async {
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
      'me': {
        'id': 1,
        'name': 'Hery Ra',
        'email': 'f@t.mg',
        'role': 'admin',
        'active': 1,
        'mail_on': 1,
        'must_change': 0,
        'timer': null
      },
      'mail': false,
      'push': false,
      'maxFile': 1048576,
      'today': today,
      'users': [
        {
          'id': 1,
          'name': 'Hery Ra',
          'email': 'f@t.mg',
          'role': 'admin',
          'active': 1
        }
      ],
      'projects': [],
      'routines': [],
      'help': [],
      'notifs': [],
      'unread': 0,
      'tasks': [
        task(1, 'Sauvegarde ERP', prio: 4, due: today, steps: 5, done: 2),
        task(2, 'Inventaire', status: 'doing')
      ],
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.textContaining(RegExp(r'^(Bonjour|Bonsoir) Hery$')),
        findsOneWidget);
    expect(find.text('Sauvegarde ERP'), findsOneWidget);
    expect(find.text('2/5 étapes'), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).first, 'Vérifier le switch demain 2h !haute');
    await tester.pump();
    expect(find.text('Demain'), findsWidgets);
    expect(find.text('Priorité haute'), findsOneWidget);
  });

  testWidgets('Guichet : demandes à trier, files d’attente et avis',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = 0);
    final s = await _guichetState();
    Shell.tab.value = 2;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('À trier · 1'), findsOneWidget);
    expect(find.text('L’imprimante n’imprime plus'), findsOneWidget);
    expect(find.text('Personne bloquée'), findsOneWidget);
    expect(find.textContaining('capture.png'), findsOneWidget);
    expect(find.text('Rado Be'), findsOneWidget,
        reason: 'file d’attente de Rado');
    expect(
        find.textContaining(RegExp(
            r'Bao \(Comptabilité\) · prévue (aujourd’hui|demain) vers \d+ h')),
        findsOneWidget);
    expect(find.text('5,0 / 5'), findsOneWidget);
    expect(find.text('« Merci, très rapide ! »'), findsOneWidget);
    expect(
        find.text(
            'http://localhost/guichet\nSans compte : ils décrivent le problème, puis voient qui s’en occupe et l’heure prévue.'),
        findsOneWidget);
    await tester.tap(find.text('Attribuer…'));
    await tester.pumpAndSettle();
    expect(find.text('Attribuer la demande'), findsOneWidget);
    expect(find.text('Durée prévue'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clore sans suite'));
    await tester.pumpAndSettle();
    expect(find.text('Message au demandeur'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Délais : retard, risque, rappel des délais et badge sur la tâche',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = 0);
    final s = await _guichetState();
    Shell.tab.value = 2;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Délai dépassé'), findsOneWidget,
        reason: 'demande à trier non prise à temps');
    expect(find.text('1 en retard'), findsOneWidget);
    expect(find.text('Prévue hors délai'), findsOneWidget,
        reason: 'l’heure prévue dépasse le délai de résolution');
    expect(find.text('Délais de traitement'), findsOneWidget);
    expect(find.text('prise en charge en 1 h · réglée en 4 h'), findsOneWidget);
    Shell.tab.value = 0;
    await tester.pump();
    expect(find.textContaining(RegExp(r'^À régler avant \d+ h')), findsOneWidget,
        reason: 'badge sur la tâche quand le délai presse');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Modèles : aucun modèle, les modèles proposés sont offerts',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = 0);
    final s = await _guichetState();
    Shell.tab.value = 3;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Modèles de procédures'), findsOneWidget);
    expect(find.text('Ajouter les modèles proposés'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Modèles : utiliser un modèle pré-remplit la tâche et ses étapes',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = 0);
    final s = await _guichetState(templates: [
      {
        'id': 7,
        'title': 'Arrivée d’un employé',
        'description': 'Nom et service dans la description.',
        'priority': 3,
        'minutes': 120,
        'creator_id': 1,
        'steps': ['Créer le compte', 'Préparer le poste', 'Créer l’accès Odoo'],
      }
    ]);
    Shell.tab.value = 3;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Arrivée d’un employé'), findsOneWidget);
    expect(find.textContaining('3 étapes · '), findsOneWidget);
    expect(find.textContaining('priorité haute'), findsOneWidget);

    await tester.tap(find.text('Utiliser'));
    await tester.pumpAndSettle();
    expect(find.text('Partir d’un modèle'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Arrivée d’un employé'), findsOneWidget,
        reason: 'le titre vient du modèle');
    expect(find.text('3 étapes à cocher'), findsOneWidget);
    await tester.tap(find.byTooltip('Retirer cette étape').first);
    await tester.pump();
    expect(find.text('2 étapes à cocher'), findsOneWidget);
    expect(find.text('Créer le compte'), findsNothing);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Modifier le modèle'));
    await tester.pumpAndSettle();
    expect(find.text('Modifier le modèle'), findsOneWidget);
    expect(find.text('3 étapes : l’avancement de la tâche suivra les étapes cochées.'), findsOneWidget);
    expect(find.text('Supprimer'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Guichet sur téléphone : cinq onglets, compte dans l’avatar',
      (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 177, bottom: 102);
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = 0);
    final s = await _guichetState();
    Shell.tab.value = 2;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(find.text('Compte'), findsNothing);
    expect(find.byTooltip('Mon compte'), findsOneWidget);
    expect(find.text('Je m’en occupe'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('Se déconnecter'), findsOneWidget);
  });
}

Future<AppState> _guichetState({List<Map<String, dynamic>> templates = const []}) async {
  SharedPreferences.setMockInitialValues({});
  final s = AppState(await SharedPreferences.getInstance());
  final now = DateTime.now();
  final today = now.toIso8601String().substring(0, 10);
  String iso(Duration d) => now.subtract(d).toUtc().toIso8601String();
  String later(Duration d) => now.add(d).toUtc().toIso8601String();
  Map<String, dynamic> req(
          int id, String name, String title, Map<String, dynamic> more) =>
      {
        'id': id,
        'name': name,
        'email': '${name.toLowerCase()}@t.mg',
        'place': 'Comptabilité',
        'category': 'imprimante',
        'category_label': 'Imprimante',
        'title': title,
        'details': '',
        'urgency': 2,
        'state': 'new',
        'task_id': null,
        'planned_at': null,
        'note': null,
        'solved': null,
        'reopened': 0,
        'created_at': iso(const Duration(minutes: 20)),
        'updated_at': iso(const Duration(minutes: 5)),
        'default_minutes': 30,
        'ahead': null,
        'eta': null,
        'manual': false,
        'waiting': null,
        'files': [],
        'feedback': [],
        'assignee_id': null,
        'task_status': null,
        ...more,
      };
  s.api = Api('http://localhost', token: 'jeton');
  s.boot = Boot.fromJson({
    'me': {
      'id': 1,
      'name': 'Hery Ra',
      'email': 'f@t.mg',
      'role': 'admin',
      'active': 1,
      'mail_on': 1,
      'must_change': 0,
      'timer': null
    },
    'mail': true,
    'push': false,
    'maxFile': 1048576,
    'today': today,
    'users': [
      {
        'id': 1,
        'name': 'Hery Ra',
        'email': 'f@t.mg',
        'role': 'admin',
        'active': 1
      },
      {
        'id': 2,
        'name': 'Rado Be',
        'email': 'r@t.mg',
        'role': 'member',
        'active': 1
      },
    ],
    'projects': [],
    'routines': [],
    'help': [],
    'notifs': [],
    'unread': 0,
    'tasks': [task(5, 'Écran qui clignote', due: today)],
    'templates': templates,
    'guichet': {
      'name': 'Service informatique',
      'url': 'http://localhost/guichet',
      'delais': [
        {'priority': 4, 'take': '1 h', 'fix': '4 h'},
        {'priority': 3, 'take': '4 h', 'fix': '1 j'},
        {'priority': 2, 'take': '1 j', 'fix': '3 j'},
        {'priority': 1, 'take': '2 j', 'fix': '5 j'},
      ],
    },
    'requests': [
      req(3, 'Alice', 'L’imprimante n’imprime plus', {
        'urgency': 3,
        'waiting': 0,
        'details': 'Bourrage papier au 2e étage.',
        'sla': {
          'priority': 3,
          'take_by': iso(const Duration(minutes: 5)),
          'fix_by': later(const Duration(hours: 3)),
          'take': 'late',
          'fix': 'pending',
          'late': true,
        },
        'files': [
          {
            'id': '0b9f7d5e-0000-4000-8000-000000000001',
            'name': 'capture.png',
            'size': 2048
          }
        ],
      }),
      req(2, 'Bao', 'Écran qui clignote', {
        'state': 'taken',
        'task_id': 5,
        'assignee_id': 2,
        'task_status': 'todo',
        'ahead': 0,
        'eta': later(const Duration(minutes: 40)),
        // Délai de résolution dans 20 min, mais la file la prévoit dans 40 min.
        'sla': {
          'priority': 2,
          'take_by': iso(const Duration(minutes: 10)),
          'fix_by': later(const Duration(minutes: 20)),
          'take': 'met',
          'fix': 'soon',
          'late': false,
        },
      }),
      req(1, 'Cyn', 'Mot de passe bloqué', {
        'state': 'taken',
        'task_id': 4,
        'assignee_id': 2,
        'task_status': 'done',
        'solved': 1,
        'feedback': [
          {
            'id': 1,
            'solved': 1,
            'rating': 5,
            'comment': 'Merci, très rapide !',
            'assignee_id': 2,
            'created_at': iso(const Duration(hours: 1))
          }
        ],
      }),
    ],
  });
  return s;
}
