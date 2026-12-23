import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../widgets.dart';
import 'forms.dart';
import 'shell.dart';
import 'templates.dart';

class ProjectsView extends StatelessWidget {
  const ProjectsView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final b = s.boot!;
    final live = b.projects.where((p) => !p.archived).toList();
    final arch = b.projects.where((p) => p.archived).toList();
    bool mine(int creator) => s.isAdmin || creator == s.me.id;
    final cs = Theme.of(context).colorScheme;

    Widget row(Project p) => Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            if (p.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(p.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
            ],
            const SizedBox(height: 6),
            Text(
              '${p.done} ${plural(p.done, 'terminée')} sur ${p.total}${p.due != null ? ', échéance le ${longDate(p.due!)}' : ''}',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Progress(p.progress, width: double.infinity)),
              const SizedBox(width: 8),
              Text('${p.progress} %'),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (!p.archived) OutlinedButton(onPressed: () => Shell.showBoard(type: '${p.id}'), child: const Text('Voir les tâches')),
              if (mine(p.creatorId)) OutlinedButton(onPressed: () => projectForm(context, p), child: const Text('Modifier')),
            ]),
          ]),
        );

    String days(String d) => weekDays.where((x) => d.contains('${x.$1}')).map((x) => x.$2.toLowerCase()).join(' ');

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Section(
                'Projets',
                trailing: OutlinedButton.icon(onPressed: () => projectForm(context, null), icon: const Icon(Icons.add), label: const Text('Nouveau projet')),
                child: live.isEmpty
                    ? const EmptyBox('Aucun projet. Créez-en un pour regrouper ses tâches et suivre son avancement.')
                    : CardList(children: [for (final p in live) row(p)]),
              ),
              Section(
                'Tâches répétées',
                child: b.routines.isEmpty
                    ? const EmptyBox('Aucune tâche répétée. Elle se recrée toute seule : chaque semaine les jours choisis, ou chaque mois le même jour.')
                    : CardList(children: [
                        for (final r in b.routines)
                          ListTile(
                            leading: PrioritySignal(r.priority),
                            title: Text(r.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text('${s.user(r.assigneeId).name}, ${r.monthday != null ? monthdayLabel(r.monthday!) : days(r.days)}${r.minutes > 0 ? ', ${dur(r.minutes)}' : ''}'),
                            trailing: mine(r.creatorId)
                                ? OutlinedButton(
                                    onPressed: () async {
                                      if (await confirm(context, 'Arrêter la répétition ?',
                                          '« ${r.title} » ne sera plus recréée. Les tâches déjà créées restent.', 'Arrêter')) {
                                        if (context.mounted) run(context, (a) => a.delete('/api/routines/${r.id}'), ok: 'Répétition arrêtée.');
                                      }
                                    },
                                    child: const Text('Arrêter'),
                                  )
                                : null,
                          ),
                      ]),
              ),
              const TemplatesSection(),
              if (arch.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Projets archivés (${arch.length})'),
                  children: [CardList(children: [for (final p in arch) row(p)])],
                ),
            ]),
          ),
        ),
      ],
    );
  }
}
