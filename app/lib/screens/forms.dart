import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../format.dart';
import '../labels.dart';
import '../models.dart';
import '../widgets.dart';
import 'parc.dart';

/// Ouvre un formulaire : en plein écran sur téléphone, en fenêtre sur grand écran.
Future<T?> showForm<T>(BuildContext context, String title, Widget Function(BuildContext) body) {
  if (MediaQuery.sizeOf(context).width < 600) {
    return Navigator.of(context).push<T>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (c) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: body(c))),
      ),
    ));
  }
  return showDialog<T>(
    context: context,
    builder: (c) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 18),
            body(c),
          ]),
        ),
      ),
    ),
  );
}

Widget formButtons(BuildContext context, String label, VoidCallback? onSave, {Widget? extra}) => Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton(onPressed: onSave, child: Text(label)),
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        if (extra != null) extra,
      ]),
    );

const _gap = SizedBox(height: 14);

/// Durée prévue : nombre + unité (minutes, heures, jours de 8 h).
class DurationField extends StatefulWidget {
  const DurationField({super.key, required this.minutes, required this.onChanged});
  final int minutes;
  final ValueChanged<int> onChanged;
  @override
  State<DurationField> createState() => _DurationFieldState();
}

class _DurationFieldState extends State<DurationField> {
  late int _unit;
  late final TextEditingController _n;

  @override
  void initState() {
    super.initState();
    final m = widget.minutes;
    _unit = m > 0 && m % 480 == 0 ? 480 : (m > 0 && m % 60 == 0 ? 60 : (m > 0 ? 1 : 60));
    _n = TextEditingController(text: m > 0 ? '${m / _unit}'.replaceAll(RegExp(r'\.0$'), '') : '');
  }

  void _emit() => widget.onChanged(((double.tryParse(_n.text.replaceAll(',', '.')) ?? 0) * _unit).round());

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: TextField(
            controller: _n,
            decoration: const InputDecoration(labelText: 'Durée prévue'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            onChanged: (_) => _emit(),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 150,
          child: DropdownButtonFormField<int>(
            key: ValueKey('unite-$_unit'),
            initialValue: _unit,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Unité'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('minutes')),
              DropdownMenuItem(value: 60, child: Text('heures')),
              DropdownMenuItem(value: 480, child: Text('jours (8 h)')),
            ],
            onChanged: (v) {
              setState(() => _unit = v ?? 60);
              _emit();
            },
          ),
        ),
      ]);
}

/// Champ date avec sélecteur ; valeur au format AAAA-MM-JJ.
class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.yearsBack = 2});
  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Jusqu'où remonter dans le sélecteur (une date d'achat peut être ancienne).
  final int yearsBack;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () async {
          final now = DateTime.now();
          final d = await showDatePicker(
            context: context,
            initialDate: value != null ? localDay(value!) : now,
            firstDate: DateTime(now.year - yearsBack),
            lastDate: DateTime(now.year + 5),
          );
          if (d != null) onChanged(ymd(d));
        },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: value == null
                ? const Icon(Icons.event)
                : IconButton(tooltip: 'Retirer la date', icon: const Icon(Icons.close), onPressed: () => onChanged(null)),
          ),
          child: Text(value == null ? 'Aucune' : longDate(value!)),
        ),
      );
}

DropdownButtonFormField<int> priorityField(int value, ValueChanged<int> on) => DropdownButtonFormField<int>(
      key: ValueKey('prio-$value'),
      initialValue: value,
      decoration: const InputDecoration(labelText: 'Priorité'),
      items: [for (final p in [4, 3, 2, 1]) DropdownMenuItem(value: p, child: Text(prioLabels[p]!))],
      onChanged: (v) => on(v ?? 2),
    );

