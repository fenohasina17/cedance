import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'forms.dart';

/// Guichet : les demandes des collègues. On les trie, on les prend en charge,
/// on suit les files de chacun et on lit les avis une fois réglées.
class GuichetView extends StatelessWidget {
  const GuichetView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final b = s.boot!;
    final triage = b.requests.where((d) => d.toTriage).toList()
      ..sort((x, y) => (x.waiting ?? 0).compareTo(y.waiting ?? 0));
    final byTech = <int, List<Demande>>{};
    for (final d in b.requests.where((d) => d.inQueue)) {
      byTech.putIfAbsent(d.assigneeId ?? 0, () => []).add(d);
    }
    for (final l in byTech.values) {
      l.sort((x, y) => (x.ahead ?? 999).compareTo(y.ahead ?? 999));
    }
    final techs = byTech.keys.toList()
      ..sort((x, y) => x == s.me.id
          ? -1
          : (y == s.me.id ? 1 : s.user(x).name.compareTo(s.user(y).name)));
    final waitReview = b.requests.where((d) => d.awaitingReview).length;
    final avis = [
      for (final d in b.requests)
        for (final a in d.feedback) (d: d, a: a)
    ]..sort((x, y) => y.a.createdAt.compareTo(x.a.createdAt));

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (b.guichetUrl.isNotEmpty) ...[
                    _ShareCard(b.guichetUrl),
                    const SizedBox(height: 20)
                  ],
                  Section(
                    triage.isEmpty ? 'À trier' : 'À trier · ${triage.length}',
                    trailing: _LateCount(triage),
                    child: triage.isEmpty
                        ? const EmptyBox(
                            'Aucune demande en attente de prise en charge.')
                        : Column(children: [
                            for (final d in triage)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _TriageCard(d))
                          ]),
                  ),
                  Section(
                    'Files d’attente',
                    trailing: _LateCount([for (final l in byTech.values) ...l]),
                    child: byTech.isEmpty
                        ? const EmptyBox(
                            'Aucune demande en cours de traitement.')
                        : Column(children: [
                            for (final id in techs)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _QueueCard(
                                      user: s.user(id), list: byTech[id]!)),
                          ]),
                  ),
                  Section(
                    'Avis des demandeurs',
                    trailing: waitReview > 0
                        ? Text(
                            '$waitReview ${plural(waitReview, 'réglée')} en attente d’avis',
                            style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant))
                        : null,
                    child: avis.isEmpty
                        ? const EmptyBox(
                            'Une fois la demande réglée, le demandeur confirme si le problème est résolu et note l’intervention. Les avis s’affichent ici.')
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                                _Average([for (final x in avis) x.a]),
                                const SizedBox(height: 10),
                                CardList(children: [
                                  for (final x in avis.take(15))
                                    InkWell(
                                      onTap: x.d.taskId == null ||
                                              s.task(x.d.taskId!) == null
                                          ? null
                                          : () =>
                                              openTask(context, x.d.taskId!),
                                      child: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: AvisTile(x.a,
                                            caption:
                                                '${x.d.name} · « ${x.d.title} » · ${x.a.assigneeId == null ? '' : '${s.user(x.a.assigneeId).first} · '}${ago(x.a.createdAt)}'),
                                      ),
                                    ),
                                ]),
                              ]),
                  ),
                  if (b.delais.isNotEmpty) _Delais(b.delais),
                ]),
          ),
        ),
      ],
    );
  }
}

/// « 2 en retard » à côté du titre d'une section.
class _LateCount extends StatelessWidget {
  const _LateCount(this.list);
  final List<Demande> list;
  @override
  Widget build(BuildContext context) {
    final n = list.where((d) => d.sla?.late ?? false).length;
    if (n == 0) return const SizedBox.shrink();
    return Text('$n en retard',
        style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.hot));
  }
}

/// Rappel des délais promis aux demandeurs, en heures ouvrées.
class _Delais extends StatelessWidget {
  const _Delais(this.list);
  final List<Delai> list;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    return Section(
      'Délais de traitement',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final d in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  PrioritySignal(d.priority),
                  const SizedBox(width: 8),
                  SizedBox(width: 80, child: Text(prioLabels[d.priority]!)),
                  Expanded(
                      child: Text(
                          'prise en charge en ${d.take} · réglée en ${d.fix}',
                          style: small)),
                ]),
              ),
            Text(
                'Comptés en heures ouvrées depuis l’arrivée de la demande. Le responsable est alerté quand un délai est dépassé.',
                style: small),
          ]),
        ),
      ),
    );
  }
}

