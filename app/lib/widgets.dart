import 'dart:async';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';

import 'format.dart';
import 'labels.dart';
import 'mentions.dart';
import 'models.dart';
import 'screens/solutions.dart';
import 'screens/task_detail.dart';
import 'store.dart';
import 'theme.dart';

/// Donne accès à l'état depuis n'importe quel écran, et reconstruit à chaque changement.
class Store extends InheritedNotifier<AppState> {
  const Store({super.key, required AppState state, required super.child})
      : super(notifier: state);
  static AppState of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<Store>()!.notifier!;
  static AppState read(BuildContext c) =>
      c.getInheritedWidgetOfExactType<Store>()!.notifier!;
}

/// Messagerie de l'application : pour un message affiché après la fermeture d'un écran.
final rootMessenger = GlobalKey<ScaffoldMessengerState>();

/// Navigation de l'application : pour ouvrir un écran depuis une alerte ou un message.
final navigatorKey = GlobalKey<NavigatorState>();

SnackBar _snack(String msg, [SnackBarAction? action]) => SnackBar(
    content: Text(msg),
    action: action,
    persist: false,
    behavior: SnackBarBehavior.floating,
    duration: Duration(seconds: action == null ? 4 : 8));

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(_snack(msg));
}

void toastRoot(String msg, {SnackBarAction? action}) {
  rootMessenger.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(_snack(msg, action));
}

/// Lance une action serveur et affiche le message d'erreur ou de réussite.
/// Si le serveur trouve ce qui ressemble à un mot de passe, on demande d'abord : masquer, modifier ou envoyer quand même.
Future<bool> run(BuildContext context, Future<dynamic> Function(dynamic api) fn,
    {String? ok}) async {
  final st = Store.read(context);
  var err = await st.act((a) => fn(a));
  var done = ok;
  if (st.lastError?.secret case final secret? when context.mounted) {
    final choice = await secretDialog(context, secret);
    if (choice == null || !context.mounted) return false;
    err = await st.act((a) => runZoned(() => fn(a), zoneValues: {secretChoice: choice}));
    if (choice == 'mask') done = '${ok ?? ''} Le mot de passe a été masqué.'.trim();
  }
  if (!context.mounted) return err == null;
  final wip = st.lastResult is Map ? (st.lastResult as Map)['wip'] : null;
  final named = st.lastResult is Map ? (st.lastResult as Map)['mentioned'] : null;
  final waiting = st.lastResult is Map ? (st.lastResult as Map)['waiting'] : null;
  final wait = waiting is List && waiting.isNotEmpty ? waitingText(waiting) : null;
  if (named is List && named.isNotEmpty) done = '${done ?? 'Message envoyé.'} ${mentionedText(named)}';
  if (err != null) {
    toast(context, err);
  } else if (wip is Map) {
    toast(context, [wipText(wip, st.me.id), if (wait != null) wait].join(' '));
  } else if (wait != null || done != null) {
    toast(context, [if (done != null) done, if (wait != null) wait].join(' '));
  }
  return err == null;
}

/// « Vous avez maintenant 4 tâches en cours… » : la réponse du serveur quand une tâche dépasse la limite.
String wipText(Map w, int meId) {
  final n = w['count'], limit = w['limit'];
  return w['user_id'] == meId
      ? 'Vous avez maintenant $n tâches en cours, pour une limite de $limit. Terminez-en une avant d’en commencer une autre.'
      : '${w['name']} a maintenant $n tâches en cours, pour une limite de $limit.';
}