// ---------- Nouvelle tâche ----------
/// Avec [template], la tâche part d'un modèle de procédure (titre, priorité, durée, étapes).
/// Avec [asset], elle concerne ce matériel du parc (« Nouvelle intervention »).
Future<void> newTask(BuildContext context, {int? projectId, Template? template, Asset? asset}) =>
    showForm(context, 'Nouvelle tâche', (c) => _TaskForm(projectId: projectId, template: template, asset: asset));

class _TaskForm extends StatefulWidget {
  const _TaskForm({this.projectId, this.template, this.asset});
  final int? projectId;
  final Template? template;
  final Asset? asset;
  @override
  State<_TaskForm> createState() => _TaskFormState();
}

class _TaskFormState extends State<_TaskForm> {
  final _title = TextEditingController(), _desc = TextEditingController();
  late String _kind = widget.projectId != null ? 'p' : 's'; // s ponctuelle, p projet, q répétée
  int? _project;
  late int _assignee = Store.read(context).me.id;
  int _prio = 2, _minutes = 0;
  String? _due;
  final Set<int> _days = {1, 2, 3, 4, 5};
  bool _monthly = false; // répétée chaque mois, au lieu de certains jours de la semaine
  int _monthday = DateTime.now().day;
  bool _busy = false;
  Template? _tpl;
  List<String> _steps = [];
  List<String> _labels = [];
  late Asset? _asset = widget.asset;

