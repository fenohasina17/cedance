import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../api.dart';
import '../format.dart';
import '../labels.dart';
import '../mentions.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'forms.dart';
import 'guichet.dart';
import 'parc.dart';
import 'solutions.dart';
import 'supervision.dart';
import 'templates.dart';

bool get _hasCamera => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.taskId});
  final int taskId;
  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  TaskDetail? _d;
  String? _error;
  double? _dragProgress;
  int _tab = 0;
  final _comment = TextEditingController(), _step = TextEditingController(), _solution = TextEditingController();
  final _commentFocus = FocusNode();
  bool _sending = false, _uploading = false, _savingSolution = false;
  late final _store = Store.read(context);

  @override
  void initState() {
    super.initState();
    _load();
    _store.changes.addListener(_onChange);
    _store.api!.post('/api/notifs/read', {'task': widget.taskId}).then((_) => _store.refresh()).catchError((_) {});
  }

  @override
  void dispose() {
    _store.changes.removeListener(_onChange);
    _comment.dispose();
    _commentFocus.dispose();
    _step.dispose();
    _solution.dispose();
    super.dispose();
  }

  void _onChange() {
    final id = _store.lastChangedTask;
    if (id == null || id == widget.taskId) _load();
  }

  Future<void> _load() async {
    try {
      final j = await _store.api!.get('/api/tasks/${widget.taskId}');
      if (mounted) setState(() => _d = TaskDetail.fromJson(Map<String, dynamic>.from(j as Map)));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 404 && _d != null) {
        Navigator.pop(context);
        toastRoot(e.message);
      } else {
        setState(() => _error = e.message);
      }
    }
  }

  Future<bool> _do(Future<dynamic> Function(dynamic a) fn, [String? ok]) async {
    final r = await run(context, fn, ok: ok);
    await _load();
    return r;
  }

  Future<void> _patch(Map<String, dynamic> body, [String? ok]) => _do((a) => a.patch('/api/tasks/${widget.taskId}', body), ok);

  Future<void> _send() async {
    if (_comment.text.trim().isEmpty) return;
    setState(() => _sending = true);
    if (await _do((a) => a.post('/api/tasks/${widget.taskId}/comments', {'body': _comment.text}))) _comment.clear();
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _addStep() async {
    final t = _step.text.trim();
    if (t.isEmpty) return;
    if (await _do((a) => a.post('/api/tasks/${widget.taskId}/steps', {'title': t}))) _step.clear();
  }

  Future<void> _saveSolution() async {
    if (_solution.text.trim().isEmpty) return toast(context, 'Écrivez en une ligne ce qui a réglé le problème.');
    setState(() => _savingSolution = true);
    if (await _do((a) => a.patch('/api/tasks/${widget.taskId}', {'solution': _solution.text.trim()}), 'Solution enregistrée.')) _solution.clear();
    if (mounted) setState(() => _savingSolution = false);
  }

  // Tâche terminée sans solution : on demande, sans bloquer, comment elle a été résolue.
  Widget _solutionPrompt(ColorScheme cs, TextStyle small) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
            color: cs.primaryContainer.withValues(alpha: .35),
            border: Border.all(color: cs.primary.withValues(alpha: .3)),
            borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.lightbulb_outline, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            const Expanded(child: Text('Comment l’avez-vous résolue ?', style: TextStyle(fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 4),
          Text('Une ligne suffit : la prochaine fois, l’équipe la retrouvera dans la base de connaissances.', style: small),
          const SizedBox(height: 10),
          TextField(
            controller: _solution,
            minLines: 1,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            decoration: const InputDecoration(hintText: solutionHint),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
                onPressed: _savingSolution ? null : _saveSolution, icon: const Icon(Icons.check), label: const Text('Enregistrer la solution')),
          ),
        ]),
      );

  Future<void> _uploadBytes(String name, Uint8List bytes) async {
    final max = _store.boot!.maxFile;
    if (bytes.length > max) {
      toast(context, '$name : fichier trop lourd (${max ~/ 1048576} Mo maximum).');
      return;
    }
    try {
      await _store.api!.upload(widget.taskId, name, bytes);
      if (mounted) toast(context, 'Fichier ajouté : $name');
    } on ApiException catch (e) {
      if (!mounted) return;
      // Base de mots de passe, clé privée… : on prévient, et on n'envoie que si la personne insiste.
      if (e.secret case final secret?) {
        if (await secretDialog(context, secret) != 'keep' || !mounted) return;
        try {
          await runZoned(() => _store.api!.upload(widget.taskId, name, bytes), zoneValues: {secretChoice: 'keep'});
          if (mounted) toast(context, 'Fichier ajouté : $name');
        } on ApiException catch (e) {
          if (mounted) toast(context, '$name : ${e.message}');
        }
        return;
      }
      toast(context, '$name : ${e.message}');
    }
  }

  Future<void> _upload() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || !mounted) return;
    setState(() => _uploading = true);
    final max = _store.boot!.maxFile;
    for (final f in files) {
      final size = await f.length();
      if (!mounted) return;
      if (size != null && size > max) {
        toast(context, '${f.name} : fichier trop lourd (${max ~/ 1048576} Mo maximum).');
        continue;
      }
      await _uploadBytes(f.name, await f.readAsBytes());
    }
    await _store.refresh();
    await _load();
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _photo() async {
    XFile? x;
    try {
      x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2400, imageQuality: 80);
    } catch (_) {
      if (mounted) toast(context, 'Appareil photo indisponible. Vérifiez l’autorisation dans les réglages.');
      return;
    }
    if (x == null || !mounted) return;
    setState(() => _uploading = true);
    final name = 'photo-${DateFormat('yyyy-MM-dd-HHmmss').format(DateTime.now())}.jpg';
    await _uploadBytes(name, await x.readAsBytes());
    await _store.refresh();
    await _load();
    if (mounted) {
      setState(() {
        _uploading = false;
        _tab = 2;
      });
    }
  }

  Future<void> _open(Attachment f) => showFile(context, f.name, () => _store.api!.download(f.id));

  Future<void> _addTime() async {
    var minutes = 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ajouter du temps passé'),
        content: SizedBox(width: 360, child: DurationField(minutes: 0, onChanged: (v) => minutes = v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Ajouter')),
        ],
      ),
    );
    if (ok == true && mounted) {
      if (minutes <= 0) return toast(context, 'Indiquez une durée.');
      await _do((a) => a.post('/api/tasks/${widget.taskId}/time', {'minutes': minutes}), 'Temps ajouté.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final d = _d;
    if (d == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: _error != null ? Text(_error!) : const CircularProgressIndicator()),
      );
    }
    final t = d.task;
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final hasSteps = d.steps.isNotEmpty;
    final progress = _dragProgress ?? t.progress.toDouble();
    final due = dueText(t.due, s.boot!.today, done: t.isDone);
    final running = s.me.timerTaskId == t.id && s.me.timerStart != null;
    final spentMin = (d.spentSeconds / 60).round();

    Widget metric(String label, Widget value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: .6), borderRadius: BorderRadius.circular(8)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: small),
              const SizedBox(height: 2),
              DefaultTextStyle.merge(style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16), child: value),
            ]),
          ),
        );

    final tabs = [
      ('Étapes', d.steps.isEmpty ? '' : '${d.steps.where((x) => x.done).length}/${d.steps.length}'),
      ('Discussion', d.comments.isEmpty ? '' : '${d.comments.length}'),
      ('Fichiers', d.files.isEmpty ? '' : '${d.files.length}'),
      ('Temps', ''),
      ('Historique', ''),
    ];

    final head = <Widget>[
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _PrioTag(t.priority),
        Tag(statusLabels[t.status]!, hot: t.status == 'blocked'),
        if (s.kind(t).isNotEmpty) Tag(s.kind(t)),
        if (t.help > 0) const Tag('Aide demandée', hot: true),
      ]),
      const SizedBox(height: 10),
      Text(t.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text.rich(TextSpan(style: small, children: [
        TextSpan(text: 'Assignée à ${s.user(t.assigneeId).name}'),
        if (t.creatorId != t.assigneeId) TextSpan(text: ' · créée par ${s.user(t.creatorId).first}'),
        if (due != null) ...[
          const TextSpan(text: ' · '),
          TextSpan(text: due.$1, style: due.$2 ? TextStyle(color: cs.hot, fontWeight: FontWeight.w600) : null),
        ],
        if (t.routineId != null) const TextSpan(text: ' · se répète'),
      ])),
      if (d.asset != null || (d.canWork && t.routineId == null))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: d.asset != null
                ? InputChip(
                    avatar: Icon(assetIcon(d.asset!.kind), size: 18),
                    label: Text([d.asset!.label, if (d.asset!.holder.isNotEmpty) d.asset!.holder].join(' · ')),
                    tooltip: 'Voir la fiche du matériel',
                    onPressed: () async {
                      await openAsset(context, d.asset!.id);
                      _load();
                    },
                    onDeleted: d.canWork ? () => _setAsset(null) : null,
                    deleteButtonTooltipMessage: 'Retirer le matériel',
                  )
                : ActionChip(
                    avatar: const Icon(Icons.devices_outlined, size: 18),
                    label: const Text('Rattacher un matériel'),
                    onPressed: () async {
                      final a = await pickAsset(context, person: d.request?.name);
                      if (a != null) _setAsset(a.id);
                    },
                  ),
          ),
        ),
      // Étiquettes : pour regrouper et filtrer le tableau.
      if (t.labels.isNotEmpty || d.canWork)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final l in t.labels) LabelTag(l),
            if (d.canWork)
              ActionChip(
                avatar: const Icon(Icons.sell_outlined, size: 18),
                label: Text(t.labels.isEmpty ? 'Ajouter une étiquette' : 'Étiquettes'),
                onPressed: () async {
                  final v = await editLabels(context, t.labels);
                  if (v != null) _patch({'labels': v}, 'Étiquettes enregistrées.');
                },
              ),
          ]),
        ),
      // « Bloquée par… » : ce que la tâche attend, et ce qui l'attend.
      if (d.waitsFor.isNotEmpty || (d.canWork && !t.isDone))
        _depRow(d.waitsFor.isEmpty ? null : 'Attend', [
          for (final b in d.waitsFor)
            InputChip(
              avatar: Icon(b.isDone ? Icons.check_circle : Icons.hourglass_empty, size: 18, color: b.isDone ? cs.ok : cs.warn),
              label: Text('${b.title} · ${b.isDone ? 'terminée' : s.user(b.assigneeId).first}'),
              tooltip: 'Ouvrir la tâche',
              onPressed: () => openTask(context, b.id),
              onDeleted: d.canWork ? () => _do((a) => a.delete('/api/tasks/${t.id}/deps/${b.id}'), 'Elle n’attend plus cette tâche.') : null,
              deleteButtonTooltipMessage: 'Ne plus attendre cette tâche',
            ),
          if (d.canWork && !t.isDone)
            ActionChip(
              avatar: const Icon(Icons.link, size: 18),
              label: const Text('Attendre une tâche'),
              onPressed: () async {
                final b = await pickBlocker(context, t, {for (final x in d.waitsFor) x.id});
                if (b != null) _do((a) => a.post('/api/tasks/${t.id}/deps', {'blocker_id': b.id}), 'Elle attend maintenant « ${b.title} ».');
              },
            ),
        ]),
      if (d.blocks.isNotEmpty)
        _depRow('Bloque', [
          for (final w in d.blocks)
            ActionChip(
              avatar: Icon(w.isDone ? Icons.check_circle : Icons.pending_outlined, size: 18),
              label: Text('${w.title} · ${w.isDone ? 'terminée' : s.user(w.assigneeId).first}'),
              tooltip: 'Ouvrir la tâche',
              onPressed: () => openTask(context, w.id),
            ),
        ]),
      if (d.request != null) DemandeInfo(d.request!, canWork: d.canWork, onChanged: _load),
      if (d.alert != null) AlertInfo(d.alert!, done: t.isDone),
      if (t.description.isNotEmpty) ...[const SizedBox(height: 12), SelectableText(t.description)],
      if (!t.isDone && d.similar.isNotEmpty) SimilarSolutions(d.similar),
      const SizedBox(height: 16),
      Row(children: [
        metric('Prévu', Text(t.minutes > 0 ? dur(t.minutes) : '—')),
        const SizedBox(width: 8),
        metric(
          'Passé',
          running
              ? Ticker(builder: (c) {
                  final live = spentMin + DateTime.now().difference(s.me.timerStart!).inMinutes;
                  return Text(dur(live).isEmpty ? '0 min' : dur(live), style: TextStyle(color: cs.primary));
                })
              : Text(spentMin > 0 ? dur(spentMin) : '—',
                  style: TextStyle(color: t.minutes > 0 && spentMin > t.minutes ? cs.hot : null)),
        ),
        const SizedBox(width: 8),
        metric('Avancement', Text('${progress.round()} %')),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (d.canWork && !t.isDone)
          FilledButton.icon(
            onPressed: () async {
              await toggleTimer(context, t);
              await _load();
            },
            icon: Icon(running ? Icons.pause : Icons.play_arrow),
            label: running
                ? Ticker(builder: (c) => Text('Arrêter · ${clock(DateTime.now().difference(s.me.timerStart!))}'))
                : const Text('Lancer le chronomètre'),
          ),
        if (_hasCamera)
          OutlinedButton.icon(onPressed: _uploading ? null : _photo, icon: const Icon(Icons.photo_camera_outlined), label: const Text('Photo')),
        if (d.canHelp && !t.isDone)
          OutlinedButton.icon(onPressed: () => askHelp(context, t), icon: const Icon(Icons.support_agent), label: const Text('Demander de l’aide')),
      ]),
      const SizedBox(height: 18),
      if (d.canWork) ...[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [for (final e in statusLabels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {t.status},
            onSelectionChanged: (v) => _patch({'status': v.first}, 'Statut : ${statusLabels[v.first]!.toLowerCase()}.'),
          ),
        ),
        const SizedBox(height: 6),
        if (hasSteps)
          Row(children: [
            Expanded(child: Progress(t.progress, width: double.infinity)),
            const SizedBox(width: 10),
            Text('Suit les étapes cochées', style: small),
          ])
        else
          Row(children: [
            Text('Avancement', style: small),
            Expanded(
              child: Slider(
                value: progress,
                max: 100,
                divisions: 20,
                label: '${progress.round()} %',
                onChanged: (v) => setState(() => _dragProgress = v),
                onChangeEnd: (v) async {
                  await _patch({'progress': v.round()});
                  if (mounted) setState(() => _dragProgress = null);
                },
              ),
            ),
          ]),
      ] else
        Text('Seuls la personne assignée, ses aides et le responsable peuvent faire avancer cette tâche.', style: small),
      if (t.solution.isNotEmpty)
        _SolutionCard(t.solution, onEdit: !d.canWork ? null : () async {
          if (await noteSolution(context, t)) _load();
        })
      else if (t.isDone && d.canWork && t.routineId == null)
        _solutionPrompt(cs, small),
      if (d.help.where((h) => h.isLive).isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final hr in d.help.where((h) => h.isLive)) _HelpCard(hr),
      ],
      const SizedBox(height: 12),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: _TabButton(
                label: tabs[i].$2.isEmpty ? tabs[i].$1 : '${tabs[i].$1} ${tabs[i].$2}',
                selected: _tab == i,
                onTap: () => setState(() => _tab = i),
              ),
            ),
        ]),
      ),
      const Divider(height: 1),
      const SizedBox(height: 12),
    ];

    final body = switch (_tab) {
      0 => _steps(d, small),
      1 => _discussion(d, small),
      2 => _files(d, small),
      3 => _times(d, small),
      _ => _history(d, small),
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tâche'),
        actions: [
          IconButton(
              tooltip: 'Enregistrer comme modèle', onPressed: () => templateForm(context, from: d), icon: const Icon(Icons.library_add_outlined)),
          if (d.canOwn) IconButton(tooltip: 'Modifier', onPressed: () => _edit(d), icon: const Icon(Icons.edit_outlined)),
          if (d.canOwn)
            IconButton(
              tooltip: 'Supprimer',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (!await confirm(context, 'Supprimer la tâche ?', 'La tâche, ses étapes, ses messages et ses fichiers seront supprimés définitivement.', 'Supprimer')) return;
                if (!context.mounted) return;
                if (await run(context, (a) => a.delete('/api/tasks/${t.id}')) && context.mounted) {
                  Navigator.pop(context);
                  toastRoot('Tâche supprimée.');
                }
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...head, body]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _steps(TaskDetail d, TextStyle small) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.steps.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Découpez la tâche en étapes : l’avancement se calculera tout seul.', style: small),
        ),
      for (final st in d.steps)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: st.done,
          onChanged: d.canWork ? (v) => _do((a) => a.patch('/api/steps/${st.id}', {'done': v == true})) : null,
          title: Text(st.title,
              style: TextStyle(
                decoration: st.done ? TextDecoration.lineThrough : null,
                color: st.done ? Theme.of(context).colorScheme.onSurfaceVariant : null,
              )),
          secondary: d.canWork
              ? IconButton(
                  tooltip: 'Supprimer l’étape',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => _do((a) => a.delete('/api/steps/${st.id}')),
                )
              : null,
        ),
      if (d.canWork)
        TextField(
          controller: _step,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.add),
            hintText: 'Ajouter une étape',
            suffixIcon: IconButton(tooltip: 'Ajouter', icon: const Icon(Icons.keyboard_return), onPressed: _addStep),
          ),
          onSubmitted: (_) => _addStep(),
        ),
    ]);
  }

  /// « Attend : … » ou « Bloque : … », suivi de ses puces ; sans titre, juste le bouton « Attendre une tâche ».
  Widget _depRow(String? title, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (title != null)
            Text('$title :', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ...chips,
        ]),
      );

  Widget _discussion(TaskDetail d, TextStyle small) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.comments.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Aucun message. Posez une question ou donnez des nouvelles.', style: small)),
      for (final c in d.comments)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Avatar(s.user(c.userId), size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.userId == s.me.id ? cs.primaryContainer.withValues(alpha: .5) : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s.user(c.userId).name} · ${when(c.createdAt)}', style: small),
                  const SizedBox(height: 4),
                  MentionText(c.body),
                ]),
              ),
            ),
          ]),
        ),
      MentionSuggestions(controller: _comment, focus: _commentFocus),
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: TextField(
            controller: _comment,
            focusNode: _commentFocus,
            minLines: 1,
            maxLines: 6,
            decoration: const InputDecoration(hintText: 'Écrire un message · @ pour prévenir quelqu’un'),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Mentionner quelqu’un',
          onPressed: () {
            insertAt(_comment);
            _commentFocus.requestFocus();
          },
          icon: const Icon(Icons.alternate_email),
        ),
        IconButton.filled(tooltip: 'Envoyer', onPressed: _sending ? null : _send, icon: const Icon(Icons.send)),
      ]),
    ]);
  }

  Widget _files(TaskDetail d, TextStyle small) {
    final s = Store.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(
          onPressed: _uploading ? null : _upload,
          icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file),
          label: const Text('Joindre un fichier'),
        ),
        if (_hasCamera)
          OutlinedButton.icon(onPressed: _uploading ? null : _photo, icon: const Icon(Icons.photo_camera_outlined), label: const Text('Prendre une photo')),
      ]),
      const SizedBox(height: 8),
      if (d.files.isEmpty) Text('Aucun fichier. ${s.boot!.maxFile ~/ 1048576} Mo maximum par fichier.', style: small),
      for (final f in d.files)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(f.isImage ? Icons.image_outlined : Icons.insert_drive_file_outlined),
          title: Text(f.name),
          subtitle: Text('${fileSize(f.size)}, ${s.user(f.userId).first}, ${when(f.createdAt)}'),
          onTap: () => _open(f),
          trailing: f.userId == s.me.id || s.isAdmin
              ? IconButton(
                  tooltip: 'Supprimer le fichier',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirm(context, 'Supprimer le fichier ?', '« ${f.name} » sera supprimé définitivement.', 'Supprimer')) return;
                    if (mounted) await _do((a) => a.delete('/api/files/${f.id}'), 'Fichier supprimé.');
                  },
                )
              : null,
        ),
    ]);
  }

  Widget _times(TaskDetail d, TextStyle small) {
    final s = Store.of(context);
    final byUser = <int, int>{};
    for (final e in d.times.where((e) => !e.running)) {
      byUser[e.userId] = (byUser[e.userId] ?? 0) + e.seconds;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.canWork)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(onPressed: _addTime, icon: const Icon(Icons.more_time), label: const Text('Ajouter du temps')),
        ),
      const SizedBox(height: 8),
      if (d.times.isEmpty) Text('Aucun temps enregistré. Lancez le chronomètre ou ajoutez du temps à la main.', style: small),
      if (byUser.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(spacing: 12, children: [
            for (final e in byUser.entries) Text('${s.user(e.key).first} : ${dur((e.value / 60).round())}', style: small),
          ]),
        ),
      for (final e in d.times)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(e.running ? Icons.timer_outlined : Icons.schedule, color: e.running ? Theme.of(context).colorScheme.primary : null),
          title: Text(e.running ? '${s.user(e.userId).name} · en cours' : '${s.user(e.userId).name} · ${dur((e.seconds / 60).round()).isEmpty ? 'moins d’une minute' : dur((e.seconds / 60).round())}'),
          subtitle: Text(when(e.startedAt)),
          trailing: !e.running && (e.userId == s.me.id || s.isAdmin)
              ? IconButton(
                  tooltip: 'Supprimer cette saisie',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => _do((a) => a.delete('/api/times/${e.id}'), 'Saisie supprimée.'),
                )
              : null,
        ),
    ]);
  }

  Widget _history(TaskDetail d, TextStyle small) {
    final s = Store.of(context);
    return Column(children: [
      for (final e in d.history)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('${e.userId == null ? 'Système' : s.user(e.userId).name} ${e.text}'),
          subtitle: Text(when(e.createdAt)),
        ),
    ]);
  }

  Future<void> _setAsset(int? id) async {
    final t = _d!.task;
    await run(context, (a) => a.patch('/api/tasks/${t.id}', {'asset_id': id}),
        ok: id == null ? 'Matériel retiré de la tâche.' : 'Matériel rattaché : il apparaît dans l’historique de ses pannes.');
    await _load();
  }

  void _edit(TaskDetail d) {
    showForm(context, 'Modifier la tâche', (c) => _EditForm(d, onSaved: _load));
  }
}