IconData categoryIcon(String c) => switch (c) {
      'ordinateur' => Icons.laptop_outlined,
      'imprimante' => Icons.print_outlined,
      'reseau' => Icons.wifi,
      'logiciel' => Icons.apps_outlined,
      'compte' => Icons.lock_outline,
      'telephone' => Icons.phone_outlined,
      'materiel' => Icons.inventory_2_outlined,
      _ => Icons.help_outline,
    };

class _ShareCard extends StatelessWidget {
  const _ShareCard(this.url);
  final String url;
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: const Text('Page du guichet pour vos collègues',
              style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
              '$url\nSans compte : ils décrivent le problème, puis voient qui s’en occupe et l’heure prévue.'),
          isThreeLine: true,
          trailing: IconButton(
            tooltip: 'Copier le lien',
            icon: const Icon(Icons.copy_outlined),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) {
                toast(context,
                    'Lien copié. Partagez-le par e-mail ou affichez-le dans les bureaux.');
              }
            },
          ),
        ),
      );
}

class _TriageCard extends StatelessWidget {
  const _TriageCard(this.d);
  final Demande d;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 4, color: prioColor(d.urgency)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(categoryIcon(d.category),
                          size: 18, color: cs.primary),
                      const SizedBox(width: 6),
                      Expanded(
                          child: Text(
                              '${d.categoryLabel} · n° ${d.id} · ${ago(d.createdAt)}',
                              style: small)),
                      Tag(urgencyLabels[d.urgency]!, hot: d.urgency >= 3),
                    ]),
                    const SizedBox(height: 6),
                    Text(d.title,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${d.name}${d.place.isEmpty ? '' : ' · ${d.place}'}',
                        style: small),
                    if (d.sla != null) ...[
                      const SizedBox(height: 8),
                      SlaTag(d.sla!),
                    ],
                    if (d.details.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(d.details,
                          maxLines: 4, overflow: TextOverflow.ellipsis),
                    ],
                    if (d.files.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      DemandeFiles(d.files)
                    ],
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      if (s.isAdmin)
                        FilledButton.icon(
                            onPressed: () => assignDemande(context, d),
                            icon: const Icon(Icons.person_add_alt),
                            label: const Text('Attribuer…')),
                      if (s.isAdmin)
                        OutlinedButton(
                            onPressed: () => takeDemande(context, d),
                            child: const Text('Je m’en occupe'))
                      else
                        FilledButton(
                            onPressed: () => takeDemande(context, d),
                            child: const Text('Je m’en occupe')),
                      if (s.isAdmin)
                        TextButton(
                            onPressed: () => closeDemande(context, d),
                            child: const Text('Clore sans suite')),
                    ]),
                  ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({required this.user, required this.list});
  final User user;
  final List<Demande> list;

  /// Le signal le plus important d'une ligne : retard, risque, en cours, bientôt, urgence.
  static Widget? badge(Demande d) => switch (d.sla) {
        final sla? when sla.late => SlaTag(sla),
        _ when d.atRisk => const _Risk(),
        _ when d.taskStatus == 'doing' => const Tag('En cours'),
        final sla? when sla.current == 'soon' => SlaTag(sla),
        _ when d.urgency >= 3 => Tag(urgencyLabels[d.urgency]!, hot: true),
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final last =
        list.lastWhere((d) => d.eta != null, orElse: () => list.first).eta;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        ListTile(
          leading: Avatar(user, size: 36),
          title: Text(user.name,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
              '${list.length} ${plural(list.length, 'demande')}${last == null ? '' : ' · la dernière prévue ${etaText(last)}'}'),
        ),
        const Divider(height: 1),
        for (final d in list)
          ListTile(
            onTap: d.taskId == null ? null : () => openTask(context, d.taskId!),
            leading: Semantics(
              label: d.taskStatus == 'blocked'
                  ? 'En pause'
                  : 'Position ${(d.ahead ?? 0) + 1}',
              child: CircleAvatar(
                radius: 15,
                backgroundColor: d.taskStatus == 'doing'
                    ? cs.primary
                    : cs.surfaceContainerHighest,
                child: d.taskStatus == 'blocked'
                    ? Icon(Icons.pause, size: 16, color: cs.onSurfaceVariant)
                    : ExcludeSemantics(
                        child: Text('${(d.ahead ?? 0) + 1}',
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: d.taskStatus == 'doing'
                                    ? cs.onPrimary
                                    : cs.onSurfaceVariant)),
                      ),
              ),
            ),
            title: Text(d.title),
            subtitle:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([
                '${d.name}${d.place.isEmpty ? '' : ' (${d.place})'}',
                if (d.taskStatus == 'blocked')
                  'en pause'
                else if (d.eta != null)
                  'prévue ${etaText(d.eta!)}${d.manual ? ' (heure fixée)' : ''}',
                if (d.reopened > 0) 'rouverte',
              ].join(' · ')),
              // Sur téléphone, le badge passe sous le texte pour laisser la place au titre.
              if (narrow && badge(d) != null)
                Padding(
                    padding: const EdgeInsets.only(top: 4), child: badge(d)),
            ]),
            trailing: narrow ? null : badge(d),
          ),
      ]),
    );
  }
}