  @override
  void initState() {
    super.initState();
    _project = widget.projectId;
    if (widget.template != null) _apply(widget.template);
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  /// Reprend un modèle. Le titre et la description tapés à la main sont gardés ;
  /// ceux d'un modèle choisi juste avant sont remplacés.
  void _apply(Template? t) {
    final old = _tpl;
    _tpl = t;
    _steps = [...?t?.steps];
    if (t == null) return;
    if (_title.text.trim().isEmpty || _title.text == old?.title) _title.text = t.title;
    if (_desc.text.trim().isEmpty || _desc.text == old?.description) _desc.text = t.description;
    _prio = t.priority;
    _minutes = t.minutes;
    if (_kind == 'q') _kind = 's';
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return toast(context, 'Titre : champ obligatoire.');
    if (_kind == 'p' && _project == null) return toast(context, 'Choisissez un projet.');
    if (_kind == 'q' && !_monthly && _days.isEmpty) return toast(context, 'Choisissez au moins un jour de la semaine.');
    setState(() => _busy = true);
    final body = <String, dynamic>{
      'title': _title.text,
      'description': _desc.text,
      'assignee_id': _assignee,
      'priority': _prio,
      'minutes': _minutes,
      if (_kind == 'q' && _monthly) 'monthday': _monthday else if (_kind == 'q') 'days': _days.join() else 'due': _due,
      if (_kind == 'p') 'project_id': _project,
      if (_kind != 'q' && _steps.isNotEmpty) 'steps': _steps,
      if (_tpl != null) 'template_id': _tpl!.id,
      if (_kind != 'q' && _asset != null) 'asset_id': _asset!.id,
      if (_kind != 'q' && _labels.isNotEmpty) 'labels': _labels,
    };
    final n = _kind == 'q' ? 0 : _steps.length;
    final ok = await run(context, (a) => a.post('/api/tasks', body),
        ok: _kind == 'q' ? null : (n > 0 ? 'Tâche créée avec $n ${plural(n, 'étape')}.' : 'Tâche créée.'));
    if (!mounted) return;
    setState(() => _busy = false);
    final st = Store.read(context);
    if (ok && _kind == 'q' && st.lastResult is Map && (st.lastResult as Map)['next'] is String) {
      toast(context, firstRunText((st.lastResult as Map)['next'], st.boot!.today));
    }
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final projects = s.boot!.projects.where((p) => !p.archived).toList();
    final models = s.boot!.templates;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (models.isNotEmpty) ...[
        DropdownButtonFormField<int>(
          key: ValueKey('modele-${_tpl?.id}'),
          initialValue: _tpl?.id ?? 0,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Partir d’un modèle', prefixIcon: Icon(Icons.checklist_rtl)),
          items: [
            const DropdownMenuItem(value: 0, child: Text('Aucun : tâche vide')),
            for (final t in models)
              DropdownMenuItem(
                  value: t.id, child: Text('${t.title} · ${t.steps.length} ${plural(t.steps.length, 'étape')}', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _apply(models.where((t) => t.id == v).firstOrNull)),
        ),
        _gap,
      ],
      TextField(controller: _title, autofocus: widget.template == null, decoration: const InputDecoration(labelText: 'Titre'), maxLength: 200),
      TextField(controller: _desc, decoration: const InputDecoration(labelText: 'Description (facultatif)'), minLines: 3, maxLines: 8),
      if (_steps.isNotEmpty) ...[
        _gap,
        if (_kind == 'q')
          Text('Les étapes du modèle ne s’appliquent pas aux tâches répétées.',
              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant))
        else
          _StepsPreview(_steps, onRemove: (i) => setState(() => _steps.removeAt(i))),
      ],
      _gap,
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 's', label: Text('Ponctuelle')),
          ButtonSegment(value: 'p', label: Text('Projet')),
          ButtonSegment(value: 'q', label: Text('Répétée')),
        ],
        selected: {_kind},
        onSelectionChanged: (v) => setState(() => _kind = v.first),
      ),
      _gap,
      if (_kind == 'p')
        projects.isEmpty
            ? const Text('Aucun projet ouvert. Créez-en un dans « Projets ».')
            : DropdownButtonFormField<int>(
                key: ValueKey('projet-$_project'),
                initialValue: _project,
                decoration: const InputDecoration(labelText: 'Projet'),
                items: [for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.name))],
                onChanged: (v) => setState(() => _project = v),
              ),
      if (_kind == 'q') ...[
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Chaque semaine')),
            ButtonSegment(value: true, label: Text('Chaque mois')),
          ],
          selected: {_monthly},
          onSelectionChanged: (v) => setState(() => _monthly = v.first),
        ),
        _gap,
        if (_monthly)
          DropdownButtonFormField<int>(
            key: ValueKey('jour-$_monthday'),
            initialValue: _monthday,
            decoration: InputDecoration(
              labelText: 'Jour du mois',
              helperText: _monthday > 28 ? 'Les mois plus courts, ce sera le dernier jour du mois.' : null,
            ),
            items: [for (var d = 1; d <= 31; d++) DropdownMenuItem(value: d, child: Text(d == 1 ? 'Le 1er' : 'Le $d'))],
            onChanged: (v) => setState(() => _monthday = v ?? _monthday),
          )
        else ...[
          const Text('Se répète le', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (d, l) in weekDays)
              FilterChip(
                label: Text(l),
                selected: _days.contains(d),
                onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
              ),
          ]),
        ],
      ],
      if (_kind != 'q') DateField(label: 'Échéance', value: _due, onChanged: (v) => setState(() => _due = v)),
      _gap,
      if (_kind != 'q') ...[
        AssetField(value: _asset, onChanged: (v) => setState(() => _asset = v)),
        _gap,
        const Text('Étiquettes (facultatif)', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        LabelPicker(value: _labels, onChanged: (v) => setState(() => _labels = v)),
        _gap,
      ],
      if (s.isAdmin)
        DropdownButtonFormField<int>(
          key: ValueKey('membre-$_assignee'),
          initialValue: _assignee,
          decoration: const InputDecoration(labelText: 'Assignée à'),
          items: [for (final u in s.activeUsers) DropdownMenuItem(value: u.id, child: Text(u.id == s.me.id ? '${u.name} (moi)' : u.name))],
          onChanged: (v) => setState(() => _assignee = v ?? s.me.id),
        )
      else
        Text('Assignée à vous. Seul le responsable peut assigner une tâche à un autre membre.',
            style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      _gap,
      Row(children: [
        Expanded(child: priorityField(_prio, (v) => setState(() => _prio = v))),
      ]),
      _gap,
      DurationField(key: ValueKey('duree-${_tpl?.id}'), minutes: _minutes, onChanged: (v) => _minutes = v),
      formButtons(context, 'Créer la tâche', _busy ? null : _save),
    ]);
  }
}