/// Garde-fou : un texte ou un fichier semble contenir un mot de passe. Renvoie « mask », « keep » ou null (ne rien envoyer).
Future<String?> secretDialog(BuildContext context, Map secret) {
  final kinds = [for (final k in secret['kinds'] as List? ?? const []) '$k'];
  final what = kinds.isEmpty
      ? 'un mot de passe'
      : kinds.length == 1 ? kinds.first : '${kinds.sublist(0, kinds.length - 1).join(', ')} et ${kinds.last}';
  final file = secret['maskable'] == false;
  final preview = '${secret['preview'] ?? ''}';
  return showDialog<String>(
    context: context,
    builder: (c) {
      final cs = Theme.of(c).colorScheme;
      return AlertDialog(
        icon: Icon(Icons.password, color: cs.error),
        title: Text(file ? 'Des mots de passe dans ce fichier ?' : 'Un mot de passe dans ce texte ?'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${file ? 'Ce fichier' : 'Ce texte'} semble contenir $what.'),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: .7), borderRadius: BorderRadius.circular(8)),
                child: Text(preview, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
              ),
            ],
            const SizedBox(height: 10),
            Text(
                'Toute l’équipe peut lire la tâche, et son historique garde tout. Rangez plutôt ${file ? 'les mots de passe' : 'le mot de passe'} dans le gestionnaire de mots de passe de l’équipe, et indiquez où le trouver.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: const Text('Envoyer quand même')),
          if (file)
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Ne pas l’envoyer'))
          else ...[
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Modifier')),
            FilledButton(onPressed: () => Navigator.pop(c, 'mask'), child: const Text('Masquer et envoyer')),
          ],
        ],
      );
    },
  );
}

/// Ouvre la fiche d'une tâche : page entière sur téléphone, panneau à droite sur grand écran.
void openTask(BuildContext context, int id) {
  if (MediaQuery.sizeOf(context).width < 1000) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => TaskDetailScreen(taskId: id)));
    return;
  }
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fermer la tâche',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (c, _, __) => Align(
      alignment: Alignment.centerRight,
      child: Material(
        // À plat : un trait à gauche plutôt qu'une ombre.
        shape: Border(left: BorderSide(color: Theme.of(c).colorScheme.outlineVariant)),
        // Messagerie propre au panneau : sinon chaque message s'affiche aussi sur la page derrière.
        child: SizedBox(
            width: 620,
            height: double.infinity,
            child: ScaffoldMessenger(child: TaskDetailScreen(taskId: id))),
      ),
    ),
    transitionBuilder: (c, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

/// Enregistre un fichier téléchargé (dossier Téléchargements, ou le navigateur).
Future<void> saveBytes(
    BuildContext context, String name, Uint8List bytes) async {
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot + 1) : '';
  try {
    final where = await FileSaver.instance.saveFile(
        name: base, bytes: bytes, fileExtension: ext, mimeType: MimeType.other);
    if (context.mounted) {
      toast(
          context,
          where.isEmpty
              ? 'Fichier enregistré.'
              : 'Fichier enregistré : $where');
    }
  } catch (_) {
    if (context.mounted) {
      toast(context, 'Enregistrement du fichier impossible.');
    }
  }
}

/// Affiche une image en grand (avec « Enregistrer »), ou enregistre directement les autres fichiers.
Future<void> showFile(BuildContext context, String name,
    Future<Uint8List> Function() fetch) async {
  Uint8List bytes;
  try {
    bytes = await fetch();
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message);
    return;
  }
  if (!context.mounted) return;
  if (!RegExp(r'\.(png|jpe?g|gif|webp)$', caseSensitive: false).hasMatch(name)) {
    return saveBytes(context, name, bytes);
  }
  showDialog(
    context: context,
    builder: (c) => Dialog(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
            child: InteractiveViewer(
                child: Image.memory(bytes, fit: BoxFit.contain))),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('Fermer')),
            const SizedBox(width: 8),
            FilledButton.icon(
                onPressed: () => saveBytes(context, name, bytes),
                icon: const Icon(Icons.download),
                label: const Text('Enregistrer')),
          ]),
        ),
      ]),
    ),
  );
}

String clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// Texte qui se met à jour chaque seconde (chronomètre).
class Ticker extends StatefulWidget {
  const Ticker({super.key, required this.builder});
  final Widget Function(BuildContext) builder;
  @override
  State<Ticker> createState() => _TickerState();
}

