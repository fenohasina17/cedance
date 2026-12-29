import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell.dart';

/// « Hier », ou « Depuis vendredi » un lundi : ce que couvre la première partie du point.
String sinceLabel(String since, String today) {
  final d = localDay(today).difference(localDay(since)).inDays;
  if (d <= 1) return 'Hier';
  if (d < 7) {
    return 'Depuis ${DateFormat('EEEE', 'fr_FR').format(localDay(since))}';
  }
  return 'Depuis le ${DateFormat('d MMMM', 'fr_FR').format(localDay(since))}';
}

/// Point du matin : un résumé à lire ensemble en 10 minutes. Pour chacun : hier, aujourd'hui, ce qui bloque.
class PointScreen extends StatefulWidget {
  const PointScreen({super.key});
  @override
  State<PointScreen> createState() => _PointScreenState();
}

class _PointScreenState extends State<PointScreen> {
  Point? _p;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final j = await Store.read(context).api!.get('/api/point');
      if (mounted) {
        setState(
            () => _p = Point.fromJson(Map<String, dynamic>.from(j as Map)));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = _p;
    return Scaffold(
      appBar: AppBar(title: const Text('Point du matin')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: _error != null
                  ? EmptyBox(_error!,
                      action: OutlinedButton(
                          onPressed: _load, child: const Text('Réessayer')))
                  : p == null
                      ? const Padding(
                          padding: EdgeInsets.all(40),
                          child: Center(child: CircularProgressIndicator()))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                              Text(
                                  DateFormat('EEEE d MMMM', 'fr_FR')
                                      .format(localDay(p.date))
                                      .capitalized,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 4),
                              Text(
                                  '10 minutes, debout devant le tableau : chacun dit ce qu’il a fait, ce qu’il fait aujourd’hui et ce qui le bloque.',
                                  style: TextStyle(color: cs.onSurfaceVariant)),
                              if (p.triage > 0) ...[
                                const SizedBox(height: 12),
                                _Triage(p.triage),
                              ],
                              const SizedBox(height: 16),
                              LayoutBuilder(builder: (context, c) {
                                final two = c.maxWidth >= 860;
                                final w =
                                    two ? (c.maxWidth - 12) / 2 : c.maxWidth;
                                return Wrap(
                                    spacing: 12,
                                    runSpacing: 12,
                                    children: [
                                      for (final m in p.members)
                                        SizedBox(
                                            width: w,
                                            child: _MemberCard(m,
                                                since:
                                                    sinceLabel(p.since, p.date),
                                                today: p.date)),
                                    ]);
                              }),
                            ]),
            ),
          ),
        ]),
      ),
    );
  }
}

extension on String {
  String get capitalized =>
      isEmpty ? this : '${this[0].toUpperCase()}${substring(1)}';
}

/// Les demandes du guichet à trier : le point est le bon moment pour les répartir.
class _Triage extends StatelessWidget {
  const _Triage(this.n);
  final int n;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
          color: cs.warnBg, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(Icons.support_agent, color: cs.warn),
        const SizedBox(width: 10),
        Expanded(
            child: Text(
                '$n ${plural(n, 'demande')} du guichet ${n > 1 ? 'attendent' : 'attend'} d’être ${n > 1 ? 'réparties' : 'répartie'}.',
                style: const TextStyle(fontWeight: FontWeight.w600))),
        TextButton(
          onPressed: () {
            Shell.tab.value = Shell.guichet;
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
          child: const Text('Ouvrir le guichet'),
        ),
      ]),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard(this.m, {required this.since, required this.today});
  final PointMember m;
  final String since, today;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final stuck = m.blocked.length + m.help.length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Avatar(s.user(m.id), size: 32),
            const SizedBox(width: 10),
            Expanded(
                child: Text(m.id == s.me.id ? '${m.name} (vous)' : m.name,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16))),
            if (m.spent > 0) Text(dur(m.spent), style: small),
          ]),
          const SizedBox(height: 6),
          _Part(
            icon: Icons.check_circle_outline,
            color: cs.ok,
            title: since,
            empty: 'Rien de terminé.',
            children: [
              for (final t in m.done) _Line(t, today: today, done: true)
            ],
          ),
          _Part(
            icon: Icons.today_outlined,
            color: cs.primary,
            title: 'Aujourd’hui',
            empty: 'Rien de prévu : à choisir ensemble.',
            children: [for (final t in m.today) _Line(t, today: today)],
          ),
          _Part(
            icon: Icons.block,
            color: stuck > 0 ? cs.hot : cs.onSurfaceVariant,
            title: 'Ce qui bloque',
            empty: 'Rien ne bloque.',
            children: [
              for (final t in m.blocked) _Line(t, today: today),
              for (final h in m.help)
                _Row(
                  taskId: h.taskId,
                  dot: cs.hot,
                  text: h.title,
                  tag: h.accepted
                      ? '${h.toName.split(' ').first} aide'
                      : 'aide demandée à ${h.toName.split(' ').first}',
                  hot: !h.accepted,
                ),
            ],
          ),
        ]),
      ),
    );
  }
}

class _Part extends StatelessWidget {
  const _Part(
      {required this.icon,
      required this.color,
      required this.title,
      required this.empty,
      required this.children});
  final IconData icon;
  final Color color;
  final String title, empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Text(title,
              style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          if (children.isNotEmpty)
            Text('  ${children.length}',
                style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
        if (children.isEmpty)
          Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 0, 4),
              child: Text(empty,
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)))
        else
          ...children,
      ]),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.t, {required this.today, this.done = false});
  final PointTask t;
  final String today;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final late = !done &&
        t.status == 'todo' &&
        t.due != null &&
        t.due!.compareTo(today) < 0;
    final tag = done
        ? t.project
        : late
            ? 'en retard'
            : t.status == 'doing'
                ? (t.progress > 0 ? 'en cours · ${t.progress} %' : 'en cours')
                : t.status == 'todo'
                    ? 'prévue aujourd’hui'
                    : null;
    return _Row(
        taskId: t.id,
        dot: prioColor(t.priority),
        text: t.title,
        tag: tag,
        hot: late);
  }
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.taskId,
      required this.dot,
      required this.text,
      this.tag,
      this.hot = false});
  final int taskId;
  final Color dot;
  final String text;
  final String? tag;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => openTask(context, taskId),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 10, 0),
            child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          ),
          Expanded(child: Text(text)),
          if (tag != null) ...[
            const SizedBox(width: 8),
            Text(tag!,
                style: TextStyle(
                    fontSize: 12,
                    color: hot ? cs.hot : cs.onSurfaceVariant,
                    fontWeight: hot ? FontWeight.w600 : null)),
          ],
        ]),
      ),
    );
  }
}