/// L'heure prévue dépasse le délai de résolution : à redistribuer ou à avancer.
class _Risk extends StatelessWidget {
  const _Risk();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          'À ce rythme, cette demande sera réglée après son délai. Confiez-la à quelqu’un d’autre ou avancez-la dans la file.',
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 2, 8, 2),
        decoration: BoxDecoration(
            color: cs.warnBg, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.warning_amber_rounded, size: 14, color: cs.warn),
          const SizedBox(width: 4),
          Text('Prévue hors délai',
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600, color: cs.warn)),
        ]),
      ),
    );
  }
}

class _Average extends StatelessWidget {
  const _Average(this.avis);
  final List<Avis> avis;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final avg = avis.fold<int>(0, (n, a) => n + a.rating) / avis.length;
    final unsolved = avis.where((a) => !a.solved).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          ExcludeSemantics(
              child: Text(faces[avg.round().clamp(1, 5) - 1],
                  style: const TextStyle(fontSize: 40))),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${rating(avg)} / 5',
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              Text(
                'Satisfaction moyenne sur ${avis.length} ${plural(avis.length, 'avis', 'avis')} récents'
                '${unsolved > 0 ? ' · $unsolved ${plural(unsolved, 'problème')} non ${plural(unsolved, 'résolu')} signalé${unsolved > 1 ? 's' : ''}' : ''}',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Un avis : visage, résolu ou non, commentaire.
class AvisTile extends StatelessWidget {
  const AvisTile(this.a, {super.key, this.caption});
  final Avis a;
  final String? caption;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Satisfaction ${a.rating} sur 5',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(
            child: Text(faces[a.rating - 1],
                style: const TextStyle(fontSize: 28))),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(faceLabels[a.rating - 1],
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Tag(a.solved ? 'Résolu' : 'Pas résolu, rouverte',
                      hot: !a.solved),
                ]),
            if (a.comment.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('« ${a.comment} »')
            ],
            const SizedBox(height: 2),
            Text(caption ?? when(a.createdAt),
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          ]),
        ),
      ]),
    );
  }
}

/// Pièces jointes du demandeur (captures, photos).
class DemandeFiles extends StatelessWidget {
  const DemandeFiles(this.files, {super.key});
  final List<DemandeFile> files;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final f in files)
        ActionChip(
          avatar: Icon(f.isImage ? Icons.image_outlined : Icons.attach_file,
              size: 18),
          label: Text('${f.name} · ${fileSize(f.size)}'),
          onPressed: () => showFile(context, f.name,
              () => s.api!.getBytes('/api/request-files/${f.id}')),
        ),
    ]);
  }
}