class _TickerState extends State<Ticker> {
  late final Timer _t =
      Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Démarre ou arrête le chronomètre sur une tâche.
Future<void> toggleTimer(BuildContext context, Task t) {
  final running = Store.read(context).me.timerTaskId == t.id;
  return run(
      context,
      (a) => a.post(
          '/api/tasks/${t.id}/timer', {'action': running ? 'stop' : 'start'}),
      ok: running
          ? 'Chronomètre arrêté.'
          : 'Chronomètre lancé sur « ${t.title} ».');
}

/// Bandeau du chronomètre en cours, visible sur tous les écrans.
class TimerBanner extends StatelessWidget {
  const TimerBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final id = s.me.timerTaskId, start = s.me.timerStart;
    if (id == null || start == null) return const SizedBox.shrink();
    final t = s.task(id);
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primary,
      child: InkWell(
        onTap: () => openTask(context, id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(children: [
            Icon(Icons.timer_outlined, color: cs.onPrimary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(t?.title ?? 'Tâche',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: cs.onPrimary,
                      fontWeight: FontWeight.w600)),
            ),
            Ticker(
              builder: (c) => Text(clock(DateTime.now().difference(start)),
                  style: TextStyle(
                      color: cs.onPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 4),
            if (t != null)
              IconButton(
                tooltip: 'Arrêter le chronomètre',
                icon: Icon(Icons.stop_circle_outlined,
                    color: cs.onPrimary),
                onPressed: () => toggleTimer(context, t),
              ),
          ]),
        ),
      ),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar(this.user, {super.key, this.size = 28});
  final User user;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: user.name,
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: user.id == 0 ? cs.surfaceContainerHighest : Flat.person(user.id),
        child: Text(user.initials,
            style: TextStyle(
                fontSize: size * .4,
                fontWeight: FontWeight.w700,
                color: user.id == 0 ? cs.onSurfaceVariant : Colors.white)),
      ),
    );
  }
}

/// Quatre barres de hauteur croissante, comme dans l'application web.
class PrioritySignal extends StatelessWidget {
  const PrioritySignal(this.priority, {super.key});
  final int priority;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = priority == 4 ? cs.hot : cs.primary;
    return Tooltip(
      message: 'Priorité ${prioLabels[priority]?.toLowerCase()}',
      child: Semantics(
        label: 'Priorité ${prioLabels[priority]?.toLowerCase()}',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 1; i <= 4; i++)
              Container(
                width: 4,
                height: 4.0 + i * 3,
                margin: const EdgeInsets.only(right: 2),
                decoration: BoxDecoration(
                    color: i <= priority ? on : cs.outlineVariant,
                    borderRadius: BorderRadius.circular(1)),
              ),
          ],
        ),
      ),
    );
  }
}

class Progress extends StatelessWidget {
  const Progress(this.value, {super.key, this.width = 70, this.over = false});
  final num value;
  final double width;
  final bool over;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: (value / 100).clamp(0, 1).toDouble(),
          minHeight: 8,
          backgroundColor: cs.surfaceContainerHighest,
          color: over ? cs.hot : (value >= 100 ? cs.ok : cs.primary),
        ),
      ),
    );
  }
}

class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.hot = false});
  final String text;
  final bool hot;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
          color: hot ? cs.hotBg : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20)),
      child: Text(text,
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: hot ? cs.hot : cs.onSurfaceVariant)),
    );
  }
}

/// Badge du délai d'une demande du guichet : neutre, ambre si bientôt dépassé,
/// corail si dépassé, vert si tenu.
class SlaTag extends StatelessWidget {
  const SlaTag(this.sla, {super.key});
  final Sla sla;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (text, tone) = slaBadge(sla);
    final (fg, bg) = switch (tone) {
      'late' => (cs.hot, cs.hotBg),
      'soon' => (cs.warn, cs.warnBg),
      'met' => (cs.ok, cs.surfaceContainerHighest),
      _ => (cs.onSurfaceVariant, cs.surfaceContainerHighest),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 2, 8, 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(tone == 'late' ? Icons.timer_off_outlined : Icons.timer_outlined, size: 14, color: fg),
        const SizedBox(width: 4),
        // Colonne étroite du tableau : le texte se coupe plutôt que de déborder de la carte.
        Flexible(
          child: Text(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
        ),
      ]),
    );
  }
}