/// Étapes reprises du modèle, avant la création : on peut en retirer.
class _StepsPreview extends StatelessWidget {
  const _StepsPreview(this.steps, {required this.onRemove});
  final List<String> steps;
  final ValueChanged<int> onRemove;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: .5), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${steps.length} ${plural(steps.length, 'étape')} à cocher', style: const TextStyle(fontWeight: FontWeight.w600)),
        for (final (i, x) in steps.indexed)
          Row(children: [
            Icon(Icons.check_box_outline_blank, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text(x)),
            IconButton(tooltip: 'Retirer cette étape', visualDensity: VisualDensity.compact, icon: const Icon(Icons.close, size: 18), onPressed: () => onRemove(i)),
          ]),
      ]),
    );
  }
}

// ---------- Projet ----------
void projectForm(BuildContext context, Project? p) {
  showForm(context, p == null ? 'Nouveau projet' : 'Modifier le projet', (c) => _ProjectForm(p));
}

class _ProjectForm extends StatefulWidget {
  const _ProjectForm(this.p);
  final Project? p;
  @override
  State<_ProjectForm> createState() => _ProjectFormState();
}

class _ProjectFormState extends State<_ProjectForm> {
  late final _name = TextEditingController(text: widget.p?.name);
  late final _desc = TextEditingController(text: widget.p?.description);
  late String? _due = widget.p?.due;

  Future<void> _save() async {
    final body = {'name': _name.text, 'description': _desc.text, 'due': _due};
    final p = widget.p;
    final ok = await run(context, (a) => p == null ? a.post('/api/projects', body) : a.patch('/api/projects/${p.id}', body),
        ok: p == null ? 'Projet créé.' : 'Projet enregistré.');
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: _name, autofocus: p == null, decoration: const InputDecoration(labelText: 'Nom du projet'), maxLength: 120),
      TextField(controller: _desc, decoration: const InputDecoration(labelText: 'Description (facultatif)'), minLines: 3, maxLines: 8),
      _gap,
      DateField(label: 'Échéance', value: _due, onChanged: (v) => setState(() => _due = v)),
      formButtons(
        context,
        'Enregistrer',
        _save,
        extra: p == null
            ? null
            : TextButton(
                onPressed: () async {
                  final ok = await run(context, (a) => a.patch('/api/projects/${p.id}', {'archived': !p.archived}),
                      ok: p.archived ? 'Projet restauré.' : 'Projet archivé.');
                  if (ok && context.mounted) Navigator.pop(context);
                },
                child: Text(p.archived ? 'Restaurer' : 'Archiver'),
              ),
      ),
    ]);
  }
}

// ---------- Membre (responsable) ----------
void userForm(BuildContext context, User? u) {
  showForm(context, u == null ? 'Ajouter un membre' : u.name, (c) => _UserForm(u));
}

Future<void> showTempPassword(BuildContext context, String name, String pw) => showDialog(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Mot de passe provisoire'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Transmettez-le à $name. Il ne sera plus affiché et devra être changé à la première connexion.'),
          const SizedBox(height: 14),
          SelectableText(pw, style: const TextStyle(fontFamily: 'monospace', fontSize: 20, fontWeight: FontWeight.w700)),
        ]),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: pw));
              toast(context, 'Mot de passe copié.');
            },
            child: const Text('Copier'),
          ),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('C’est noté')),
        ],
      ),
    );

class _UserForm extends StatefulWidget {
  const _UserForm(this.u);
  final User? u;
  @override
  State<_UserForm> createState() => _UserFormState();
}

