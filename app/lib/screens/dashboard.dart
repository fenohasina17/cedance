import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'astreinte.dart';
import 'day.dart';
import 'report.dart';
import 'shell.dart';

/// Les chiffres du tableau de bord, calculés à partir des données déjà chargées (aucune route en plus).
class DashStats {
  DashStats(AppState s, DateTime now) {
    final b = s.boot!;
    final open = b.tasks.where((t) => !t.isDone).toList();
    final day = myDay(s, now);
    bool isLate(Task t) => t.due != null && dayDiff(t.due!, b.today) < 0;

    myToday = day.today.length;
    myLoad = day.today.fold(0, (n, t) => n + t.left);
    myLate = day.today.where(isLate).length;
    lateCount = open.where(isLate).length;
    doing = open.where((t) => t.status == 'doing').length;
    blocked = open.where((t) => t.status == 'blocked').length;
    openCount = open.length;
    for (final t in open) {
      byPrio[t.priority.clamp(1, 4)] = (byPrio[t.priority.clamp(1, 4)] ?? 0) + 1;
    }

    // Tâches terminées par jour, des 13 jours passés jusqu'à aujourd'hui.
    final start = DateTime(now.year, now.month, now.day);
    days = [for (var i = 13; i >= 0; i--) DateTime(start.year, start.month, start.day - i)];
    perDay = List.filled(14, 0);
    for (final t in b.tasks) {
      if (!t.isDone || t.doneAt == null) continue;
      final d = DateTime.tryParse(t.doneAt!)?.toLocal();
      if (d == null) continue;
      // En heures arrondies : un passage à l'heure d'été ne décale pas le jour.
      final k = 13 - (start.difference(DateTime(d.year, d.month, d.day)).inHours / 24).round();
      if (k < 0 || k > 13) continue;
      perDay[k]++;
      if (k >= 7) {
        t.projectId != null ? build++ : run++;
      }
    }
    done7 = perDay.sublist(7).fold(0, (a, n) => a + n);
    donePrev7 = perDay.sublist(0, 7).fold(0, (a, n) => a + n);
    final work = [for (var k = 0; k < 14; k++) if (days[k].weekday <= 5) perDay[k]];
    perWorkday = work.isEmpty ? 0 : work.fold(0, (a, n) => a + n) / work.length;

    final over = {for (final (u, n) in s.overLimit) u.id: n};
    team = [
      for (final u in s.activeUsers)
        (
          user: u,
          load: open.where((t) => t.assigneeId == u.id).fold(0, (n, t) => n + t.left),
          doing: open.where((t) => t.assigneeId == u.id && t.status == 'doing').length,
          late: open.where((t) => t.assigneeId == u.id && isLate(t)).length,
          over: over.containsKey(u.id),
        )
    ]..sort((a, b) => b.load.compareTo(a.load));

    projects = b.projects.where((p) => !p.archived).toList();
    triage = b.requests.where((d) => d.toTriage).length;
    queue = b.requests.where((d) => d.inQueue).length;
    slaLate = b.requests.where((d) => (d.toTriage || d.inQueue) && d.sla?.current == 'late').length;
    asks = b.help.where((h) => h.toId == s.me.id && h.status == 'open').toList();
  }

  late final int myToday, myLoad, myLate, lateCount, doing, blocked, openCount;
  final Map<int, int> byPrio = {};
  late final List<DateTime> days;
  late final List<int> perDay;
  late final int done7, donePrev7;
  late final double perWorkday;
  int run = 0, build = 0;
  late final List<({User user, int load, int doing, int late, bool over})> team;
  late final List<Project> projects;
  late final int triage, queue, slaLate;
  late final List<HelpRequest> asks;
}

/// Accueil : l'essentiel de l'équipe d'un coup d'œil, en grandes tuiles.
class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final st = DashStats(s, DateTime.now());
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final cols = w >= 1180 ? 3 : (w >= 720 ? 2 : 1);
      final side = w >= 720 ? 28.0 : Flat.pad;
      final panels = <Widget>[
        _Activity(st),
        _TeamLoad(st),
        _RunBuild(st),
        _Priorities(st),
        _Projects(st),
        _Guichet(st),
      ];
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          _Hero(st, side: side, wide: w >= 720),
          Padding(
            padding: EdgeInsets.fromLTRB(side, Flat.gap + 8, side, 96),
            child: cols == 1
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final p in panels) Padding(padding: const EdgeInsets.only(bottom: Flat.gap), child: p),
                  ])
                : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (var c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: Flat.gap),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          for (var k = c; k < panels.length; k += cols)
                            Padding(padding: const EdgeInsets.only(bottom: Flat.gap), child: panels[k]),
                        ]),
                      ),
                    ],
                  ]),
          ),
        ],
      );
    });
  }
}