/// Encadré « Demande du guichet » dans la fiche d'une tâche.
/// Les deux délais d'une demande, dans la fiche de la tâche.
class _SlaLines extends StatelessWidget {
  const _SlaLines(this.sla, {required this.atRisk});
  final Sla sla;
  final bool atRisk;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget line(String what, String by, String state) {
      final (word, color) = switch (state) {
        'met' => ('tenu', cs.ok),
        'missed' => ('dépassé', cs.hot),
        'late' => ('dépassé', cs.hot),
        'soon' => ('bientôt dépassé', cs.warn),
        _ => ('en cours', cs.onSurfaceVariant),
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$what avant ${deadline(by)} · '),
          TextSpan(
              text: word,
              style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        ])),
      );
    }

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(sla.late ? Icons.timer_off_outlined : Icons.timer_outlined,
          size: 18, color: sla.late ? cs.hot : cs.onSurfaceVariant),
      const SizedBox(width: 6),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          line('Prise en charge', sla.takeBy, sla.take),
          line('Résolution', sla.fixBy, sla.fix),
          if (atRisk)
            Text(
                'L’heure prévue dans la file dépasse le délai : confiez-la à quelqu’un d’autre ou avancez-la.',
                style: TextStyle(color: cs.warn, fontSize: 13)),
        ]),
      ),
    ]);
  }
}

class DemandeInfo extends StatelessWidget {
  const DemandeInfo(this.d,
      {super.key, required this.canWork, required this.onChanged});
  final Demande d;
  final bool canWork;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final ahead = d.ahead ?? 0;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.primary.withValues(alpha: .25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.support_agent, size: 20, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
              child: Text('Demande du guichet n° ${d.id}',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          Tag(urgencyLabels[d.urgency]!, hot: d.urgency >= 3),
        ]),
        const SizedBox(height: 6),
        SelectableText(
            '${d.name}${d.place.isEmpty ? '' : ' · ${d.place}'} · ${d.email}',
            style: small),
        if (d.sla case final sla?) ...[
          const SizedBox(height: 10),
          _SlaLines(sla, atRisk: d.atRisk),
        ],
        if (d.state == 'cancelled') ...[
          const SizedBox(height: 8),
          Text(
              '${d.name} a annulé sa demande : elle ne figure plus dans les files. Terminez ou supprimez la tâche.',
              style: TextStyle(color: cs.hot, fontWeight: FontWeight.w600)),
        ],
        if (d.inQueue) ...[
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.schedule, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(
              child: Text(d.taskStatus == 'blocked'
                  ? 'En pause : le demandeur ne voit pas d’heure prévue.'
                  : 'Le demandeur voit : ${d.eta == null ? 'heure à confirmer' : 'prévue ${etaText(d.eta!)} ${d.manual ? '(heure fixée)' : '(estimation)'}'}'
                      '${ahead > 0 ? ', $ahead ${plural(ahead, 'demande')} avant la sienne' : ', sa demande est la prochaine'}.'),
            ),
          ]),
          if (canWork)
            Wrap(spacing: 4, children: [
              TextButton.icon(
                onPressed: () async {
                  if (await planDemande(context, d)) onChanged();
                },
                icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                label: Text(d.plannedAt == null
                    ? 'Fixer l’heure d’intervention'
                    : 'Changer l’heure'),
              ),
              if (d.plannedAt != null)
                TextButton(
                  onPressed: () async {
                    if (await run(
                        context,
                        (a) => a.patch(
                            '/api/requests/${d.id}', {'planned_at': null}),
                        ok: 'Heure retirée : retour à l’estimation.')) {
                      onChanged();
                    }
                  },
                  child: const Text('Revenir à l’estimation'),
                ),
            ]),
        ],
        if (d.awaitingReview) ...[
          const SizedBox(height: 8),
          Text('Réglée : en attente de la confirmation de ${d.name}.',
              style: small),
        ],
        if (d.files.isNotEmpty) ...[
          const SizedBox(height: 10),
          DemandeFiles(d.files)
        ],
        for (final a in d.feedback) ...[
          const SizedBox(height: 12),
          AvisTile(a)
        ],
      ]),
    );
  }
}

// ---------- Actions ----------

Future<void> takeDemande(BuildContext context, Demande d) async {
  await run(context, (a) => a.post('/api/requests/${d.id}/assign', {}),
      ok: 'Demande prise en charge : elle est dans votre journée. ${d.name} est prévenu(e).');
}

