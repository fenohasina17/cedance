import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account.dart';
import 'board.dart';
import 'dashboard.dart';
import 'day.dart';
import 'forms.dart';
import 'guichet.dart';
import 'parc.dart';
import 'projects.dart';
import 'team.dart';

class Shell extends StatelessWidget {
  const Shell({super.key});

  // Les onglets, dans l'ordre de la barre latérale.
  static const home = 0, day = 1, board = 2, guichet = 3, team = 4, projects = 5, parc = 6, account = 7;

  /// Onglet affiché ; les autres écrans le changent (« Voir les tâches »).
  static final tab = ValueNotifier<int>(home);

  /// Ouvre le tableau, filtré sur un membre ou un projet, depuis n'importe quel écran.
  static void showBoard({String? who, String? type}) {
    _pending = (who, type);
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    tab.value = board;
  }

  static (String?, String?)? _pending;
  static (String?, String?)? takePendingFilter() {
    final p = _pending;
    _pending = null;
    return p;
  }

  /// Ouvre un onglet ; sur téléphone, ceux qui ne sont pas dans la barre du bas s'ouvrent en page entière.
  static void open(BuildContext context, int view) {
    if (MediaQuery.sizeOf(context).width >= 840 || view < _phoneTabs) {
      tab.value = view;
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(appBar: AppBar(title: Text(_views[view].$1)), body: _page(view)),
    ));
  }

  static Widget _page(int view) => switch (view) {
        home => const DashboardView(),
        day => const DayView(),
        board => const BoardView(),
        guichet => const GuichetView(),
        team => const TeamView(),
        projects => const ProjectsView(),
        parc => const ParcView(),
        _ => const AccountView(),
      };

  // Sur téléphone, la barre du bas a cinq onglets ; les projets et le parc s'ouvrent
  // depuis l'accueil ou Équipe, et « Mon compte » depuis l'avatar.
  static const _phoneTabs = 5;
  static const _views = [
    ('Accueil', 'Accueil', Icons.space_dashboard_outlined, Icons.space_dashboard),
    ('Ma journée', 'Journée', Icons.today_outlined, Icons.today),
    ('Tableau', 'Tableau', Icons.view_kanban_outlined, Icons.view_kanban),
    ('Guichet', 'Guichet', Icons.support_agent_outlined, Icons.support_agent),
    ('Équipe', 'Équipe', Icons.groups_outlined, Icons.groups),
    ('Projets et routines', 'Projets', Icons.folder_outlined, Icons.folder),
    ('Parc informatique', 'Parc', Icons.devices_outlined, Icons.devices),
    ('Mon compte', 'Compte', Icons.person_outline, Icons.person),
  ];

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final asks = s.boot!.help
        .where((h) => h.toId == s.me.id && h.status == 'open')
        .length;
    final triage = s.boot!.requests.where((d) => d.toTriage).length;
    return ValueListenableBuilder<int>(
      valueListenable: tab,
      builder: (context, sel, _) {
        final wide = MediaQuery.sizeOf(context).width >= 840;
        // Sur téléphone, « Mon compte » s'ouvre depuis l'avatar en haut : cinq onglets au plus.
        final i = !wide && sel >= _phoneTabs ? home : sel;
        final page = _page(i);
        // L'accueil est immersif : la barre du haut prend la couleur du bandeau.
        final immersive = i == home;
        final cs = Theme.of(context).colorScheme;
        Widget icon(int k, bool on) {
          final ic = Icon(on ? _views[k].$4 : _views[k].$3);
          final n = k == day ? asks : (k == guichet ? triage : 0);
          return n > 0 ? Badge(label: Text('$n'), child: ic) : ic;
        }

        final appBar = AppBar(
          backgroundColor: immersive ? cs.side : null,
          foregroundColor: immersive ? Colors.white : null,
          titleTextStyle: immersive
              ? Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)
              : null,
          title: Text(_views[i].$1),
          actions: [
            IconButton(
              tooltip:
                  'Alertes, ${s.boot!.unread} non ${plural(s.boot!.unread, 'lue')}',
              onPressed: () => showNotifs(context),
              icon: Badge(
                  isLabelVisible: s.boot!.unread > 0,
                  label: Text('${s.boot!.unread}'),
                  child: const Icon(Icons.notifications_outlined)),
            ),
            if (!wide)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconButton(
                  tooltip: 'Mon compte',
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Mon compte')),
                        body: const AccountView()),
                  )),
                  icon: CircleAvatar(
                    radius: 15,
                    backgroundColor: immersive ? Colors.white : Flat.person(s.me.id),
                    child: Text(s.me.initials,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: immersive ? Brand.side : Colors.white)),
                  ),
                ),
              ),
            if (wide)
              Padding(
                padding: const EdgeInsets.only(right: 16, left: 8),
                child: FilledButton.icon(
                    style: immersive
                        ? FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Brand.side)
                        : null,
                    onPressed: () => newTask(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Nouvelle tâche')),
              ),
          ],
        );
        final body = Column(children: [
          const TimerBanner(),
          Expanded(child: RefreshIndicator(onRefresh: s.refresh, child: page)),
        ]);

        if (wide) {
          return Scaffold(
            body: Row(children: [
              Theme(
                data: Theme.of(context).copyWith(
                  navigationRailTheme: NavigationRailThemeData(
                    backgroundColor: Theme.of(context).colorScheme.side,
                    indicatorColor: Colors.white.withValues(alpha: .16),
                    selectedIconTheme: const IconThemeData(color: Colors.white),
                    unselectedIconTheme:
                        const IconThemeData(color: Color(0xFFF8E9F2)),
                    selectedLabelTextStyle: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600),
                    unselectedLabelTextStyle:
                        const TextStyle(color: Color(0xFFF8E9F2)),
                  ),
                ),
                child: NavigationRail(
                  extended: MediaQuery.sizeOf(context).width >= 1100,
                  minExtendedWidth: 210,
                  selectedIndex: i,
                  onDestinationSelected: (v) => tab.value = v,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const _Logo(),
                      if (MediaQuery.sizeOf(context).width >= 1100) ...[
                        const SizedBox(width: 10),
                        const Text('Cadence',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 18)),
                      ],
                    ]),
                  ),
                  destinations: [
                    for (var k = 0; k < _views.length; k++)
                      NavigationRailDestination(
                          icon: icon(k, false),
                          selectedIcon: icon(k, true),
                          label: Text(_views[k].$2)),
                  ],
                ),
              ),
              Expanded(child: Scaffold(appBar: appBar, body: body)),
            ]),
          );
        }
        return Scaffold(
          appBar: appBar,
          body: body,
          floatingActionButton: i == guichet
              ? null
              : FloatingActionButton(
                  tooltip: 'Nouvelle tâche',
                  onPressed: () => newTask(context),
                  child: const Icon(Icons.add)),
          bottomNavigationBar: NavigationBar(
            selectedIndex: i,
            onDestinationSelected: (v) => tab.value = v,
            destinations: [
              for (var k = 0; k < _phoneTabs; k++)
                NavigationDestination(
                    icon: icon(k, false),
                    selectedIcon: icon(k, true),
                    label: _views[k].$2),
            ],
          ),
        );
      },
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();
  @override
  Widget build(BuildContext context) => Container(
        width: 32,
        height: 32,
        padding: const EdgeInsets.fromLTRB(5, 5, 3, 5),
        decoration: BoxDecoration(
            color: Brand.side,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: Colors.white24)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (h, c) in [
            (.35, Brand.peach),
            (.55, Brand.peach),
            (.75, Brand.peach),
            (1.0, Brand.coral)
          ])
            Expanded(
              child: FractionallySizedBox(
                heightFactor: h,
                child: Container(
                    margin: const EdgeInsets.only(right: 2),
                    decoration: BoxDecoration(
                        color: c, borderRadius: BorderRadius.circular(1))),
              ),
            ),
        ]),
      );
}