String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
String _hours(int minutes) => minutes <= 0 ? '0 h' : dur(minutes);

/// Bandeau prune, dans le prolongement de la barre du haut : bonjour, puis quatre chiffres clés.
class _Hero extends StatelessWidget {
  const _Hero(this.st, {required this.side, required this.wide});
  final DashStats st;
  final double side;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final b = s.boot!;
    final mine = st.myToday == 0
        ? 'Rien de prévu pour vous aujourd’hui.'
        : '${st.myToday} ${plural(st.myToday, 'tâche')} pour vous aujourd’hui, ${_hours(st.myLoad)} de travail estimé.';
    final trend = st.done7 - st.donePrev7;
    final kpis = [
      _Kpi(
        label: 'À faire aujourd’hui',
        value: st.myToday,
        detail: st.myLoad > 0 ? '${_hours(st.myLoad)} estimées' : 'Journée libre',
        icon: Icons.today,
        onTap: () => Shell.tab.value = Shell.day,
      ),
      _Kpi(
        label: 'En retard',
        value: st.lateCount,
        detail: st.lateCount == 0 ? 'Tout est à l’heure' : (st.myLate > 0 ? 'dont ${st.myLate} pour vous' : 'pour l’équipe'),
        icon: Icons.schedule,
        fill: st.lateCount > 0 ? Flat.coral : null,
        onTap: () => Shell.showBoard(),
      ),
      _Kpi(
        label: 'En cours',
        value: st.doing,
        detail: st.blocked > 0 ? '${st.blocked} ${plural(st.blocked, 'bloquée')}' : 'sur ${st.openCount} ${plural(st.openCount, 'ouverte')}',
        icon: Icons.play_arrow_rounded,
        onTap: () => Shell.showBoard(),
      ),
      _Kpi(
        label: 'Terminées · 7 jours',
        value: st.done7,
        detail: trend == 0
            ? 'Autant que la semaine d’avant'
            : '${trend > 0 ? '+' : '−'}${trend.abs()} par rapport à la semaine d’avant',
        icon: trend > 0 ? Icons.trending_up : (trend < 0 ? Icons.trending_down : Icons.trending_flat),
        fill: st.done7 > 0 ? Flat.green : null,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportScreen())),
      ),
    ];
    return Container(
      color: cs.side,
      padding: EdgeInsets.fromLTRB(side, 4, side, wide ? 28 : 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_cap(DateFormat('EEEE d MMMM', 'fr_FR').format(now)),
            style: const TextStyle(color: Color(0xFFE6D3E1), fontWeight: FontWeight.w500)),
        const SizedBox(height: 2),
        Text('${now.hour < 18 ? 'Bonjour' : 'Bonsoir'} ${s.me.first}',
            style: TextStyle(color: Colors.white, fontSize: wide ? 34 : 28, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -.5)),
        const SizedBox(height: 6),
        Text(mine, style: const TextStyle(color: Color(0xFFF3E7F0), fontSize: 15)),
        if (st.asks.isNotEmpty || b.oncall != null) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (st.asks.isNotEmpty)
              _Pill(
                icon: Icons.support_agent,
                text: st.asks.length == 1
                    ? '${s.user(st.asks.first.fromId).first} a besoin de vous'
                    : '${st.asks.length} demandes d’aide pour vous',
                fill: Flat.coral,
                onTap: () => Shell.tab.value = Shell.day,
              ),
            if (b.oncall != null)
              _Pill(
                icon: Icons.nightlight_round,
                text: onCallSummary(context),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AstreinteScreen())),
              ),
          ]),
        ],
        SizedBox(height: wide ? 24 : 18),
        if (wide)
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var k = 0; k < kpis.length; k++) ...[
                if (k > 0) const SizedBox(width: Flat.gap),
                Expanded(child: kpis[k]),
              ],
            ]),
          )
        else
          Column(children: [
            for (var r = 0; r < 2; r++) ...[
              if (r > 0) const SizedBox(height: Flat.gap),
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: kpis[r * 2]),
                  const SizedBox(width: Flat.gap),
                  Expanded(child: kpis[r * 2 + 1]),
                ]),
              ),
            ],
          ]),
      ]),
    );
  }
}