class _SolutionCard extends StatelessWidget {
  const _SolutionCard(this.text, {this.onEdit});
  final String text;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: EdgeInsets.fromLTRB(14, 10, onEdit == null ? 14 : 4, 12),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: .6), borderRadius: BorderRadius.circular(8)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.lightbulb, size: 20, color: cs.primary)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Solution', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
            const SizedBox(height: 2),
            SelectableText(text),
          ]),
        ),
        if (onEdit != null) IconButton(tooltip: 'Modifier la solution', onPressed: onEdit, icon: const Icon(Icons.edit_outlined, size: 20)),
      ]),
    );
  }
}

class _PrioTag extends StatelessWidget {
  const _PrioTag(this.p);
  final int p;
  @override
  Widget build(BuildContext context) {
    final c = prioColor(p);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: .15), borderRadius: BorderRadius.circular(20)),
      child: Text(prioLabels[p]!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p == 1 ? null : c)),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(width: 2.5, color: selected ? cs.primary : Colors.transparent))),
          child: Text(label, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? cs.primary : cs.onSurfaceVariant)),
        ),
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard(this.hr);
  final HelpRequest hr;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final buttons = helpButtons(context, hr);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: cs.hotBg,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.support_agent, size: 18, color: cs.hot),
              const SizedBox(width: 6),
              Expanded(child: Text('${s.user(hr.fromId).first} → ${s.user(hr.toId).name}', style: TextStyle(fontWeight: FontWeight.w700, color: cs.hot))),
              Text(helpLabels[hr.status] ?? hr.status, style: TextStyle(fontSize: 12, color: cs.hot)),
            ]),
            const SizedBox(height: 4),
            Text(hr.message),
            if (buttons.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 8, runSpacing: 8, children: buttons)],
          ]),
        ),
      ),
    );
  }
}

