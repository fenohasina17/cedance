import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../widgets.dart';

const dayNames = [
  'dimanche',
  'lundi',
  'mardi',
  'mercredi',
  'jeudi',
  'vendredi',
  'samedi'
];

/// « 08:00 » → « 8 h », « 07:30 » → « 7 h 30 ».
String hourText(String time) {
  final p = time.split(':');
  final h = int.tryParse(p.first) ?? 0;
  final m = p.length > 1 ? p[1] : '00';
  return m == '00' ? '$h h' : '$h h $m';
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String _d(DateTime d) => DateFormat('EEE d MMM', 'fr_FR').format(d);
DateTime _local(String iso) => DateTime.parse(iso).toLocal();
DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// « le mer. 24 déc. », « du mer. 24 déc. au ven. 26 déc. »
String daysText(String from, String to) => from == to
    ? 'le ${_d(localDay(from))}'
    : 'du ${_d(localDay(from))} au ${_d(localDay(to))}';

/// Pour la carte « Astreinte » de l'équipe : qui est de garde et jusqu'à quand.
String onCallSummary(BuildContext context) {
  final st = Store.of(context);
  final c = st.boot!.oncall;
  if (c == null) {
    return 'Qui est de garde la nuit et le week-end, chacun son tour';
  }
  final who = c.userId == st.me.id ? 'vous' : st.user(c.userId).name;
  return 'De garde : $who${c.until == null ? '' : ', ${untilText(c.until!)}'}';
}

/// Astreinte : qui est de garde, chacun son tour. Hors des heures de bureau, les urgences vont à
/// cette personne seulement ; le reste attend le matin, dans la cloche.
class AstreinteScreen extends StatefulWidget {
  const AstreinteScreen({super.key});
  @override
  State<AstreinteScreen> createState() => _AstreinteScreenState();
}

class _AstreinteScreenState extends State<AstreinteScreen> {
  Astreinte? _a;
  String? _error;
  Object? _seen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Relève, remplacement ou réglage changé : on recharge.
    final b = Store.of(context).boot;
    if (!identical(b, _seen)) {
      _seen = b;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final j = await Store.read(context).api!.get('/api/astreinte') as Map;
      if (!mounted) return;
      setState(() {
        _a = Astreinte.fromJson(Map<String, dynamic>.from(j));
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() =>
            _error = e is ApiException ? e.message : 'Chargement impossible.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final a = _a;
    final List<Widget> body;
    if (_error != null) {
      body = [
        EmptyBox(_error!,
            action:
                TextButton(onPressed: _load, child: const Text('Réessayer')))
      ];
    } else if (a == null) {
      body = const [
        Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()))
      ];
    } else {
      body = [
        Text(
            'Hors des heures de bureau (${a.officeLabel}), seule la personne de garde est prévenue, et seulement pour l’urgent : les alertes urgentes de la supervision et les demandes « Plusieurs personnes bloquées » du guichet. Le reste attend le matin, dans la cloche.',
            style: small),
        const SizedBox(height: 12),
        if (a.now != null) _NowCard(a),
        if (st.isAdmin) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
                onPressed: () => tourForm(context, a),
                icon: const Icon(Icons.edit_calendar_outlined),
                label: Text(a.users.isEmpty
                    ? 'Organiser le tour'
                    : 'Modifier le tour')),
            OutlinedButton.icon(
                onPressed: () => swapForm(context, a),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Ajouter un remplacement')),
          ]),
        ],
        const SizedBox(height: 20),
        if (a.weeks.isEmpty && a.swaps.isEmpty)
          EmptyBox(st.isAdmin
              ? 'Pas encore d’astreinte. Organisez le tour : une semaine chacun, dans l’ordre choisi. Les urgences hors des heures de bureau iront alors à la personne de garde, et à elle seule.'
              : 'Le responsable n’a pas encore organisé l’astreinte.'),
        if (a.weeks.isNotEmpty)
          Section('Les prochaines semaines',
              child: CardList(children: [
                for (final (i, g) in a.weeks.indexed)
                  _WeekTile(a, g, current: i == 0)
              ])),
        if (a.swaps.isNotEmpty)
          Section('Remplacements prévus',
              child:
                  CardList(children: [for (final r in a.swaps) _SwapTile(r)])),
      ];
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Astreinte')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: body),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard(this.a);
  final Astreinte a;

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final c = a.now!;
    final u = st.user(c.userId);
    final me = c.userId == st.me.id;
    return Card(
      margin: EdgeInsets.zero,
      color: a.officeNow ? null : cs.primaryContainer.withValues(alpha: .55),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Avatar(u, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(me ? 'Vous êtes de garde' : 'De garde : ${u.name}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
              Text(
                  [
                    c.until == null
                        ? 'Sans fin prévue'
                        : _cap(untilText(c.until!)),
                    if (c.swap) 'en remplacement',
                  ].join(' · '),
                  style: small),
              const SizedBox(height: 4),
              Text(
                  a.officeNow
                      ? 'Heures de bureau : toute l’équipe est prévenue, comme d’habitude.'
                      : 'En ce moment, les urgences ${me ? 'vous' : 'lui'} sont envoyées.',
                  style: small),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _WeekTile extends StatelessWidget {
  const _WeekTile(this.a, this.g, {required this.current});
  final Astreinte a;
  final Garde g;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final u = st.user(g.userId);
    final lines = [
      'Du ${_d(_local(g.from))} au ${_d(_local(g.to))}, relève à ${hourText(a.time)}',
      for (final id in g.swaps)
        if (a.swaps.where((r) => r.id == id).firstOrNull case final r?)
          'Remplacement : ${st.user(r.userId).name}, ${daysText(r.fromDay, r.toDay)}',
    ];
    return ListTile(
      leading: Avatar(u, size: 36),
      title: Row(children: [
        Flexible(child: Text(u.name, overflow: TextOverflow.ellipsis)),
        if (current) ...[const SizedBox(width: 8), const Tag('Cette semaine')],
      ]),
      subtitle: Text(lines.join('\n')),
      trailing: st.isAdmin
          ? IconButton(
              tooltip: 'Faire remplacer',
              icon: const Icon(Icons.swap_horiz),
              onPressed: () => swapForm(context, a, week: g))
          : null,
      onTap: st.isAdmin ? () => swapForm(context, a, week: g) : null,
    );
  }
}

class _SwapTile extends StatelessWidget {
  const _SwapTile(this.r);
  final Remplacement r;

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final u = st.user(r.userId);
    final days = daysText(r.fromDay, r.toDay);
    return ListTile(
      leading: Avatar(u, size: 36),
      title: Text(u.name),
      subtitle: Text('De garde $days'),
      trailing: st.isAdmin
          ? IconButton(
              tooltip: 'Supprimer le remplacement',
              icon: const Icon(Icons.close),
              onPressed: () async {
                if (!await confirm(
                        context,
                        'Supprimer ce remplacement ?',
                        '${u.name} ne sera plus de garde $days : le tour reprend son cours, et la personne est prévenue.',
                        'Supprimer') ||
                    !context.mounted) {
                  return;
                }
                await run(context,
                    (api) => api.delete('/api/astreinte/remplacements/${r.id}'),
                    ok: 'Remplacement supprimé.');
              })
          : null,
    );
  }
}

/// Sur « Ma journée » de la personne de garde.
class OnCallBanner extends StatelessWidget {
  const OnCallBanner(this.c, {super.key});
  final OnCall c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: cs.primaryContainer.withValues(alpha: .55),
      child: ListTile(
        leading: Icon(Icons.nightlight_outlined, color: cs.primary),
        title: Text(
            c.until == null
                ? 'Vous êtes d’astreinte'
                : 'Vous êtes d’astreinte ${untilText(c.until!)}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(c.office
            ? 'Hors des heures de bureau, les alertes et les demandes urgentes vous seront envoyées.'
            : 'En ce moment, les alertes et les demandes urgentes vous sont envoyées.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const AstreinteScreen())),
      ),
    );
  }
}

Future<void> tourForm(BuildContext context, Astreinte a) =>
    showDialog(context: context, builder: (_) => _TourForm(a));

class _TourForm extends StatefulWidget {
  const _TourForm(this.a);
  final Astreinte a;
  @override
  State<_TourForm> createState() => _TourFormState();
}

class _TourFormState extends State<_TourForm> {
  late final List<int> _order = [
    for (final id in widget.a.users)
      if (Store.read(context).activeUsers.any((u) => u.id == id)) id
  ];
  late int _day = widget.a.day;
  late String _time = widget.a.time;
  late int? _current =
      widget.a.weeks.isEmpty ? null : widget.a.weeks.first.userId;
  bool _saving = false;

  void _move(int i, int by) => setState(() {
        final x = _order.removeAt(i);
        _order.insert(i + by, x);
      });

  Future<void> _save() async {
    setState(() => _saving = true);
    final cur = _order.contains(_current)
        ? _current
        : (_order.isEmpty ? null : _order.first);
    final ok = await run(
        context,
        (api) => api.patch('/api/astreinte', {
              'users': _order,
              'day': _day,
              'time': _time,
              'current': cur,
            }),
        ok: _order.isEmpty ? 'Astreinte arrêtée.' : 'Tour enregistré.');
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final others = st.activeUsers.where((u) => !_order.contains(u.id));
    final hours = {
      for (var h = 0; h < 24; h++) '${h.toString().padLeft(2, '0')}:00',
      _time,
    }.toList()
      ..sort();
    return AlertDialog(
      title: const Text('Organiser le tour'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    'Une semaine chacun, dans cet ordre. Cochez les membres qui prennent l’astreinte.',
                    style: small),
                const SizedBox(height: 4),
                for (final (i, id) in _order.indexed)
                  CheckboxListTile(
                    value: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${i + 1}. ${st.user(id).name}'),
                    onChanged: (_) => setState(() => _order.remove(id)),
                    secondary: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          tooltip: 'Monter',
                          icon: const Icon(Icons.arrow_upward),
                          onPressed: i == 0 ? null : () => _move(i, -1)),
                      IconButton(
                          tooltip: 'Descendre',
                          icon: const Icon(Icons.arrow_downward),
                          onPressed: i == _order.length - 1
                              ? null
                              : () => _move(i, 1)),
                    ]),
                  ),
                for (final u in others)
                  CheckboxListTile(
                    value: false,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text(u.name),
                    onChanged: (_) => setState(() => _order.add(u.id)),
                  ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _day,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Relève le'),
                      items: [
                        for (final d in const [1, 2, 3, 4, 5, 6, 0])
                          DropdownMenuItem(value: d, child: Text(dayNames[d]))
                      ],
                      onChanged: (v) => setState(() => _day = v ?? _day),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _time,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'à'),
                      items: [
                        for (final h in hours)
                          DropdownMenuItem(value: h, child: Text(hourText(h)))
                      ],
                      onChanged: (v) => setState(() => _time = v ?? _time),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                if (_order.isNotEmpty)
                  DropdownButtonFormField<int>(
                    key: ValueKey(_order.join(',')),
                    initialValue:
                        _order.contains(_current) ? _current : _order.first,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'De garde cette semaine'),
                    items: [
                      for (final id in _order)
                        DropdownMenuItem(
                            value: id, child: Text(st.user(id).name))
                    ],
                    onChanged: (v) => setState(() => _current = v),
                  )
                else
                  Text('Personne dans le tour : l’astreinte est arrêtée.',
                      style: small),
              ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Enregistrer')),
      ],
    );
  }
}