/// Petites infos d'une tâche : priorité, échéance, durée, type…
List<Widget> taskInfo(BuildContext context, Task t,
    {bool showWho = false, bool counts = false}) {
  final s = Store.of(context);
  final cs = Theme.of(context).colorScheme;
  final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
  final due = dueText(t.due, s.boot!.today, done: t.isDone);
  return [
    PrioritySignal(t.priority),
    if (due != null)
      Text(due.$1,
          style: due.$2
              ? small.copyWith(color: cs.hot, fontWeight: FontWeight.w600)
              : small),
    if (t.minutes > 0) Text(dur(t.minutes), style: small),
    if (t.steps > 0)
      Text('${t.stepsDone}/${t.steps} ${plural(t.steps, 'étape')}',
          style: small),
    if (s.kind(t).isNotEmpty) Text(s.kind(t), style: small),
    for (final l in t.labels) LabelTag(l),
    if (t.waiting > 0 && !t.isDone) Tag(t.waiting == 1 ? 'Attend une tâche' : 'Attend ${t.waiting} tâches'),
    if (s.boot!.requestTasks.contains(t.id)) const Tag('Guichet'),
    // Née d'une alerte : « Rétabli » quand le service est revenu mais que la tâche reste à terminer.
    if (s.boot!.alertTasks[t.id] case final back?)
      Tag(back && !t.isDone ? 'Rétabli' : 'Supervision', hot: !back && !t.isDone),
    // Délai de la demande : seulement quand il presse ou qu'il est dépassé.
    if (s.boot!.requestByTask[t.id]?.sla case final sla? when !t.isDone && (sla.current == 'late' || sla.current == 'soon'))
      SlaTag(sla),
    if (t.status == 'blocked') const Tag('Bloquée', hot: true),
    if (t.help > 0) const Tag('Aide demandée', hot: true),
    if (counts && t.comments > 0) Text('${t.comments} msg', style: small),
    if (counts && t.files > 0)
      Text('${t.files} ${plural(t.files, 'fichier')}', style: small),
    if (showWho) Text(s.user(t.assigneeId).name, style: small),
  ];
}

