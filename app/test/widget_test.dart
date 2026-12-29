import 'dart:convert';

import 'package:cadence/api.dart';
import 'package:cadence/format.dart';
import 'package:cadence/main.dart';
import 'package:cadence/labels.dart';
import 'package:cadence/mentions.dart';
import 'package:cadence/models.dart';
import 'package:cadence/screens/dashboard.dart';
import 'package:cadence/screens/forms.dart';
import 'package:cadence/screens/point.dart';
import 'package:cadence/screens/report.dart';
import 'package:cadence/screens/shell.dart';
import 'package:cadence/screens/solutions.dart' show solutionHint;
import 'package:cadence/store.dart';
import 'package:cadence/widgets.dart' show openTask;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
    addTearDown(() => Shell.tab.value = Shell.home);
    Shell.tab.value = Shell.day;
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
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    Shell.tab.value = Shell.guichet;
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
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    Shell.tab.value = Shell.guichet;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Délai dépassé'), findsOneWidget,
        reason: 'demande à trier non prise à temps');
    expect(find.text('1 en retard'), findsOneWidget);
    expect(find.text('Prévue hors délai'), findsOneWidget,
        reason: 'l’heure prévue dépasse le délai de résolution');
    expect(find.text('Délais de traitement'), findsOneWidget);
    expect(find.text('prise en charge en 1 h · réglée en 4 h'), findsOneWidget);
    Shell.tab.value = Shell.day;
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
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    Shell.tab.value = Shell.projects;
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
    addTearDown(() => Shell.tab.value = Shell.home);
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
    Shell.tab.value = Shell.projects;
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
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    Shell.tab.value = Shell.guichet;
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

  testWidgets('Parc : liste, recherche, filtres, fiche et nouvelle intervention',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    s.api = _fakeApi((r) => switch (r.url.path) {
          '/api/assets' => {'assets': _assets()},
          '/api/assets/1' => {
              'asset': _assets().first,
              'tasks': [
                {'id': 7, 'title': 'Batterie à changer', 'status': 'doing', 'priority': 2, 'assignee_id': 1, 'created_at': '2026-12-20T06:00:00Z'},
                {'id': 6, 'title': 'Écran qui clignote', 'status': 'done', 'priority': 3, 'assignee_id': 1, 'created_at': '2026-11-02T06:00:00Z', 'done_at': '2026-11-03T06:00:00Z'},
              ],
            },
          _ => null,
        });
    Shell.tab.value = Shell.parc;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    expect(find.text('Parc informatique'), findsOneWidget);
    expect(find.text('2 matériels · 1 en réparation · 1 garantie à surveiller'), findsOneWidget);
    expect(find.text('PC-10 · Dell Latitude 5440'), findsOneWidget);
    expect(find.text('Mamy Rakoto · Siège'), findsOneWidget);
    expect(find.textContaining('Garantie jusqu’au '), findsOneWidget);
    expect(find.text('1 en cours'), findsOneWidget);
    expect(find.text('En réparation'), findsOneWidget);
    expect(find.text('OLD-1'), findsNothing, reason: 'le matériel retiré est caché');
    expect(find.text('Retirés (1)'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'mamy');
    await tester.pump();
    expect(find.text('PC-10 · Dell Latitude 5440'), findsOneWidget);
    expect(find.text('IMP-1 · HP LaserJet'), findsNothing);
    await tester.tap(find.byTooltip('Effacer'));
    await tester.pump();
    await tester.tap(find.text('Imprimante (1)'));
    await tester.pump();
    expect(find.text('IMP-1 · HP LaserJet'), findsOneWidget);
    expect(find.text('PC-10 · Dell Latitude 5440'), findsNothing);
    await tester.tap(find.text('Retirés (1)'));
    await tester.tap(find.text('Tout'));
    await tester.pump();
    expect(find.text('OLD-1'), findsOneWidget);
    await tester.tap(find.text('Retirés (1)'));
    await tester.pump();

    await tester.tap(find.text('PC-10 · Dell Latitude 5440'));
    await tester.pumpAndSettle();
    expect(find.text('Interventions (2)'), findsOneWidget);
    expect(find.text('Batterie à changer'), findsOneWidget);
    expect(find.text('SN123'), findsOneWidget);
    await tester.tap(find.text('Nouvelle intervention'));
    await tester.pumpAndSettle();
    expect(find.text('Matériel concerné (facultatif)'), findsOneWidget);
    expect(find.text('PC-10 · Dell Latitude 5440'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Parc : matériel rattaché à une tâche, retrait depuis la fiche',
      (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await _guichetState();
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
      return switch (r.url.path) {
        '/api/tasks/7' => {
            'task': {...task(7, 'Batterie à changer'), 'asset_id': 1},
            'can': {'own': true, 'work': true, 'help': true},
            'asset': _assets().first,
            'spent': 0,
          },
        '/api/boot' => null,
        _ => {'ok': true},
      };
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    openTask(tester.element(find.byType(Shell)), 7);
    await tester.pumpAndSettle();
    expect(find.text('PC-10 · Dell Latitude 5440 · Mamy Rakoto'), findsOneWidget);
    await tester.tap(find.byTooltip('Retirer le matériel'));
    await tester.pumpAndSettle();
    expect(sent, contains('PATCH /api/tasks/7 {"asset_id":null}'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Base de connaissances : recherche des solutions et ouverture de la tâche', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    final asked = <String>[];
    final all = _solutions();
    s.api = _fakeApi((r) {
      switch (r.url.path) {
        case '/api/solutions':
          final q = r.url.queryParameters['q'] ?? '';
          asked.add(q);
          return {'solutions': all.where((x) => (x['title'] as String).toLowerCase().contains(q)).toList(), 'total': all.length};
        case '/api/tasks/21':
          return {'task': {...task(21, 'Licence Odoo refusée sur la caisse 1', status: 'done'), 'solution': all.first['solution']}, 'can': {'own': true, 'work': true, 'help': true}, 'spent': 0};
        case '/api/boot':
          return null;
      }
      return {'ok': true};
    });
    Shell.tab.value = Shell.team;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Base de connaissances'));
    await tester.pumpAndSettle();
    expect(find.text('2 solutions notées'), findsOneWidget);
    expect(find.text('Licence Odoo refusée sur la caisse 1'), findsOneWidget);
    expect(find.text('Rado Be · le 12 novembre 2026'), findsOneWidget);
    expect(find.text('Hery Ra · le 2 octobre 2026 · IMP-1'), findsOneWidget);

    // La recherche part au serveur après une courte pause de frappe.
    await tester.enterText(find.byType(TextField), 'odoo');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(asked.last, 'odoo');
    expect(find.text('1 solution trouvée'), findsOneWidget);
    expect(find.text('Imprimante tickets : bourrage papier'), findsNothing);
    await tester.enterText(find.byType(TextField), 'vpn');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Aucune solution ne correspond à « vpn ».'), findsOneWidget);
    await tester.tap(find.text('Tout afficher'));
    await tester.pumpAndSettle();
    expect(asked.last, '');
    expect(find.text('2 solutions notées'), findsOneWidget);

    await tester.tap(find.text('Licence Odoo refusée sur la caisse 1'));
    await tester.pumpAndSettle();
    expect(find.text('Solution'), findsOneWidget);
    expect(find.text('Réactiver l’abonnement dans Odoo › Paramètres, puis redémarrer la caisse.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tâche : solutions proches, noter la solution une fois terminée, la retirer', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await _guichetState();
    final sent = <String>[];
    var solution = '';
    s.api = _fakeApi((r) {
      if (r.method == 'PATCH') sent.add('${r.method} ${r.url.path} ${r.body}');
      if (r.method == 'PATCH' && r.url.path == '/api/tasks/8') solution = (jsonDecode(r.body) as Map)['solution'] as String;
      return switch (r.url.path) {
        '/api/tasks/7' => {
            'task': task(7, 'Licence Odoo bloquée sur la caisse 3'),
            'can': {'own': true, 'work': true, 'help': true},
            'similar': [_solutions().first],
            'spent': 0,
          },
        '/api/tasks/8' => {
            'task': {...task(8, 'Écran qui clignote', status: 'done'), 'solution': solution},
            'can': {'own': true, 'work': true, 'help': true},
            'spent': 0,
          },
        '/api/boot' => null,
        _ => {'ok': true},
      };
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    final shell = tester.element(find.byType(Shell));

    // Tâche en cours : la solution déjà trouvée pour un problème proche, sans question.
    openTask(shell, 7);
    await tester.pumpAndSettle();
    expect(find.text('Déjà résolu : une solution pour un problème proche'), findsOneWidget);
    expect(find.text('Réactiver l’abonnement dans Odoo › Paramètres, puis redémarrer la caisse.'), findsOneWidget);
    expect(find.text('Rado Be · le 12 novembre 2026'), findsOneWidget);
    expect(find.text('Comment l’avez-vous résolue ?'), findsNothing);
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();

    // Tâche terminée sans solution : la question, puis la solution enregistrée.
    openTask(shell, 8);
    await tester.pumpAndSettle();
    expect(find.text('Comment l’avez-vous résolue ?'), findsOneWidget);
    expect(find.textContaining('Déjà résolu'), findsNothing);
    await tester.tap(find.text('Enregistrer la solution'));
    await tester.pump();
    expect(find.text('Écrivez en une ligne ce qui a réglé le problème.'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.enterText(find.widgetWithText(TextField, solutionHint), '  Câble HDMI changé.  ');
    await tester.tap(find.text('Enregistrer la solution'));
    await tester.pumpAndSettle();
    expect(sent.last, 'PATCH /api/tasks/8 {"solution":"Câble HDMI changé."}');
    expect(find.text('Comment l’avez-vous résolue ?'), findsNothing);
    expect(find.text('Câble HDMI changé.'), findsOneWidget);

    await tester.tap(find.byTooltip('Modifier la solution'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(sent.last, 'PATCH /api/tasks/8 {"solution":""}');
    expect(find.text('Comment l’avez-vous résolue ?'), findsOneWidget, reason: 'la question revient');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mot de passe dans un message : avertir, puis Modifier, Masquer ou Envoyer quand même', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await _guichetState();
    final sent = <String>[];
    s.api = Api('http://test',
        token: 'jeton-de-test',
        client: MockClient((r) async {
          final json = {'content-type': 'application/json; charset=utf-8'};
          if (r.method == 'POST' && r.url.path == '/api/tasks/7/comments') {
            sent.add(r.body);
            final b = jsonDecode(r.body) as Map;
            if (b['secrets'] == null && '${b['body']}'.contains('Nas!2024')) {
              return http.Response(
                  jsonEncode({
                    'error': 'Ce texte semble contenir un mot de passe.',
                    'secret': {'kinds': ['un mot de passe'], 'preview': 'Identifiant admin, mot de passe : ••••••', 'maskable': true},
                  }),
                  422,
                  headers: json);
            }
            return http.Response('{"ok":true}', 200, headers: json);
          }
          final j = switch (r.url.path) {
            '/api/tasks/7' => {'task': task(7, 'Accès au NAS du magasin 2'), 'can': {'own': true, 'work': true, 'help': true}, 'spent': 0},
            _ => null,
          };
          return j == null
              ? http.Response('{"error":"Introuvable."}', 404, headers: json)
              : http.Response(jsonEncode(j), 200, headers: json);
        }));
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    openTask(tester.element(find.byType(Shell)), 7);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discussion'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Écrire un message · @ pour prévenir quelqu’un');

    // Le serveur repère un mot de passe : on prévient, avec l'extrait masqué, et rien n'est écrit.
    await tester.enterText(field, 'Identifiant admin, mot de passe : Nas!2024');
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Un mot de passe dans ce texte ?'), findsOneWidget);
    expect(find.text('Ce texte semble contenir un mot de passe.'), findsOneWidget);
    expect(find.text('Identifiant admin, mot de passe : ••••••'), findsOneWidget);
    expect(find.textContaining('gestionnaire de mots de passe'), findsOneWidget);
    // « Modifier » : le message reste à corriger, sans nouvel envoi.
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(find.text('Identifiant admin, mot de passe : Nas!2024'), findsOneWidget);

    // « Masquer et envoyer » : le même message repart avec secrets: mask, et le champ se vide.
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Masquer et envoyer'));
    await tester.pumpAndSettle();
    expect(sent.skip(1), ['{"body":"Identifiant admin, mot de passe : Nas!2024"}', '{"body":"Identifiant admin, mot de passe : Nas!2024","secrets":"mask"}']);
    expect(find.text('Le mot de passe a été masqué.'), findsOneWidget);
    expect(find.text('Identifiant admin, mot de passe : Nas!2024'), findsNothing);

    // « Envoyer quand même » : secrets: keep, sur cet envoi seulement.
    await tester.enterText(field, 'mdp : Nas!2024');
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Envoyer quand même'));
    await tester.pumpAndSettle();
    expect(sent.last, '{"body":"mdp : Nas!2024","secrets":"keep"}');
    await tester.enterText(field, 'Le mot de passe est dans le coffre.');
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect(sent.last, '{"body":"Le mot de passe est dans le coffre."}');
    expect(find.text('Un mot de passe dans ce texte ?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ma journée : en cochant une tâche, « Noter la solution » ouvre la question', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final s = await _guichetState(tasks: [task(9, 'Écran qui clignote', due: today)]);
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
      return r.url.path == '/api/boot' ? null : {'ok': true};
    });
    addTearDown(() => Shell.tab.value = Shell.home);
    Shell.tab.value = Shell.day;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(sent, ['PATCH /api/tasks/9 {"status":"done"}']);
    expect(find.text('Tâche terminée.'), findsOneWidget);
    await tester.tap(find.text('Noter la solution'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text('Comment l’avez-vous résolue ?')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Écran qui clignote')), findsOneWidget);
    expect(find.text('Retirer'), findsNothing);
    await tester.enterText(find.descendant(of: dialog, matching: find.byType(TextField)), 'Câble HDMI changé.');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent.last, 'PATCH /api/tasks/9 {"solution":"Câble HDMI changé."}');
    expect(find.text('Solution enregistrée.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Supervision : adresses à copier, mode d’emploi et nouvel outil', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    final sent = <String>[];
    final key = 'a1' * 20;
    s.api = _fakeApi((r) {
      if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
      return switch (r.url.path) {
        '/api/supervision' when r.method == 'GET' => {
            'sources': [
              {'id': 1, 'name': 'Sondes', 'kind': 'kuma', 'assignee_id': 2, 'active': true, 'last_at': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(), 'last_text': 'Tâche créée : Site boutique ne répond plus', 'url': 'http://cadence.local/api/hooks/$key', 'email': '$key@cadence.local', 'open': 1, 'total': 3},
              {'id': 2, 'name': 'Sauvegardes', 'kind': 'email', 'assignee_id': null, 'active': false, 'last_at': null, 'last_text': '', 'url': 'http://cadence.local/api/hooks/${'b2' * 20}', 'email': '${'b2' * 20}@cadence.local', 'open': 0, 'total': 0},
            ],
            'smtp': null,
          },
        '/api/boot' => null,
        _ => {'ok': true},
      };
    });
    Shell.tab.value = Shell.team;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supervision'));
    await tester.pumpAndSettle();

    expect(find.text('Sondes'), findsOneWidget);
    expect(find.text('http://cadence.local/api/hooks/$key'), findsOneWidget);
    expect(find.text('Tâches confiées à Rado Be'), findsOneWidget);
    expect(find.text('Reçu il y a 5 min : Tâche créée : Site boutique ne répond plus'), findsOneWidget);
    expect(find.text('1 tâche en cours'), findsOneWidget);
    // Source par e-mail : l'adresse e-mail, en pause, et la réception pas encore activée sur le serveur.
    expect(find.text('${'b2' * 20}@cadence.local'), findsOneWidget);
    expect(find.text('En pause'), findsOneWidget);
    expect(find.text('Tâches confiées au responsable'), findsOneWidget);
    expect(find.textContaining('SUPERVISION_SMTP_PORT=2525'), findsOneWidget);
    expect(find.text('Rien reçu pour l’instant.'), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.byTooltip('Copier l’adresse').first);
    await tester.pump();
    expect(copied, 'http://cadence.local/api/hooks/$key');
    expect(find.text('Adresse copiée.'), findsOneWidget);
    await tester.tap(find.text('Comment le brancher').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Type « Webhook », URL : l’adresse ci-dessus'), findsOneWidget);

    await tester.tap(find.text('Brancher un outil'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Grafana prod');
    await tester.tap(find.text('Uptime Kuma').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grafana / Prometheus').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Le responsable'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rado Be').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer l’adresse'));
    await tester.pumpAndSettle();
    expect(sent, contains('POST /api/supervision {"name":"Grafana prod","kind":"grafana","assignee_id":2,"oncall":true}'));
    expect(find.text('Brancher un outil'), findsOneWidget, reason: 'le dialogue est fermé');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Astreinte : bandeau de la personne de garde, semaines, remplacement et tour', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final now = DateTime.now();
    String utc(DateTime d) => d.toUtc().toIso8601String();
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1), 8);
    final next = DateTime(monday.year, monday.month, monday.day + 7, 8), after = DateTime(monday.year, monday.month, monday.day + 14, 8);
    final until = utc(now.add(const Duration(days: 3)));
    final s = await _guichetState(oncall: {'user_id': 1, 'until': until, 'swap': null, 'office': false});
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
      return switch (r.url.path) {
        '/api/astreinte' when r.method == 'GET' => {
            'office': {'label': 'du lundi au vendredi, de 8 h à 17 h', 'now': false},
            'config': {'users': [1, 2], 'day': 1, 'time': '08:00'},
            'now': {'user_id': 1, 'until': until, 'swap': null},
            'weeks': [
              {'from': utc(monday), 'to': utc(next), 'user_id': 1, 'swaps': [5]},
              {'from': utc(next), 'to': utc(after), 'user_id': 2, 'swaps': []},
            ],
            'swaps': [
              {'id': 5, 'user_id': 2, 'from_day': day(monday.add(const Duration(days: 2))), 'to_day': day(monday.add(const Duration(days: 3)))},
            ],
          },
        '/api/boot' => null,
        _ => {'ok': true},
      };
    });
    Shell.tab.value = Shell.day;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    // Ma journée : la personne de garde le voit d'abord.
    expect(find.textContaining(RegExp(r'^Vous êtes d’astreinte jusqu’(à|au) ')), findsOneWidget);
    expect(find.text('En ce moment, les alertes et les demandes urgentes vous sont envoyées.'), findsOneWidget);
    Shell.tab.value = Shell.team;
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^De garde : vous, jusqu’')), findsOneWidget);
    await tester.tap(find.text('Astreinte'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Hors des heures de bureau (du lundi au vendredi, de 8 h à 17 h), seule la personne de garde'), findsOneWidget);
    expect(find.text('Vous êtes de garde'), findsOneWidget);
    expect(find.text('En ce moment, les urgences vous sont envoyées.'), findsOneWidget);
    expect(find.text('Cette semaine'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\nRemplacement : Rado Be, du \S+ \d+ \S+ au ')), findsOneWidget);
    expect(find.text('Remplacements prévus'), findsOneWidget);

    // La semaine de Rado : Hery le remplace toute la semaine, de relève en relève.
    await tester.tap(find.byTooltip('Faire remplacer').last);
    await tester.pumpAndSettle();
    expect(find.text('Remplacer Rado Be'), findsOneWidget);
    expect(find.textContaining('La garde commence le premier jour à 8 h'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hery Ra').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent, contains('POST /api/astreinte/remplacements {"user_id":1,"from":"${day(next)}","to":"${day(next.add(const Duration(days: 6)))}"}'));

    // Le tour : Rado passe en premier, Hery reste de garde cette semaine.
    await tester.tap(find.text('Modifier le tour'));
    await tester.pumpAndSettle();
    expect(find.text('1. Hery Ra'), findsOneWidget);
    expect(find.text('2. Rado Be'), findsOneWidget);
    await tester.tap(find.byTooltip('Descendre').first);
    await tester.pumpAndSettle();
    expect(find.text('1. Rado Be'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent, contains('PATCH /api/astreinte {"users":[2,1],"day":1,"time":"08:00","current":1}'));

    await tester.tap(find.byTooltip('Supprimer le remplacement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(sent, contains('DELETE /api/astreinte/remplacements/5 '));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tâche née d’une alerte : badge « Rétabli » et carte de l’alerte', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final s = await _guichetState(
        tasks: [task(9, 'Site boutique ne répond plus', prio: 4, due: today), task(10, 'Disque plein sur srv-erp', prio: 3, due: today)],
        alerts: [{'task': 9, 'resolved': 1}, {'task': 10, 'resolved': 0}]);
    s.api = _fakeApi((r) => switch (r.url.path) {
          '/api/tasks/9' => {
              'task': task(9, 'Site boutique ne répond plus', prio: 4, due: today),
              'can': {'own': true, 'work': true, 'help': true},
              'alert': {'source': 'Sondes', 'kind': 'kuma', 'count': 3, 'created_at': '2026-12-23T00:12:00Z', 'last_at': '2026-12-23T00:40:00Z', 'resolved_at': '2026-12-23T00:45:00Z'},
              'spent': 0,
            },
          '/api/boot' => null,
          _ => {'ok': true},
        });
    addTearDown(() => Shell.tab.value = Shell.home);
    Shell.tab.value = Shell.day;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    expect(find.text('Rétabli'), findsOneWidget);
    expect(find.text('Supervision'), findsOneWidget, reason: 'alerte en cours sur le disque');
    await tester.tap(find.text('Site boutique ne répond plus'));
    await tester.pumpAndSettle();
    expect(find.text('Alerte de « Sondes »'), findsOneWidget);
    expect(find.text('Uptime Kuma'), findsOneWidget);
    expect(find.textContaining('3 fois, la dernière le '), findsOneWidget);
    expect(find.textContaining(': vérifiez, puis terminez la tâche.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tableau sur téléphone : recherche, bouton Filtres, panneau et puces des filtres actifs', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 177, bottom: 102);
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState(tasks: _boardTasks());
    Shell.tab.value = Shell.board;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    // Une seule ligne : la recherche et le bouton « Filtres », pas de listes déroulantes.
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Filtres'), findsOneWidget);
    expect(tester.getCenter(find.byType(TextField)).dy, moreOrLessEquals(tester.getCenter(find.text('Filtres')).dy, epsilon: 2));
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Moi'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Rado Be'), findsOneWidget);
    expect(find.text('Voir 3 tâches'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Urgente'));
    await tester.pump();
    expect(find.text('Voir 1 tâche'), findsOneWidget, reason: 'le nombre suit le filtre');
    await tester.tap(find.text('Voir 1 tâche'));
    await tester.pumpAndSettle();
    expect(find.text('Filtres · 1'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Urgente'), findsOneWidget);
    expect(find.text('1 tâche sur 3'), findsOneWidget);
    expect(find.text('Serveur ERP en panne'), findsOneWidget);
    expect(find.text('Imprimante bloquée'), findsNothing);
    expect(s.filterPrio, '4', reason: 'filtre gardé pour le prochain lancement');
    await tester.tap(find.byTooltip('Retirer le filtre priorité'));
    await tester.pump();
    expect(find.text('Imprimante bloquée'), findsOneWidget);
    expect(find.text('Filtres'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'licence');
    await tester.pump();
    expect(find.text('1 tâche sur 3'), findsOneWidget);
    expect(find.text('Licence antivirus'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'rien de tel');
    await tester.pump();
    expect(find.text('Aucune tâche ne correspond à cette recherche.'), findsOneWidget);
    await tester.tap(find.text('Tout afficher'));
    await tester.pump();
    expect(find.text('Imprimante bloquée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tableau : alerte quand un membre a plus de 3 tâches en cours, et message en en commençant une de trop', (tester) async {
    tester.view.physicalSize = const Size(768, 1024);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final rado = [for (var i = 1; i <= 4; i++) {...task(10 + i, 'Câblage salle $i', status: 'doing'), 'assignee_id': 2}];
    final mine = [task(21, 'Serveur ERP', status: 'doing'), task(22, 'Sauvegarde NAS', status: 'doing'), task(23, 'Licence antivirus')];
    final s = await _guichetState(tasks: [...rado, ...mine], wip: 3);
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method == 'PATCH') sent.add('${r.url.path} ${r.body}');
      return switch (r.url.path) {
        '/api/tasks/23' when r.method == 'PATCH' => {'ok': true, 'task': 23, 'wip': {'user_id': 1, 'name': 'Hery Ra', 'count': 3 + 1, 'limit': 3}},
        '/api/tasks/23' => {'task': task(23, 'Licence antivirus'), 'can': {'own': true, 'work': true, 'help': true}, 'spent': 0},
        '/api/boot' => null,
        _ => {'ok': true},
      };
    });
    Shell.tab.value = Shell.board;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();

    // Rado en a 4 pour une limite de 3 : l'alerte le nomme ; Hery, avec 2, n'y est pas.
    expect(find.text('Trop de tâches en cours'), findsOneWidget);
    expect(find.textContaining('Limite : 3 par personne.'), findsOneWidget);
    expect(find.text('Rado · 4 en cours'), findsOneWidget);
    expect(find.textContaining('Vous ·'), findsNothing);
    // Toucher son nom montre ses tâches.
    await tester.tap(find.text('Rado · 4 en cours'));
    await tester.pumpAndSettle();
    expect(s.filterWho, '2');
    expect(find.text('Serveur ERP'), findsNothing);
    expect(find.text('Câblage salle 1'), findsOneWidget);
    s.setFilter('who', '');
    await tester.pump();

    // Commencer une tâche de trop : le serveur le dit, l'application le répète, sans bloquer.
    openTask(tester.element(find.byType(Shell)), 23);
    await tester.pumpAndSettle();
    await tester.tap(find.text('En cours').last);
    await tester.pumpAndSettle();
    expect(sent.last, '/api/tasks/23 {"status":"doing"}');
    expect(find.text('Vous avez maintenant 4 tâches en cours, pour une limite de 3. Terminez-en une avant d’en commencer une autre.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tableau : pas de limite, pas d’alerte', (tester) async {
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState(tasks: [for (var i = 1; i <= 5; i++) task(i, 'Tâche $i', status: 'doing')]);
    Shell.tab.value = Shell.board;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Tâche 1'), findsOneWidget);
    expect(find.text('Trop de tâches en cours'), findsNothing);
  });

  testWidgets('Rapport : objectif Build, atteint ou non, et il manque combien', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final s = await _guichetState();
    Map<String, dynamic> line(String name, int run, int build, {int? id}) => {
          'id': id, 'name': name, 'done': 2, 'run_done': 1, 'build_done': 1, 'planned': 120, 'spent': run + build,
          'run_spent': run, 'build_spent': build, 'late': 0, 'rated': 0, 'satisfaction': null,
          'build_share': run + build == 0 ? null : (build * 100 / (run + build)).round(),
        };
    var totals = line('Total', 1200, 300);
    s.api = _fakeApi((r) => switch (r.url.path) {
          '/api/report' => {
              'from': r.url.queryParameters['from'], 'to': r.url.queryParameters['to'], 'build_target': 30,
              'totals': totals, 'members': [line('Rado Be', 600, 0, id: 2), line('Hery Ra', 600, 300, id: 1)], 'tasks': [],
            },
          _ => null,
        });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    Navigator.of(tester.element(find.byType(Shell))).push(MaterialPageRoute(builder: (_) => const ReportScreen()));
    await tester.pumpAndSettle();

    // 20 % de Build pour un objectif de 30 % : non atteint, et ce qu'il aurait fallu de plus sur les projets.
    expect(find.text('Objectif non atteint : 20 % du temps sur les projets, pour au moins 30 %. '
        'Le Run déborde : il aurait fallu 2 h 30 de plus sur les projets.'), findsOneWidget);
    expect(find.bySemanticsLabel('Objectif : au moins 30 % de Build'), findsOneWidget);
    expect(find.text('Run 10 h · Build 5 h (33 %)'), findsOneWidget);
    expect(find.text('Run 10 h · Build 0 h (0 %)'), findsOneWidget);

    // Semaine précédente : 35 %, atteint.
    totals = line('Total', 650, 350);
    await tester.tap(find.byTooltip('Semaine précédente'));
    await tester.pumpAndSettle();
    expect(find.text('Objectif atteint : 35 % du temps sur les projets, pour au moins 30 %.'), findsOneWidget);

    // Sans temps saisi : l'objectif est rappelé, sans verdict.
    totals = line('Total', 0, 0);
    await tester.tap(find.byTooltip('Semaine précédente'));
    await tester.pumpAndSettle();
    expect(find.text('Objectif : au moins 30 % du temps sur les projets. Aucun temps saisi cette semaine.'), findsOneWidget);
    expect(find.textContaining('Objectif atteint'), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  test('Point du matin : « Hier », ou depuis le dernier jour de bureau', () {
    expect(sinceLabel('2026-12-22', '2026-12-23'), 'Hier');
    expect(sinceLabel('2026-12-18', '2026-12-21'), 'Depuis vendredi');
    expect(sinceLabel('2026-12-14', '2026-12-21'), 'Depuis le 14 décembre');
  });

  testWidgets('Point du matin : hier, aujourd’hui, ce qui bloque, pour chacun', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState();
    Map<String, dynamic> pt(int id, String title, {String status = 'todo', int prio = 2, String? due, int progress = 0, String? project}) =>
        {'id': id, 'title': title, 'status': status, 'priority': prio, 'due': due, 'progress': progress, 'project': project};
    s.api = _fakeApi((r) => switch (r.url.path) {
          '/api/point' => {
              'date': '2026-12-21',
              'since': '2026-12-18',
              'triage': 2,
              'members': [
                {
                  'id': 1, 'name': 'Hery Ra', 'spent': 200,
                  'done': [pt(31, 'Mise à jour du pare-feu', status: 'done', project: 'Réseau')],
                  'today': [
                    pt(32, 'Câblage étage 2', status: 'doing', progress: 40),
                    pt(33, 'Commande de toners', due: '2026-12-21', prio: 3),
                    pt(34, 'Relancer le fournisseur', due: '2026-12-17'),
                  ],
                  'blocked': [pt(35, 'Migration de la messagerie', status: 'blocked', prio: 4)],
                  'help': [{'task_id': 36, 'title': 'Imprimante RH', 'to_id': 2, 'to_name': 'Rado Be', 'status': 'open'}],
                },
                {'id': 2, 'name': 'Rado Be', 'spent': 0, 'done': [], 'today': [], 'blocked': [], 'help': []},
              ],
            },
          '/api/tasks/32' => {'task': task(32, 'Câblage étage 2', status: 'doing'), 'can': {'own': true, 'work': true, 'help': true}, 'spent': 0},
          _ => null,
        });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    Navigator.of(tester.element(find.byType(Shell))).push(MaterialPageRoute(builder: (_) => const PointScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Lundi 21 décembre'), findsOneWidget);
    expect(find.text('2 demandes du guichet attendent d’être réparties.'), findsOneWidget);
    // Un lundi, la première partie couvre depuis vendredi.
    expect(find.text('Depuis vendredi'), findsNWidgets(2));
    expect(find.text('Hery Ra (vous)'), findsOneWidget);
    expect(find.text('3 h 20'), findsOneWidget);
    expect(find.text('Mise à jour du pare-feu'), findsOneWidget);
    expect(find.text('Réseau'), findsOneWidget);
    expect(find.text('en cours · 40 %'), findsOneWidget);
    expect(find.text('prévue aujourd’hui'), findsOneWidget);
    expect(find.text('en retard'), findsOneWidget);
    expect(find.text('Migration de la messagerie'), findsOneWidget);
    expect(find.text('aide demandée à Rado'), findsOneWidget);
    // Rado : rien encore, et rien ne bloque.
    expect(find.text('Rien de terminé.'), findsOneWidget);
    expect(find.text('Rien de prévu : à choisir ensemble.'), findsOneWidget);
    expect(find.text('Rien ne bloque.'), findsOneWidget);

    // Toucher une tâche l'ouvre ; « Ouvrir le guichet » mène à l'onglet Guichet.
    await tester.tap(find.text('Câblage étage 2'));
    await tester.pumpAndSettle();
    expect(find.byType(PointScreen), findsOneWidget);
    expect(find.text('Câblage étage 2'), findsNWidgets(2), reason: 'la fiche s’ouvre sur le côté');
    await tester.tapAt(const Offset(20, 800));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ouvrir le guichet'));
    await tester.pumpAndSettle();
    expect(Shell.tab.value, Shell.guichet);
    expect(find.byType(PointScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('Mentions : @Prénom, nom complet, accents et adresses e-mail', () {
    final users = [
      for (final (id, name) in [(1, 'Hery Rabe'), (2, 'Hery Rakoto'), (3, 'Lova Andria'), (4, 'Éric Ny'), (5, 'Lovasoa')])
        User.fromJson({'id': id, 'name': name, 'email': 'u$id@t.mg', 'role': 'member', 'active': 1}),
    ];
    List<List<int>> ids(String body) => [for (final m in mentionsIn(body, users)) m.users.map((u) => u.id).toList()];
    expect(ids('@Lova tu peux regarder ?'), [[3]]);
    expect(ids('Merci @lova, et @eric aussi.'), [[3], [4]]);
    expect(ids('@Hery Rabe tu as la clé ?'), [[1]]);
    expect(ids('@Hery qui est disponible ?'), [[1, 2]]);
    expect(ids('(@Lovasoa)'), [[5]]);
    expect(ids('Écrire à lova@demo.mg'), isEmpty);
    expect(ids('@Lov @ Lova'), isEmpty);
    // Les positions sont celles du texte d'origine, accents compris : c'est ce qui est mis en couleur.
    const body = 'Vu avec @Éric Ny et @Hery Rabe.';
    expect([for (final m in mentionsIn(body, users)) body.substring(m.start, m.end)], ['@Éric Ny', '@Hery Rabe']);
    expect(mentionedText([{'name': 'Lova Andria'}]), 'Lova recevra une alerte.');
    expect(mentionedText([{'name': 'Lova Andria'}, {'name': 'Rado Be'}, {'name': 'Éric Ny'}]), 'Lova, Rado et Éric recevront une alerte.');
  });

  testWidgets('Mentions : @ propose les membres, et le message les met en couleur', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await _guichetState();
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method == 'POST' && r.url.path == '/api/tasks/7/comments') {
        sent.add(r.body);
        return {'ok': true, 'mentioned': [{'id': 2, 'name': 'Rado Be'}]};
      }
      return switch (r.url.path) {
        '/api/tasks/7' => {
            'task': task(7, 'Onduleur du local technique'),
            'can': {'own': true, 'work': true, 'help': true},
            'spent': 0,
            'comments': [
              {'id': 1, 'user_id': 2, 'body': 'La batterie gonfle, @Hery tu passes voir ?', 'created_at': DateTime.now().toUtc().toIso8601String()},
            ],
          },
        _ => null,
      };
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    openTask(tester.element(find.byType(Shell)), 7);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discussion 1'));
    await tester.pumpAndSettle();

    // La mention qui me vise ressort dans le message.
    final text = tester.widget<SelectableText>(find.descendant(of: find.byType(MentionText), matching: find.byType(SelectableText)));
    final spans = text.textSpan!.children!.cast<TextSpan>();
    expect(spans.map((x) => x.text), ['La batterie gonfle, ', '@Hery', ' tu passes voir ?']);
    expect(spans[1].style?.fontWeight, FontWeight.w700);
    expect(spans[1].style?.backgroundColor, isNotNull, reason: 'elle me vise');

    // Le bouton @ ouvre les suggestions : les autres membres, pas moi.
    final field = find.widgetWithText(TextField, 'Écrire un message · @ pour prévenir quelqu’un');
    final chips = find.descendant(of: find.byType(MentionSuggestions), matching: find.byType(ActionChip));
    await tester.tap(find.byTooltip('Mentionner quelqu’un'));
    await tester.pump();
    expect(find.widgetWithText(ActionChip, 'Rado Be'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Hery Ra'), findsNothing);

    // Une adresse e-mail n'ouvre rien ; « @ra » propose Rado, et le choisir écrit « @Rado ».
    await tester.enterText(field, 'Copie à rado@t');
    await tester.pump();
    expect(chips, findsNothing);
    await tester.enterText(field, 'J’arrive, @ra');
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, 'Rado Be'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'J’arrive, @Rado ');
    expect(chips, findsNothing, reason: 'l’espace termine la mention');

    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect(sent, ['{"body":"J’arrive, @Rado "}']);
    expect(find.text('Message envoyé. Rado recevra une alerte.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tâches répétées : chaque mois le même jour, dans le formulaire et la liste', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    Map<String, dynamic> routine(int id, String title, {String days = '', int? monthday}) =>
        {'id': id, 'title': title, 'description': '', 'days': days, 'monthday': monthday, 'assignee_id': 2, 'creator_id': 1, 'priority': 2, 'minutes': 60};
    final s = await _guichetState(
      routines: [routine(1, 'Relevé des onduleurs', days: '135'), routine(2, 'Test de restauration', monthday: 5)],
      tasks: [task(5, 'Test de restauration')..['routine_id'] = 2, task(6, 'Relevé des onduleurs')..['routine_id'] = 1],
    );
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method == 'POST' && r.url.path == '/api/tasks') {
        sent.add(r.body);
        return {'ok': true, 'next': '2027-01-05'};
      }
      return null;
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    // La tâche du mois se dit « Mensuelle » ; celle de la semaine reste « Quotidienne ».
    expect(s.kind(s.boot!.tasks.firstWhere((t) => t.id == 5)), 'Mensuelle');
    expect(s.kind(s.boot!.tasks.firstWhere((t) => t.id == 6)), 'Quotidienne');

    // Projets : la liste dit quand chacune revient.
    Shell.tab.value = Shell.projects;
    await tester.pumpAndSettle();
    expect(find.text('Tâches répétées'), findsOneWidget);
    expect(find.text('Rado Be, le 5 de chaque mois, 1 h'), findsOneWidget);
    expect(find.text('Rado Be, lun mer ven, 1 h'), findsOneWidget);

    // Le formulaire : Répétée, Chaque mois, le jour du mois ; la réponse dit quand arrive la première.
    newTask(tester.element(find.byType(Shell)));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Titre'), 'Rapport mensuel');
    await tester.tap(find.text('Répétée'));
    await tester.pumpAndSettle();
    expect(find.text('Se répète le'), findsOneWidget);
    await tester.tap(find.text('Chaque mois'));
    await tester.pumpAndSettle();
    expect(find.text('Se répète le'), findsNothing);
    expect(find.text('Jour du mois'), findsOneWidget);
    await tester.ensureVisible(find.text('Créer la tâche'));
    await tester.tap(find.text('Créer la tâche'));
    await tester.pumpAndSettle();
    final body = jsonDecode(sent.single) as Map;
    expect(body['monthday'], DateTime.now().day, reason: 'par défaut, le jour d’aujourd’hui');
    expect(body.containsKey('days') || body.containsKey('due'), isFalse);
    expect(find.text('Tâche répétée créée : la première arrivera le mardi 5 janvier.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Étiquettes : les choix sans doublon, et le message « attend encore »', () {
    expect(labelChoices(['réseau', 'Wifi'], ['ERP']), ['ERP', 'réseau', 'Wifi', 'Support', 'Matériel', 'Sécurité']);
    expect(waitingText([{'title': 'Commander le switch'}]), 'Cette tâche attend encore « Commander le switch ».');
    expect(waitingText([{'title': 'A'}, {'title': 'B'}, {'title': 'C'}]), 'Cette tâche attend encore « A », « B » et « C ».');
  });

  testWidgets('Étiquettes et « attend » sur le tableau : la puce, le filtre et la recherche', (tester) async {
    tester.view.physicalSize = const Size(1300, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState(labels: ['Réseau', 'ERP'], tasks: [
      task(5, 'Switch du 2e étage')..['labels'] = '["Réseau"]',
      task(6, 'Licence Odoo')..['labels'] = '["ERP"]'..['waiting'] = 2,
      task(7, 'Écran qui clignote'),
    ]);
    addTearDown(() => s.setFilter('label', ''));
    s.api = _fakeApi((r) => null);
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    Shell.tab.value = Shell.board;
    await tester.pumpAndSettle();
    expect(find.text('#Réseau'), findsOneWidget);
    expect(find.text('#ERP'), findsOneWidget);
    expect(find.text('Attend 2 tâches'), findsOneWidget);

    // Le filtre « Étiquette » n'apparaît que lorsque l'équipe en utilise.
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, 'Étiquette'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#ERP').last);
    await tester.pumpAndSettle();
    expect(find.text('1 tâche sur 3'), findsOneWidget);
    expect(find.text('Licence Odoo'), findsOneWidget);
    expect(find.text('Switch du 2e étage'), findsNothing);
    s.setFilter('label', '');
    await tester.pumpAndSettle();
    // La recherche trouve aussi les étiquettes.
    await tester.enterText(find.widgetWithText(TextField, 'Rechercher une tâche'), 'réseau');
    await tester.pumpAndSettle();
    expect(find.text('1 tâche sur 3'), findsOneWidget);
    expect(find.text('Switch du 2e étage'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fiche : étiquettes, « attend » et « bloque », et commencer une tâche qui attend', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await _guichetState(labels: ['Réseau', 'ERP'], tasks: [
      task(5, 'Tirer le câble'),
      task(7, 'Installer le switch')..['labels'] = '["Réseau"]',
      task(8, 'Commander le switch'),
    ]);
    final sent = <String>[];
    s.api = _fakeApi((r) {
      if (r.method != 'GET') {
        sent.add('${r.method} ${r.url.path} ${r.body}');
        return r.method == 'PATCH' && r.body.contains('doing')
            ? {'ok': true, 'waiting': [{'id': 8, 'title': 'Commander le switch'}]}
            : {'ok': true};
      }
      return switch (r.url.path) {
        '/api/tasks/7' => {
            'task': task(7, 'Installer le switch')..['labels'] = '["Réseau"]',
            'can': {'own': true, 'work': true, 'help': true},
            'spent': 0,
            'waits_for': [{'id': 8, 'title': 'Commander le switch', 'status': 'todo', 'assignee_id': 2}],
            'blocks': [{'id': 9, 'title': 'Mettre en service', 'status': 'todo', 'assignee_id': 1}],
          },
        _ => null,
      };
    });
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    openTask(tester.element(find.byType(Shell)), 7);
    await tester.pumpAndSettle();
    expect(find.text('#Réseau'), findsOneWidget);
    expect(find.text('Attend :'), findsOneWidget);
    expect(find.text('Commander le switch · Rado'), findsOneWidget);
    expect(find.text('Bloque :'), findsOneWidget);
    expect(find.text('Mettre en service · Hery'), findsOneWidget);

    // Étiquettes : cocher une étiquette connue, en créer une ; « wifi » garde son orthographe.
    await tester.tap(find.text('Étiquettes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'ERP'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nouvelle étiquette'), '#Wifi');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent.last, 'PATCH /api/tasks/7 {"labels":["Réseau","ERP","Wifi"]}');

    // Attendre une tâche : la liste propose les tâches pas finies, sauf elle-même et celle déjà attendue.
    await tester.tap(find.text('Attendre une tâche'));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(AlertDialog), matching: find.byType(ListTile));
    expect(list, findsNWidgets(1));
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Tirer le câble')));
    await tester.pumpAndSettle();
    expect(sent.last, 'POST /api/tasks/7/deps {"blocker_id":5}');
    expect(find.text('Elle attend maintenant « Tirer le câble ».'), findsOneWidget);

    // Ne plus attendre ; commencer quand même prévient de ce qu'elle attend encore.
    await tester.tap(find.byTooltip('Ne plus attendre cette tâche'));
    await tester.pumpAndSettle();
    expect(sent.last, 'DELETE /api/tasks/7/deps/8 ');
    await tester.tap(find.text('En cours'));
    await tester.pumpAndSettle();
    expect(sent.last, 'PATCH /api/tasks/7 {"status":"doing"}');
    expect(find.text('Statut : en cours. Cette tâche attend encore « Commander le switch ».'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// L'équipe du tableau de bord : des tâches en retard, en cours, bloquées, et terminées ces deux dernières semaines.
  Future<AppState> dashState() {
    final now = DateTime.now();
    String day(int d) => ymd(now.add(Duration(days: d)));
    String doneAt(int daysAgo) => DateTime(now.year, now.month, now.day - daysAgo, 10).toUtc().toIso8601String();
    Map<String, dynamic> done(int id, String title, int daysAgo, {int? project}) =>
        {...task(id, title, status: 'done'), 'done_at': doneAt(daysAgo), 'project_id': project};
    return _guichetState(
      wip: 1,
      tasks: [
        task(1, 'Sauvegarde ERP', prio: 4, due: day(-1)),
        task(2, 'Inventaire', status: 'doing'),
        {...task(3, 'Câblage bureau', prio: 3, status: 'doing'), 'assignee_id': 2, 'project_id': 7},
        {...task(4, 'Onduleur', prio: 3, status: 'blocked'), 'assignee_id': 2},
        {...task(6, 'Caisse 2', status: 'doing'), 'assignee_id': 2},
        done(10, 'Licences antivirus', 0),
        done(11, 'Prises du 2e étage', 0, project: 7),
        done(12, 'Imprimante compta', 3),
        done(13, 'VPN du siège', 10),
      ],
      projects: [
        {'id': 7, 'name': 'Câblage Alasora', 'description': '', 'due': day(12), 'creator_id': 1, 'total': 4, 'done': 1, 'progress': 40, 'archived': 0},
      ],
      help: [
        {'id': 1, 'task_id': 3, 'from_id': 2, 'to_id': 1, 'message': 'Tu peux regarder ?', 'status': 'open', 'created_at': doneAt(0)},
      ],
    );
  }

  testWidgets('Accueil : grandes tuiles, tendance, Run / Build, priorités et charge de l’équipe', (tester) async {
    tester.view.physicalSize = const Size(1300, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await dashState();
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    expect(find.byType(DashboardView), findsOneWidget, reason: 'l’accueil est le premier écran');
    expect(find.textContaining(RegExp(r'^(Bonjour|Bonsoir) Hery$')), findsOneWidget);
    expect(find.text('2 tâches pour vous aujourd’hui, 2 h de travail estimé.'), findsOneWidget);
    expect(find.text('Rado a besoin de vous'), findsOneWidget);
    expect(find.bySemanticsLabel('À faire aujourd’hui : 2. 2 h estimées'), findsOneWidget);
    expect(find.bySemanticsLabel('En retard : 1. dont 1 pour vous'), findsOneWidget);
    expect(find.bySemanticsLabel('En cours : 3. 1 bloquée'), findsOneWidget);
    expect(find.bySemanticsLabel('Terminées · 7 jours : 3. +2 par rapport à la semaine d’avant'), findsOneWidget);
    // Run / Build : 2 tâches hors projet et 1 de projet terminées sur 7 jours.
    expect(find.text('33 %'), findsOneWidget);
    expect(find.text('Run · 2'), findsOneWidget);
    expect(find.text('Build · 1'), findsOneWidget);
    expect(find.text('5 tâches ouvertes dans l’équipe'), findsOneWidget);
    expect(find.text('Urgente'), findsOneWidget);
    // Rado a 2 tâches en cours pour une limite de 1.
    expect(find.text('2 en cours'), findsOneWidget);
    expect(find.text('Travail restant estimé : 5 h'), findsOneWidget);
    expect(find.text('Câblage Alasora'), findsOneWidget);
    expect(find.text('1/4 tâches · échéance le ${shortDate(ymd(DateTime.now().add(const Duration(days: 12))))}'), findsOneWidget);
    expect(find.text('délai dépassé'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Une tuile mène à l'écran qui détaille son chiffre.
    await tester.tap(find.bySemanticsLabel('En retard : 1. dont 1 pour vous'));
    await tester.pumpAndSettle();
    expect(Shell.tab.value, Shell.board);
    Shell.tab.value = Shell.home;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Charge de l’équipe'));
    await tester.pumpAndSettle();
    expect(Shell.tab.value, Shell.team);
  });

  testWidgets('Accueil sur téléphone : tuiles deux par deux, cinq onglets, projets en page entière', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 177, bottom: 102);
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await dashState();
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(find.text('Accueil'), findsWidgets);
    expect(find.bySemanticsLabel('Terminées · 7 jours : 3. +2 par rapport à la semaine d’avant'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'aucun débordement sur un écran de 393 points');
    await tester.ensureVisible(find.text('Projets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Projets'));
    await tester.pumpAndSettle();
    expect(find.text('Projets et routines'), findsOneWidget, reason: 'pas d’onglet Projets sur téléphone : la page s’ouvre par-dessus');
    expect(find.text('Nouveau projet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Accueil en mode sombre, et sans aucune donnée', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final s = await _guichetState(tasks: []);
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.byType(DashboardView))).brightness, Brightness.dark);
    expect(find.text('Rien de prévu pour vous aujourd’hui.'), findsOneWidget);
    expect(find.bySemanticsLabel('En retard : 0. Tout est à l’heure'), findsOneWidget);
    expect(find.text('Autant que la semaine d’avant'), findsOneWidget);
    expect(find.text('—'), findsOneWidget, reason: 'Run / Build sans tâche terminée');
    expect(tester.takeException(), isNull);
  });

  test('Accueil : les chiffres viennent des données déjà chargées', () async {
    final st = DashStats(await dashState(), DateTime.now());
    expect(st.perDay.last, 2, reason: 'deux tâches terminées aujourd’hui');
    expect(st.perDay.length, 14);
    expect((st.done7, st.donePrev7), (3, 1));
    expect((st.run, st.build), (2, 1));
    expect(st.byPrio, {4: 1, 2: 2, 3: 2});
    expect(st.team.first.user.name, 'Rado Be', reason: 'le plus chargé d’abord');
    expect(st.team.first.over, isTrue);
    expect((st.triage, st.queue, st.slaLate), (1, 1, 1));
  });

  testWidgets('Tableau sur tablette : la recherche et les trois filtres sur une seule ligne', (tester) async {
    tester.view.physicalSize = const Size(768, 1024);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Shell.tab.value = Shell.home);
    final s = await _guichetState(tasks: _boardTasks());
    Shell.tab.value = Shell.board;
    await tester.pumpWidget(CadenceApp(state: s));
    await tester.pump();
    expect(find.text('Filtres'), findsNothing);
    final drops = find.byType(DropdownButtonFormField<String>);
    expect(drops, findsNWidgets(3));
    final y = tester.getCenter(find.byType(TextField)).dy;
    for (var i = 0; i < 3; i++) {
      expect(tester.getCenter(drops.at(i)).dy, moreOrLessEquals(y, epsilon: 2));
    }
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, 'Priorité'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Urgente').last);
    await tester.pumpAndSettle();
    expect(find.text('1 tâche sur 3'), findsOneWidget);
    expect(find.text('Imprimante bloquée'), findsNothing);
    await tester.tap(find.byTooltip('Effacer les filtres'));
    await tester.pumpAndSettle();
    expect(find.text('Imprimante bloquée'), findsOneWidget);
    expect(s.filterPrio, '');
    expect(tester.takeException(), isNull);
  });
}

List<Map<String, dynamic>> _boardTasks() => [
      task(1, 'Serveur ERP en panne', prio: 4),
      {...task(2, 'Imprimante bloquée'), 'assignee_id': 2},
      task(3, 'Licence antivirus', prio: 3),
    ];

/// Faux serveur : [reply] renvoie le JSON d'une requête, ou null pour une erreur 404.
Api _fakeApi(Object? Function(http.Request r) reply) => Api('http://test',
    token: 'jeton-de-test',
    client: MockClient((r) async {
      final j = reply(r);
      return j == null
          ? http.Response('{"error":"Introuvable."}', 404, headers: {'content-type': 'application/json'})
          : http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }));

List<Map<String, dynamic>> _solutions() => [
      {'id': 21, 'title': 'Licence Odoo refusée sur la caisse 1', 'solution': 'Réactiver l’abonnement dans Odoo › Paramètres, puis redémarrer la caisse.', 'assignee_id': 2, 'status': 'done', 'done_at': '2026-11-12T07:00:00Z', 'asset': null, 'score': 3},
      {'id': 22, 'title': 'Imprimante tickets : bourrage papier', 'solution': 'Nettoyer le capteur, remettre un rouleau 80 mm.', 'assignee_id': 1, 'status': 'done', 'done_at': '2026-10-02T07:00:00Z', 'asset': {'id': 2, 'tag': 'IMP-1', 'model': 'HP LaserJet'}, 'score': 0},
    ];

List<Map<String, dynamic>> _assets() {
  final soon = DateTime.now().add(const Duration(days: 10)).toIso8601String().substring(0, 10);
  return [
    {'id': 1, 'tag': 'PC-10', 'kind': 'portable', 'model': 'Dell Latitude 5440', 'serial': 'SN123', 'holder': 'Mamy Rakoto', 'site': 'Siège', 'status': 'service', 'bought': '2024-03-15', 'warranty': soon, 'notes': '', 'tasks': 2, 'open': 1},
    {'id': 2, 'tag': 'IMP-1', 'kind': 'imprimante', 'model': 'HP LaserJet', 'serial': '', 'holder': '', 'site': 'Magasin Analakely', 'status': 'reparation', 'bought': null, 'warranty': null, 'notes': '', 'tasks': 0, 'open': 0},
    {'id': 3, 'tag': 'OLD-1', 'kind': 'poste', 'model': '', 'serial': '', 'holder': '', 'site': '', 'status': 'retire', 'bought': null, 'warranty': '2020-01-01', 'notes': '', 'tasks': 0, 'open': 0},
  ];
}

Future<AppState> _guichetState({List<Map<String, dynamic>> templates = const [], List<Map<String, dynamic>>? tasks, List<Map<String, dynamic>> alerts = const [], Map<String, dynamic>? oncall, int wip = 0, List<Map<String, dynamic>> routines = const [], List<String> labels = const [], List<Map<String, dynamic>> projects = const [], List<Map<String, dynamic>> help = const []}) async {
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
    'wip': wip,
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
    'projects': projects,
    'routines': routines,
    'labels': labels,
    'help': help,
    'notifs': [],
    'unread': 0,
    'tasks': tasks ?? [task(5, 'Écran qui clignote', due: today)],
    'alerts': alerts,
    'oncall': oncall,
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