Future<void> assignDemande(BuildContext context, Demande d) async {
  final s = Store.read(context);
  var who = s.me.id;
  var prio = d.urgency;
  var minutes = d.defaultMinutes > 0 ? d.defaultMinutes : 30;
  final load = <int, int>{};
  for (final r
      in s.boot!.requests.where((r) => r.inQueue && r.assigneeId != null)) {
    load[r.assigneeId!] = (load[r.assigneeId!] ?? 0) + 1;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Attribuer la demande'),
      content: SizedBox(
        width: 420,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(d.title,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: who,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Technicien'),
                items: [
                  for (final u in s.activeUsers)
                    DropdownMenuItem(
                      value: u.id,
                      child: Text(
                          '${u.name}${load[u.id] == null ? ' · file vide' : ' · ${load[u.id]} en file'}',
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => who = v ?? who,
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<int>(
                initialValue: prio,
                decoration: const InputDecoration(labelText: 'Priorité'),
                items: [
                  for (final e in prioLabels.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value))
                ],
                onChanged: (v) => prio = v ?? prio,
              ),
              const SizedBox(height: 14),
              DurationField(minutes: minutes, onChanged: (v) => minutes = v),
              const SizedBox(height: 8),
              Text(
                  'La durée sert à calculer l’heure prévue affichée au demandeur.',
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(c).colorScheme.onSurfaceVariant)),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Attribuer')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  if (minutes <= 0) return toast(context, 'Indiquez une durée.');
  await run(
    context,
    (a) => a.post('/api/requests/${d.id}/assign',
        {'assignee_id': who, 'priority': prio, 'minutes': minutes}),
    ok: who == s.me.id
        ? 'Demande prise en charge : elle est dans votre journée.'
        : 'Demande confiée à ${s.user(who).first}. ${d.name} est prévenu(e).',
  );
}

Future<void> closeDemande(BuildContext context, Demande d) async {
  final note = await showDialog<String>(
      context: context, builder: (_) => _CloseDialog(d));
  if (note == null || !context.mounted) return;
  await run(
      context, (a) => a.post('/api/requests/${d.id}/close', {'note': note}),
      ok: 'Demande close. ${d.name} est prévenu(e).');
}

/// Message au demandeur, obligatoire pour clore sans suite.
class _CloseDialog extends StatefulWidget {
  const _CloseDialog(this.d);
  final Demande d;
  @override
  State<_CloseDialog> createState() => _CloseDialogState();
}

class _CloseDialogState extends State<_CloseDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _ok() {
    final note = _text.text.trim();
    if (note.isEmpty) {
      return setState(() => _error = 'Écrivez un message au demandeur.');
    }
    Navigator.pop(context, note);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Clore sans suite'),
        content: SizedBox(
          width: 420,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    '${widget.d.name} verra ce message sur sa page de suivi et le recevra par e-mail.'),
                const SizedBox(height: 14),
                TextField(
                  controller: _text,
                  autofocus: true,
                  maxLines: 3,
                  onChanged: (_) =>
                      _error == null ? null : setState(() => _error = null),
                  decoration: InputDecoration(
                      labelText: 'Message au demandeur',
                      hintText: 'Ex. : déjà signalé, voir la demande n° 12',
                      errorText: _error),
                ),
              ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          FilledButton(onPressed: _ok, child: const Text('Clore la demande')),
        ],
      );
}

/// Le technicien annonce l'heure à laquelle il passera ; elle remplace l'estimation.
Future<bool> planDemande(BuildContext context, Demande d) async {
  final now = DateTime.now();
  final cur =
      d.plannedAt == null ? null : DateTime.tryParse(d.plannedAt!)?.toLocal();
  final init =
      cur != null && cur.isAfter(now) ? cur : now.add(const Duration(hours: 1));
  final day = await showDatePicker(
    context: context,
    initialDate: init,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 90)),
    helpText: 'Jour d’intervention',
  );
  if (day == null || !context.mounted) return false;
  final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(init),
      helpText: 'Heure d’intervention');
  if (time == null || !context.mounted) return false;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  return run(
      context,
      (a) => a.patch('/api/requests/${d.id}',
          {'planned_at': at.toUtc().toIso8601String()}),
      ok: 'Heure envoyée à ${d.name} : ${etaText(at.toIso8601String())}.');
}