/// Ligne de tâche : bande de priorité, case à cocher, chronomètre.
/// Avec [swipe], glisser vers la droite termine la tâche, vers la gauche la reporte à demain.
class TaskTile extends StatelessWidget {
  const TaskTile(this.task,
      {super.key, this.showWho = false, this.swipe = false});
  final Task task;
  final bool showWho, swipe;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final t = task;
    final cs = Theme.of(context).colorScheme;
    final work = s.canWork(t);
    final running = s.me.timerTaskId == t.id;
    final tile = IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 4, color: prioColor(t.priority)),
        Expanded(
          child: InkWell(
            onTap: () => openTask(context, t.id),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 8, 10),
              child: Row(children: [
                Checkbox(
                  value: t.isDone,
                  shape: const CircleBorder(),
                  onChanged: work
                      ? (v) async {
                          // En terminant une tâche ponctuelle, on propose de noter comment elle a été résolue.
                          final ask = v == true && t.routineId == null && t.solution.isEmpty;
                          final ok = await run(
                              context,
                              (a) => a.patch('/api/tasks/${t.id}',
                                  {'status': v == true ? 'done' : 'doing'}),
                              ok: ask ? null : (v == true ? 'Tâche terminée.' : 'Tâche rouverte.'));
                          if (!ok || !ask) return;
                          toastRoot('Tâche terminée.',
                              action: SnackBarAction(
                                  label: 'Noter la solution',
                                  onPressed: () {
                                    final c = navigatorKey.currentContext;
                                    if (c != null) noteSolution(c, t);
                                  }));
                        }
                      : null,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.title,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            decoration:
                                t.isDone ? TextDecoration.lineThrough : null,
                            color: t.isDone ? cs.onSurfaceVariant : null,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: taskInfo(context, t, showWho: showWho)),
                        if (t.progress > 0 && !t.isDone) ...[
                          const SizedBox(height: 6),
                          Row(children: [
                            Progress(t.progress, width: 90),
                            const SizedBox(width: 6),
                            Text('${t.progress} %',
                                style: TextStyle(
                                    fontSize: 12, color: cs.onSurfaceVariant)),
                          ]),
                        ],
                      ]),
                ),
                if (work && !t.isDone)
                  IconButton(
                    tooltip: running
                        ? 'Arrêter le chronomètre'
                        : 'Lancer le chronomètre',
                    isSelected: running,
                    color: running ? cs.primary : cs.onSurfaceVariant,
                    icon: Icon(running
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline),
                    onPressed: () => toggleTimer(context, t),
                  ),
              ]),
            ),
          ),
        ),
      ]),
    );
    if (!swipe || !work) return tile;
    final postpone = (s.isAdmin || t.creatorId == s.me.id) &&
        t.routineId == null &&
        !t.isDone;
    Widget bg(Color c, IconData i, String label, Alignment a) => Container(
          color: c,
          alignment: a,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(i, color: Colors.white),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
          ]),
        );
    return Dismissible(
      key: ValueKey('swipe-${t.id}'),
      direction:
          postpone ? DismissDirection.horizontal : DismissDirection.startToEnd,
      background: bg(cs.ok, t.isDone ? Icons.undo : Icons.check,
          t.isDone ? 'Rouvrir' : 'Terminer', Alignment.centerLeft),
      secondaryBackground: bg(const Color(0xFFBA7517), Icons.event_repeat,
          'Demain', Alignment.centerRight),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          await run(
              context,
              (a) => a.patch('/api/tasks/${t.id}',
                  {'status': t.isDone ? 'doing' : 'done'}),
              ok: t.isDone ? 'Tâche rouverte.' : 'Tâche terminée.');
        } else {
          final d = DateTime.now().add(const Duration(days: 1));
          await run(
              context, (a) => a.patch('/api/tasks/${t.id}', {'due': ymd(d)}),
              ok: '« ${t.title} » reportée à demain.');
        }
        return false; // la liste se met à jour avec les nouvelles données
      },
      child: tile,
    );
  }
}

class Section extends StatelessWidget {
  const Section(this.title, {super.key, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700))),
              if (trailing != null) trailing!,
            ]),
          ),
          child,
        ],
      ),
    );
  }
}

class EmptyBox extends StatelessWidget {
  const EmptyBox(this.text, {super.key, this.action});
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: .55),
        borderRadius: Flat.r,
      ),
      child: Column(children: [
        Text(text,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant)),
        if (action != null) ...[const SizedBox(height: 12), action!],
      ]),
    );
  }
}

/// Liste de cartes séparées par un trait.
class CardList extends StatelessWidget {
  const CardList({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            children[i]
          ],
        ]),
      );
}

/// Boutons de réponse à une demande d'aide.
List<Widget> helpButtons(BuildContext context, HelpRequest h) {
  final s = Store.of(context);
  void answer(String st, String ok) =>
      run(context, (a) => a.patch('/api/help/${h.id}', {'status': st}), ok: ok);
  if (h.toId == s.me.id && h.status == 'open') {
    return [
      FilledButton(
          onPressed: () => answer('accepted',
              'Merci ! Vous pouvez maintenant faire avancer la tâche.'),
          child: const Text('Je t’aide')),
      OutlinedButton(
          onPressed: () => answer('declined', 'Réponse envoyée.'),
          child: const Text('Je ne peux pas')),
    ];
  }
  if (h.isLive && (h.toId == s.me.id || h.fromId == s.me.id || s.isAdmin)) {
    return [
      OutlinedButton(
        onPressed: () => answer('resolved', 'Demande d’aide close.'),
        child: Text(
            h.status == 'accepted' ? 'Problème résolu' : 'Annuler la demande'),
      ),
    ];
  }
  return [];
}

Future<bool> confirm(
    BuildContext context, String title, String msg, String label) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(msg),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true), child: Text(label)),
      ],
    ),
  );
  return r == true;
}