/// Grand chiffre sur le bandeau : aplat translucide, ou couleur franche quand il faut agir.
class _Kpi extends StatelessWidget {
  const _Kpi({required this.label, required this.value, required this.detail, required this.icon, required this.onTap, this.fill});
  final String label, detail;
  final int value;
  final IconData icon;
  final Color? fill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$label : $value. $detail',
      excludeSemantics: true,
      child: Material(
        color: fill ?? Colors.white.withValues(alpha: .1),
        borderRadius: Flat.r,
        child: InkWell(
          borderRadius: Flat.r,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Flat.pad),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                ),
                Icon(icon, color: Colors.white, size: 20),
              ]),
              const SizedBox(height: 6),
              Text('$value',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 40,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()])),
              const SizedBox(height: 4),
              Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFF3E7F0), fontSize: 12.5)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, required this.onTap, this.fill});
  final IconData icon;
  final String text;
  final Color? fill;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: fill ?? Colors.white.withValues(alpha: .14),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ]),
          ),
        ),
      );
}

/// Tuile blanche à plat : un titre, un sous-titre, son contenu ; toute la tuile s'ouvre d'un geste.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.subtitle, this.onTap, this.action});
  final String title;
  final String? subtitle, action;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.tile,
      borderRadius: Flat.r,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Flat.pad + 2, Flat.pad, Flat.pad + 2, Flat.pad + 2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                    ),
                ]),
              ),
              if (onTap != null)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (action != null) Text(action!, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                  Icon(Icons.chevron_right, color: cs.primary, size: 20),
                ]),
            ]),
            const SizedBox(height: 14),
            child,
          ]),
        ),
      ),
    );
  }
}

/// Barre horizontale pleine, sans coins arrondis à l'intérieur : la base des graphiques plats.
class _Bar extends StatelessWidget {
  const _Bar(this.parts, {this.height = 12});
  final List<(int, Color)> parts;
  final double height;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = parts.fold(0, (n, p) => n + p.$1);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: total == 0
            ? ColoredBox(color: cs.surfaceContainerHighest)
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (n, c) in parts)
                  if (n > 0) Expanded(flex: n, child: ColoredBox(color: c)),
              ]),
      ),
    );
  }
}

class _Activity extends StatelessWidget {
  const _Activity(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final top = st.perDay.fold(1, (m, n) => n > m ? n : m);
    const letters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
    final avg = st.perWorkday.toStringAsFixed(1).replaceAll('.', ',');
    return _Panel(
      title: 'Activité',
      subtitle: 'Tâches terminées par jour, sur 14 jours',
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportScreen())),
      action: 'Rapport',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var k = 0; k < 14; k++)
              Expanded(
                child: Tooltip(
                  message: '${_cap(DateFormat('EEEE d MMMM', 'fr_FR').format(st.days[k]))} : ${st.perDay[k]} ${plural(st.perDay[k], 'terminée')}',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.5),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (st.perDay[k] > 0)
                        Text('${st.perDay[k]}',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: k == 13 ? cs.primary : cs.onSurfaceVariant)),
                      const SizedBox(height: 3),
                      Container(
                        height: st.perDay[k] == 0 ? 4 : 4 + 84 * st.perDay[k] / top,
                        decoration: BoxDecoration(
                          color: st.perDay[k] == 0
                              ? cs.surfaceContainerHighest
                              : (k == 13 ? cs.primary : cs.primary.withValues(alpha: k >= 7 ? .7 : .4)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Row(children: [
          for (var k = 0; k < 14; k++)
            Expanded(
              child: Text(k == 13 ? 'Auj.' : letters[st.days[k].weekday - 1],
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: k == 13 ? FontWeight.w700 : FontWeight.w500,
                      color: k == 13 ? cs.primary : cs.onSurfaceVariant)),
            ),
        ]),
        const SizedBox(height: 12),
        Text('En moyenne $avg par jour ouvré', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _TeamLoad extends StatelessWidget {
  const _TeamLoad(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    // L'échelle : une journée de 8 h, ou la plus grosse charge si elle dépasse.
    final scale = st.team.fold(480, (m, r) => r.load > m ? r.load : m);
    final total = st.team.fold(0, (n, r) => n + r.load);
    return _Panel(
      title: 'Charge de l’équipe',
      subtitle: 'Travail restant estimé : ${_hours(total)}',
      onTap: () => Shell.tab.value = Shell.team,
      action: 'Équipe',
      child: Column(children: [
        for (final r in st.team)
          InkWell(
            borderRadius: Flat.rSmall,
            onTap: () => Shell.showBoard(who: '${r.user.id}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Avatar(r.user, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(
                        child: Text(r.user.id == s.me.id ? '${r.user.first} (vous)' : r.user.first,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      if (r.over)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Tag('${r.doing} en cours', hot: true),
                        ),
                      if (r.late > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text('${r.late} en retard', style: TextStyle(fontSize: 12, color: cs.hot, fontWeight: FontWeight.w700)),
                        ),
                      const SizedBox(width: 8),
                      Text(_hours(r.load),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
                    ]),
                    const SizedBox(height: 6),
                    _Bar([
                      (r.load, r.load > 480 ? cs.hot : Flat.person(r.user.id)),
                      (scale - r.load, cs.surfaceContainerHighest),
                    ], height: 8),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _RunBuild extends StatelessWidget {
  const _RunBuild(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = st.run + st.build;
    final pct = total == 0 ? 0 : (st.build * 100 / total).round();
    Widget legend(Color c, String label, int n, String help) => Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 12, height: 12, margin: const EdgeInsets.only(top: 3), decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$label · $n', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(help, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
          ]),
        );
    return _Panel(
      title: 'Run / Build',
      subtitle: 'Tâches terminées sur 7 jours',
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportScreen())),
      action: 'Rapport',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(total == 0 ? '—' : '$pct %',
              style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800, height: 1, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(total == 0 ? 'rien de terminé' : 'en Build', style: TextStyle(color: cs.onSurfaceVariant)),
          ),
        ]),
        const SizedBox(height: 12),
        _Bar([(st.run, Brand.run), (st.build, Brand.build)], height: 14),
        const SizedBox(height: 12),
        Row(children: [
          legend(Brand.run, 'Run', st.run, 'Maintenir, dépanner'),
          legend(Brand.build, 'Build', st.build, 'Tâches de projet'),
        ]),
      ]),
    );
  }
}

