import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'astreinte.dart';
import 'forms.dart';
import 'parc.dart';
import 'point.dart';
import 'report.dart';
import 'shell.dart';
import 'solutions.dart';
import 'supervision.dart';

class TeamView extends StatelessWidget {
  const TeamView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final b = s.boot!;
    final cs = Theme.of(context).colorScheme;
    final rows = s.activeUsers.map((u) {
      final l = b.tasks.where((t) => t.assigneeId == u.id && !t.isDone).toList();
      return (
        u: u,
        open: l.length,
        load: l.fold<int>(0, (n, t) => n + t.left),
        late: l.where((t) => t.due != null && dayDiff(t.due!, b.today) < 0).length,
        blocked: l.where((t) => t.status == 'blocked').length,
        waiting: b.help.where((h) => h.fromId == u.id && h.status == 'open').length,
      );
    }).toList();
    final max = rows.fold<int>(1, (m, r) => r.load > m ? r.load : m);
    final off = b.users.where((u) => !u.active).toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CardList(children: [
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('Point du matin', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Hier, aujourd’hui, ce qui bloque : le résumé à lire ensemble en 10 minutes'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PointScreen())),
                ),
                ListTile(
                  leading: const Icon(Icons.insights_outlined),
                  title: const Text('Rapport de la semaine', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Tâches terminées, temps passé, KPI Run / Build, export Excel'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportScreen())),
                ),
                ListTile(
                  leading: const Icon(Icons.lightbulb_outline),
                  title: const Text('Base de connaissances', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Comment l’équipe a déjà réglé chaque panne : licences, imprimantes, réseau…'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SolutionsScreen())),
                ),
                ListTile(
                  leading: const Icon(Icons.nightlight_outlined),
                  title: const Text('Astreinte', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(onCallSummary(context)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AstreinteScreen())),
                ),
                if (s.isAdmin)
                  ListTile(
                    leading: const Icon(Icons.monitor_heart_outlined),
                    title: const Text('Supervision', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Uptime Kuma, Zabbix, Grafana, e-mails de sauvegarde : une panne crée sa tâche'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupervisionScreen())),
                  ),
                // Sur grand écran, les projets et le parc ont leur onglet ; sur téléphone, ils s'ouvrent d'ici.
                if (MediaQuery.sizeOf(context).width < 840)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: const Text('Projets et routines', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Avancement des projets, tâches répétées, modèles de procédures'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Shell.open(context, Shell.projects),
                  ),
                if (MediaQuery.sizeOf(context).width < 840)
                  ListTile(
                    leading: const Icon(Icons.devices_outlined),
                    title: const Text('Parc informatique', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Postes, imprimantes, caisses, garanties, historique des pannes'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: const Text('Parc informatique')), body: const ParcView()))),
                  ),
              ]),
              const SizedBox(height: 24),
              Section(
                'Charge restante par membre',
                trailing: s.isAdmin
                    ? OutlinedButton.icon(
                        onPressed: () => userForm(context, null), icon: const Icon(Icons.person_add_alt), label: const Text('Ajouter un membre'))
                    : null,
                child: CardList(children: [
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Avatar(r.u, size: 36),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(r.u.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${r.u.isAdmin ? 'Responsable, ' : ''}${r.open} ${plural(r.open, 'tâche')} ${plural(r.open, 'ouverte')}',
                                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                            ]),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(child: Progress(r.load / max * 99, width: double.infinity)),
                          const SizedBox(width: 10),
                          Text(dur(r.load).isEmpty ? '0 h' : dur(r.load)),
                        ]),
                        if (r.late + r.blocked + r.waiting > 0) ...[
                          const SizedBox(height: 8),
                          Wrap(spacing: 8, runSpacing: 6, children: [
                            if (r.late > 0) Text('${r.late} en retard', style: TextStyle(color: cs.hot, fontWeight: FontWeight.w600)),
                            if (r.blocked > 0) Tag('${r.blocked} ${plural(r.blocked, 'bloquée')}', hot: true),
                            if (r.waiting > 0) const Tag('Attend de l’aide', hot: true),
                          ]),
                        ],
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          OutlinedButton(onPressed: () => Shell.showBoard(who: '${r.u.id}'), child: const Text('Voir les tâches')),
                          if (s.isAdmin && r.u.id != s.me.id) OutlinedButton(onPressed: () => userForm(context, r.u), child: const Text('Gérer')),
                        ]),
                      ]),
                    ),
                ]),
              ),
              if (s.isAdmin && off.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Comptes désactivés (${off.length})'),
                  children: [
                    CardList(children: [
                      for (final u in off)
                        ListTile(
                          title: Text(u.name),
                          subtitle: Text(u.email),
                          trailing: OutlinedButton(
                            onPressed: () => run(context, (a) => a.patch('/api/users/${u.id}', {'active': true}), ok: 'Compte réactivé.'),
                            child: const Text('Réactiver'),
                          ),
                        ),
                    ]),
                  ],
                ),
            ]),
          ),
        ),
      ],
    );
  }
}