void showNotifs(BuildContext context) {
  final s = Store.read(context);
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      builder: (c, scroll) {
        final st = Store.of(c);
        final list = st.boot!.notifs;
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            child: Row(children: [
              Expanded(
                  child: Text('Alertes',
                      style: Theme.of(c)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700))),
              if (st.boot!.unread > 0)
                TextButton(
                    onPressed: () => st.act((a) => a.post('/api/notifs/read')),
                    child: const Text('Tout marquer comme lu')),
            ]),
          ),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('Aucune alerte pour le moment.'))
                : ListView.separated(
                    controller: scroll,
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (c, k) {
                      final n = list[k];
                      return ListTile(
                        leading: Icon(
                            n.read ? Icons.notifications_none : Icons.circle,
                            size: n.read ? 22 : 12,
                            color: Theme.of(c).colorScheme.primary),
                        title: Text(n.text,
                            style: TextStyle(
                                fontWeight: n.read
                                    ? FontWeight.normal
                                    : FontWeight.w600)),
                        subtitle: Text(when(n.createdAt)),
                        onTap: n.taskId == null
                            ? null
                            : () {
                                Navigator.pop(c);
                                openTask(context, n.taskId!);
                              },
                      );
                    },
                  ),
          ),
        ]);
      },
    ),
  );
  s.refresh();
}
