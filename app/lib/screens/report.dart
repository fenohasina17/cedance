import 'package:file_saver/file_saver.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// Rapport hebdomadaire KPI : Run (tâches ponctuelles et quotidiennes) / Build (tâches de projet).
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});
  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  late DateTime _monday;
  Report? _r;
  String? _error;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    final d = DateTime(n.year, n.month, n.day);
    _monday = d.subtract(Duration(days: d.weekday - 1));
    _load();
  }

  Map<String, String> get _range =>
      {'from': ymd(_monday), 'to': ymd(_monday.add(const Duration(days: 6)))};

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final j = await Store.read(context).api!.getQuery('/api/report', _range);
      if (mounted) {
        setState(
            () => _r = Report.fromJson(Map<String, dynamic>.from(j as Map)));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _week(int delta) {
    setState(() {
      _monday = _monday.add(Duration(days: 7 * delta));
      _r = null;
    });
    _load();
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final bytes =
          await Store.read(context).api!.getBytes('/api/report.csv', _range);
      final where = await FileSaver.instance.saveFile(
        name: 'rapport-${_range['from']}-au-${_range['to']}',
        bytes: bytes,
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      if (mounted) {
        toast(
            context,
            where.isEmpty
                ? 'Rapport enregistré.'
                : 'Rapport enregistré : $where');
      }
    } catch (e) {
      if (mounted) {
        toast(context, e is ApiException ? e.message : 'Export impossible.');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final r = _r;
    final end = _monday.add(const Duration(days: 6));
    final isCurrent = DateTime.now().isBefore(end.add(const Duration(days: 1)));

    Widget metric(String label, String value, {Color? color}) => Container(
          width: 160,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(10)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: small),
            const SizedBox(height: 4),
            Text(value,
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w700, color: color)),
          ]),
        );
    String h(int m) => dur(m).isEmpty ? '0 h' : dur(m);
    String pct(int a, int total) =>
        total == 0 ? '—' : '${(a * 100 / total).round()} %';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Rapport de la semaine'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: _exporting || r == null ? null : _export,
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Exporter pour Excel'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      IconButton(
                          tooltip: 'Semaine précédente',
                          onPressed: () => _week(-1),
                          icon: const Icon(Icons.chevron_left)),
                      Expanded(
                        child: Text(
                            'Du ${longDate(ymd(_monday))} au ${longDate(ymd(end))}',
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      IconButton(
                          tooltip: 'Semaine suivante',
                          onPressed: isCurrent ? null : () => _week(1),
                          icon: const Icon(Icons.chevron_right)),
                    ]),
                    const SizedBox(height: 12),
                    if (_error != null)
                      EmptyBox(_error!,
                          action: OutlinedButton(
                              onPressed: _load, child: const Text('Réessayer')))
                    else if (r == null)
                      const Padding(
                          padding: EdgeInsets.all(40),
                          child: Center(child: CircularProgressIndicator()))
                    else ...[
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        metric('Tâches terminées', '${r.totals.done}'),
                        metric('Temps passé', h(r.totals.spent)),
                        metric('Prévu (terminées)', h(r.totals.planned)),
                        metric('Terminées en retard', '${r.totals.late}',
                            color: r.totals.late > 0 ? cs.hot : null),
                      ]),
                      const SizedBox(height: 20),
                      Section(
                        'Run / Build',
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SplitBar(
                                      run: r.totals.runSpent,
                                      buildMin: r.totals.buildSpent,
                                      target: r.buildTarget),
                                  const SizedBox(height: 12),
                                  Wrap(spacing: 24, runSpacing: 8, children: [
                                    _Legend(
                                        color: const Color(0xFF7F77DD),
                                        label: 'Run',
                                        detail:
                                            '${h(r.totals.runSpent)} · ${pct(r.totals.runSpent, r.totals.spent)} · ${r.totals.runDone} ${plural(r.totals.runDone, 'terminée')}'),
                                    _Legend(
                                        color: const Color(0xFFD85A30),
                                        label: 'Build',
                                        detail:
                                            '${h(r.totals.buildSpent)} · ${pct(r.totals.buildSpent, r.totals.spent)} · ${r.totals.buildDone} ${plural(r.totals.buildDone, 'terminée')}'),
                                  ]),
                                  if (r.buildTarget > 0) ...[
                                    const SizedBox(height: 12),
                                    _BuildGoal(r.totals, r.buildTarget),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                      'Run : tâches ponctuelles et quotidiennes (exploitation). Build : tâches rattachées à un projet. Temps passé = chronomètre et saisies de la semaine.',
                                      style: small),
                                ]),
                          ),
                        ),
                      ),
                      if (r.guichet != null) _GuichetReport(r.guichet!),
                      Section(
                        'Par membre',
                        child: CardList(children: [
                          for (final m in r.members)
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Expanded(
                                          child: Text(m.name,
                                              style: const TextStyle(
                                                  fontWeight:
                                                      FontWeight.w700))),
                                      Text(
                                          '${m.done} ${plural(m.done, 'terminée')} · ${h(m.spent)}'),
                                    ]),
                                    const SizedBox(height: 8),
                                    _SplitBar(
                                        run: m.runSpent,
                                        buildMin: m.buildSpent,
                                        height: 8),
                                    const SizedBox(height: 6),
                                    Text(
                                        'Run ${h(m.runSpent)} · Build ${h(m.buildSpent)}${m.buildShare != null ? ' (${m.buildShare} %)' : ''}${m.late > 0 ? ' · ${m.late} en retard' : ''}'
                                        '${m.satisfaction != null ? ' · guichet ${rating(m.satisfaction!)}/5 (${m.rated} avis)' : ''}',
                                        style: small),
                                  ]),
                            ),
                        ]),
                      ),
                      Section(
                        'Tâches de la semaine (${r.tasks.length})',
                        child: r.tasks.isEmpty
                            ? const EmptyBox(
                                'Aucune tâche terminée ni temps saisi sur cette semaine.')
                            : CardList(children: [
                                for (final t in r.tasks) _TaskRow(t)
                              ]),
                      ),
                    ],
                  ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Guichet : demandes reçues et réglées dans la semaine, satisfaction des demandeurs.