class _UserFormState extends State<_UserForm> {
  final _name = TextEditingController(), _email = TextEditingController();
  late bool _admin = widget.u?.isAdmin ?? false;

  Future<void> _create() async {
    final s = Store.read(context);
    try {
      final j = await s.api!.post('/api/users', {'name': _name.text, 'email': _email.text, 'role': _admin ? 'admin' : 'member'});
      await s.refresh();
      if (!mounted) return;
      final name = _name.text.trim();
      Navigator.pop(context);
      await showTempPassword(context, name, j['password'] as String);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    if (u == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _name, autofocus: true, decoration: const InputDecoration(labelText: 'Nom')),
        _gap,
        TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'E-mail')),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Responsable (peut assigner les tâches et gérer l’équipe)'),
          value: _admin,
          onChanged: (v) => setState(() => _admin = v ?? false),
        ),
        formButtons(context, 'Créer le compte', _create),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(u.email, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Responsable'),
        value: _admin,
        onChanged: (v) async {
          if (await run(context, (a) => a.patch('/api/users/${u.id}', {'role': v ? 'admin' : 'member'}), ok: 'Rôle modifié.')) {
            setState(() => _admin = v);
          }
        },
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        OutlinedButton(
          onPressed: () async {
            if (!await confirm(context, 'Réinitialiser le mot de passe ?', '${u.name} sera déconnecté et devra utiliser un mot de passe provisoire.', 'Réinitialiser')) return;
            if (!context.mounted) return;
            try {
              final j = await Store.read(context).api!.patch('/api/users/${u.id}', {'reset': true});
              if (context.mounted) await showTempPassword(context, u.name, j['password'] as String);
            } catch (e) {
              if (context.mounted) toast(context, '$e');
            }
          },
          child: const Text('Réinitialiser le mot de passe'),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () async {
            if (!await confirm(context, 'Désactiver ce compte ?', '${u.name} ne pourra plus se connecter. Ses tâches restent visibles.', 'Désactiver')) return;
            if (!context.mounted) return;
            if (await run(context, (a) => a.patch('/api/users/${u.id}', {'active': false}), ok: 'Compte désactivé.') && context.mounted) {
              Navigator.pop(context);
            }
          },
          child: const Text('Désactiver le compte'),
        ),
      ]),
      formButtons(context, 'Fermer', () => Navigator.pop(context)),
    ]);
  }
}

// ---------- Demande d'aide ----------
void askHelp(BuildContext context, Task t) {
  showForm(context, 'Demander de l’aide', (c) => _HelpForm(t));
}

class _HelpForm extends StatefulWidget {
  const _HelpForm(this.t);
  final Task t;
  @override
  State<_HelpForm> createState() => _HelpFormState();
}

class _HelpFormState extends State<_HelpForm> {
  final _msg = TextEditingController();
  final Set<int> _to = {};

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final others = s.activeUsers.where((u) => u.id != s.me.id).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Sur « ${widget.t.title} »'),
      _gap,
      const Text('À qui ?', style: TextStyle(fontWeight: FontWeight.w600)),
      for (final u in others)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(u.name),
          value: _to.contains(u.id),
          onChanged: (v) => setState(() => v == true ? _to.add(u.id) : _to.remove(u.id)),
        ),
      _gap,
      TextField(
        controller: _msg,
        decoration: const InputDecoration(labelText: 'Votre difficulté', hintText: 'Où bloquez-vous ? Qu’avez-vous déjà essayé ?'),
        minLines: 3,
        maxLines: 8,
        maxLength: 2000,
      ),
      formButtons(context, 'Envoyer la demande', () async {
        final ok = await run(context, (a) => a.post('/api/tasks/${widget.t.id}/help', {'message': _msg.text, 'to': _to.toList()}),
            ok: 'Demande d’aide envoyée.');
        if (ok && context.mounted) Navigator.pop(context);
      }),
    ]);
  }
}