Future<void> swapForm(BuildContext context, Astreinte a, {Garde? week}) =>
    showDialog(context: context, builder: (_) => _SwapForm(a, week));

class _SwapForm extends StatefulWidget {
  const _SwapForm(this.a, this.week);
  final Astreinte a;
  final Garde? week;
  @override
  State<_SwapForm> createState() => _SwapFormState();
}

class _SwapFormState extends State<_SwapForm> {
  int? _who;
  // Depuis une semaine du tour : toute la semaine, de relève en relève.
  late DateTimeRange? _range = widget.week == null
      ? null
      : DateTimeRange(
          start: _dayOf(_local(widget.week!.from)),
          end: _dayOf(_local(widget.week!.to))
              .subtract(const Duration(days: 1)));
  bool _saving = false;

  Future<void> _pick() async {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    final from = _range?.start;
    final r = await showDateRangePicker(
      context: context,
      firstDate: from != null && from.isBefore(today) ? from : today,
      lastDate: today.add(const Duration(days: 365)),
      initialDateRange: _range,
      helpText: 'Jours du remplacement',
      saveText: 'OK',
    );
    if (r != null && mounted) setState(() => _range = r);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await run(
        context,
        (api) => api.post('/api/astreinte/remplacements', {
              'user_id': _who,
              'from': ymd(_range!.start),
              'to': ymd(_range!.end),
            }),
        ok: 'Remplacement enregistré : chacun est prévenu.');
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final w = widget.week;
    final r = _range;
    final h = hourText(widget.a.time);
    return AlertDialog(
      title: Text(w == null
          ? 'Ajouter un remplacement'
          : 'Remplacer ${st.user(w.userId).name}'),
      content: SizedBox(
        width: 420,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _who,
                isExpanded: true,
                decoration:
                    const InputDecoration(labelText: 'Qui assure la garde'),
                items: [
                  for (final u in st.activeUsers)
                    if (w == null || u.id != w.userId)
                      DropdownMenuItem(value: u.id, child: Text(u.name))
                ],
                onChanged: (v) => setState(() => _who = v),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.date_range),
                label: Text(r == null
                    ? 'Choisir les jours'
                    : _cap(daysText(ymd(r.start), ymd(r.end)))),
              ),
              const SizedBox(height: 8),
              Text(
                  'La garde commence le premier jour à $h et se termine le lendemain du dernier jour à $h. Chacun est prévenu.',
                  style: small),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: _saving || _who == null || r == null ? null : _save,
            child: const Text('Enregistrer')),
      ],
    );
  }
}