/// « 90 % (9/10) »
String _pct(int ok, int n) => '${(ok * 100 / n).round()} % ($ok/$n)';

class _GuichetReport extends StatelessWidget {
  const _GuichetReport(this.g);
  final GuichetStats g;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final sat = g.satisfaction;
    return Section(
      'Guichet',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 28, runSpacing: 12, children: [
              for (final (label, value, hot) in [
                ('Demandes reçues', '${g.received}', false),
                ('Réglées', '${g.resolved}', false),
                (
                  'Satisfaction',
                  sat == null
                      ? '—'
                      : '${faces[sat.round().clamp(1, 5) - 1]} ${rating(sat)} / 5',
                  false
                ),
                ('Signalées non résolues', '${g.unsolved}', g.unsolved > 0),
                if (g.taken > 0)
                  (
                    'Prises en charge à temps',
                    _pct(g.takenOk, g.taken),
                    g.takenOk < g.taken
                  ),
                if (g.resolvedSla > 0)
                  (
                    'Réglées à temps',
                    _pct(g.resolvedOk, g.resolvedSla),
                    g.resolvedOk < g.resolvedSla
                  ),
              ])
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: small),
                  Text(value,
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: hot ? cs.hot : null)),
                ]),
            ]),
            if (sat != null) ...[
              const SizedBox(height: 4),
              Text(
                  'Sur ${g.rated} avis donnés par les demandeurs cette semaine.',
                  style: small),
            ],
            if (g.comments.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Divider(height: 1),
              for (final c in g.comments.take(6))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                            child: Text(faces[c.rating - 1],
                                style: const TextStyle(fontSize: 22))),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('« ${c.comment} »'),
                                Text(
                                    '${c.name}${c.assigneeId == null ? '' : ' → ${s.user(c.assigneeId).first}'}${c.solved ? '' : ' · pas résolu'}',
                                    style: small),
                              ]),
                        ),
                      ]),
                ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Objectif Build : atteint ou non, et combien de temps il aurait fallu de plus sur les projets.