class _EditForm extends StatefulWidget {
  const _EditForm(this.d, {required this.onSaved});
  final TaskDetail d;
  final Future<void> Function() onSaved;
  @override
  State<_EditForm> createState() => _EditFormState();
}

class _EditFormState extends State<_EditForm> {
  late final t = widget.d.task;
  late final _title = TextEditingController(text: t.title);
  late final _desc = TextEditingController(text: t.description);
  late int _prio = t.priority, _minutes = t.minutes, _assignee = t.assigneeId;
  late int? _project = t.projectId;
  late String? _due = t.due;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final projects = s.boot!.projects.where((p) => !p.archived || p.id == t.projectId).toList();
    const gap = SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: _title, decoration: const InputDecoration(labelText: 'Titre'), maxLength: 200),
      TextField(controller: _desc, decoration: const InputDecoration(labelText: 'Description'), minLines: 3, maxLines: 8),
      gap,
      if (t.routineId == null) ...[
        DropdownButtonFormField<int?>(
          key: ValueKey('projet-$_project'),
          initialValue: _project,
          decoration: const InputDecoration(labelText: 'Projet'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Aucun (tâche ponctuelle)')),
            for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.name)),
          ],
          onChanged: (v) => setState(() => _project = v),
        ),
        gap,
        DateField(label: 'Échéance', value: _due, onChanged: (v) => setState(() => _due = v)),
        gap,
      ],
      if (s.isAdmin) ...[
        DropdownButtonFormField<int>(
          key: ValueKey('membre-$_assignee'),
          initialValue: _assignee,
          decoration: const InputDecoration(labelText: 'Assignée à'),
          items: [for (final u in s.activeUsers) DropdownMenuItem(value: u.id, child: Text(u.name))],
          onChanged: (v) => setState(() => _assignee = v ?? _assignee),
        ),
        gap,
      ],
      priorityField(_prio, (v) => setState(() => _prio = v)),
      gap,
      DurationField(minutes: _minutes, onChanged: (v) => _minutes = v),
      formButtons(context, 'Enregistrer', () async {
        final body = <String, dynamic>{
          'title': _title.text,
          'description': _desc.text,
          'priority': _prio,
          'minutes': _minutes,
          if (t.routineId == null) 'project_id': _project,
          if (t.routineId == null) 'due': _due,
          if (s.isAdmin) 'assignee_id': _assignee,
        };
        final ok = await run(context, (a) => a.patch('/api/tasks/${t.id}', body), ok: 'Tâche enregistrée.');
        await widget.onSaved();
        if (ok && context.mounted) Navigator.pop(context);
      }),
    ]);
  }
}