class _Priorities extends StatelessWidget {
  const _Priorities(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _Panel(
      title: 'Priorités',
      subtitle: '${st.openCount} ${plural(st.openCount, 'tâche')} ${plural(st.openCount, 'ouverte')} dans l’équipe',
      onTap: () => Shell.showBoard(),
      action: 'Tableau',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Bar([for (final p in [4, 3, 2, 1]) (st.byPrio[p] ?? 0, prioColor(p))], height: 14),
        const SizedBox(height: 14),
        Row(children: [
          for (final p in [4, 3, 2, 1])
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 22, height: 4, decoration: BoxDecoration(color: prioColor(p), borderRadius: BorderRadius.circular(2))),
                const SizedBox(height: 6),
                Text('${st.byPrio[p] ?? 0}',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        color: p == 4 && (st.byPrio[4] ?? 0) > 0 ? cs.hot : null,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                Text(prioLabels[p]!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
        ]),
      ]),
    );
  }
}

class _Projects extends StatelessWidget {
  const _Projects(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = st.projects.take(4).toList();
    return _Panel(
      title: 'Projets',
      subtitle: st.projects.isEmpty
          ? 'Aucun projet en cours'
          : '${st.projects.length} ${plural(st.projects.length, 'projet')} en cours',
      onTap: () => Shell.open(context, Shell.projects),
      action: 'Tous',
      child: shown.isEmpty
          ? Text('Créez un projet pour regrouper ses tâches et suivre son avancement.', style: TextStyle(color: cs.onSurfaceVariant))
          : Column(children: [
              for (final p in shown)
                InkWell(
                  borderRadius: Flat.rSmall,
                  onTap: () => Shell.showBoard(type: '${p.id}'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                        Text('${p.progress} %', style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
                      ]),
                      const SizedBox(height: 6),
                      _Bar([(p.progress, p.progress >= 100 ? cs.ok : cs.primary), (100 - p.progress, cs.surfaceContainerHighest)], height: 8),
                      const SizedBox(height: 4),
                      Text('${p.done}/${p.total} ${plural(p.total, 'tâche')}${p.due != null ? ' · échéance le ${shortDate(p.due!)}' : ''}',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
            ]),
    );
  }
}

class _Guichet extends StatelessWidget {
  const _Guichet(this.st);
  final DashStats st;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget n(int v, String label, {bool hot = false}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$v',
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                    color: hot && v > 0 ? cs.hot : null,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
        );
    return _Panel(
      title: 'Guichet',
      subtitle: 'Demandes des collègues',
      onTap: () => Shell.tab.value = Shell.guichet,
      action: 'Ouvrir',
      child: Row(children: [
        n(st.triage, 'à trier', hot: true),
        n(st.queue, 'en cours'),
        n(st.slaLate, 'délai dépassé', hot: true),
      ]),
    );
  }
}