class _BuildGoal extends StatelessWidget {
  const _BuildGoal(this.totals, this.target);
  final ReportLine totals;
  final int target;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final share = totals.buildShare;
    final (IconData icon, Color color, String text) = switch (share) {
      null => (
          Icons.flag_outlined,
          cs.onSurfaceVariant,
          'Objectif : au moins $target % du temps sur les projets. Aucun temps saisi cette semaine.'
        ),
      final s when s >= target => (
          Icons.check_circle_outline,
          cs.ok,
          'Objectif atteint : $s % du temps sur les projets, pour au moins $target %.'
        ),
      final s => (
          Icons.warning_amber_rounded,
          cs.hot,
          'Objectif non atteint : $s % du temps sur les projets, pour au moins $target %. '
              'Le Run déborde : il aurait fallu ${dur((target * totals.spent / 100 - totals.buildSpent).ceil())} de plus sur les projets.'
        ),
    };
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(width: 8),
      Expanded(
          child: Text(text,
              style: TextStyle(
                  color: share == null ? cs.onSurfaceVariant : color,
                  fontWeight: share == null ? null : FontWeight.w600))),
    ]);
  }
}

class _SplitBar extends StatelessWidget {
  const _SplitBar(
      {required this.run,
      required this.buildMin,
      this.height = 14,
      this.target = 0});
  final int run, buildMin;
  final double height;

  /// Objectif Build en % : un repère à (100 − objectif) % de la barre.
  final int target;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bar = _bar(cs);
    if (target <= 0 || target >= 100) return bar;
    return Semantics(
      container: true,
      label: 'Objectif : au moins $target % de Build',
      child: SizedBox(
        height: height + 10,
        child: Stack(alignment: Alignment.center, children: [
          bar,
          Align(
            alignment: Alignment((100 - target) / 50 - 1, 0),
            child: Container(
                width: 3,
                decoration: BoxDecoration(
                    color: cs.onSurface,
                    borderRadius: BorderRadius.circular(2))),
          ),
        ]),
      ),
    );
  }

  Widget _bar(ColorScheme cs) {
    final build = buildMin;
    final total = run + build;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: total == 0
            ? Container(color: cs.surfaceContainerHighest)
            : Row(children: [
                if (run > 0)
                  Expanded(
                      flex: run,
                      child: Container(color: const Color(0xFF7F77DD))),
                if (build > 0)
                  Expanded(
                      flex: build,
                      child: Container(color: const Color(0xFFD85A30))),
              ]),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(
      {required this.color, required this.label, required this.detail});
  final Color color;
  final String label, detail;
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(width: 6),
        Text(detail),
      ]);
}

class _TaskRow extends StatelessWidget {
  const _TaskRow(this.t);
  final ReportTask t;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      onTap: s.task(t.id) == null ? null : () => openTask(context, t.id),
      leading: Tag(t.build ? 'Build' : 'Run', hot: t.build),
      title: Text(t.title),
      subtitle: Text([
        s.user(t.assigneeId).first,
        if (t.project != null) t.project!,
        statusLabels[t.status] ?? t.status,
        if (t.late) 'en retard',
      ].join(' · ')),
      trailing: Text(
        '${dur(t.spent).isEmpty ? '0' : dur(t.spent)} / ${dur(t.planned).isEmpty ? '—' : dur(t.planned)}',
        style: TextStyle(
            color: t.planned > 0 && t.spent > t.planned ? cs.hot : null,
            fontWeight: FontWeight.w600),
      ),
    );
  }
}
