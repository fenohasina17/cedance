import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'forms.dart';

const _gap = SizedBox(height: 14);

/// Section « Modèles de procédures » de l'écran Projets : une tâche type et ses
/// étapes, créée en un clic. On n'oublie plus d'étape, et le savoir-faire ne
/// repose plus sur une seule personne.
class TemplatesSection extends StatelessWidget {
  const TemplatesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final list = s.boot!.templates;
    return Section(
      'Modèles de procédures',
      trailing: OutlinedButton.icon(
          onPressed: () => templateForm(context),
          icon: const Icon(Icons.add),
          label: const Text('Nouveau modèle')),
      child: list.isEmpty
          ? Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                          'Une tâche type avec ses étapes déjà prêtes : on la crée en un clic, et personne n’oublie une étape.'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => run(
                            context, (a) => a.post('/api/templates/exemples'),
                            ok: 'Modèles ajoutés. Adaptez-les à votre façon de faire.'),
                        icon: const Icon(Icons.playlist_add_check),
                        label: const Text('Ajouter les modèles proposés'),
                      ),
                      const SizedBox(height: 8),
                      Text(
                          'Arrivée d’un employé, départ d’un employé, installation d’une caisse, contrôle des sauvegardes.',
                          style: TextStyle(
                              fontSize: 13, color: cs.onSurfaceVariant)),
                    ]),
              ),
            )
          : CardList(children: [for (final t in list) _TemplateTile(t)]),
    );
  }
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile(this.t);
  final Template t;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final mine = s.isAdmin || t.creatorId == s.me.id;
    // Sur téléphone, la place va au titre : la ligne entière ouvre le modèle.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return ListTile(
      leading: narrow ? null : const Icon(Icons.checklist_rtl),
      title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([
        '${t.steps.length} ${plural(t.steps.length, 'étape')}',
        if (t.minutes > 0) dur(t.minutes),
        'priorité ${prioLabels[t.priority]!.toLowerCase()}',
      ].join(' · ')),
      onTap: () => newTask(context, template: t),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (mine)
          IconButton(
              tooltip: 'Modifier le modèle',
              onPressed: () => templateForm(context, t: t),
              icon: const Icon(Icons.edit_outlined)),
        if (narrow)
          IconButton.filledTonal(
              tooltip: 'Utiliser ce modèle',
              onPressed: () => newTask(context, template: t),
              icon: const Icon(Icons.add_task))
        else
          FilledButton.tonal(
              onPressed: () => newTask(context, template: t),
              child: const Text('Utiliser')),
      ]),
    );
  }
}

/// Créer ou modifier un modèle. Avec [from], le modèle part d'une tâche
/// existante (« Enregistrer comme modèle ») : titre, description, priorité,
/// durée et étapes.
Future<void> templateForm(BuildContext context,
        {Template? t, TaskDetail? from}) =>
    showForm(context, t == null ? 'Nouveau modèle' : 'Modifier le modèle',
        (c) => _TemplateForm(t: t, from: from));

class _TemplateForm extends StatefulWidget {
  const _TemplateForm({this.t, this.from});
  final Template? t;
  final TaskDetail? from;
  @override
  State<_TemplateForm> createState() => _TemplateFormState();
}

class _TemplateFormState extends State<_TemplateForm> {
  late final _title = TextEditingController(
      text: widget.t?.title ?? widget.from?.task.title ?? '');
  late final _desc = TextEditingController(
      text: widget.t?.description ?? widget.from?.task.description ?? '');
  late final _steps = TextEditingController(
      text: (widget.t?.steps ??
              [
                for (final x in widget.from?.steps ?? const <TaskStep>[])
                  x.title
              ])
          .join('\n'));
  late int _prio = widget.t?.priority ?? widget.from?.task.priority ?? 2;
  late int _minutes = widget.t?.minutes ?? widget.from?.task.minutes ?? 0;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _steps.dispose();
    super.dispose();
  }

  List<String> get _list => [
        for (final x in _steps.text.split('\n'))
          if (x.trim().isNotEmpty) x.trim()
      ];

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      return toast(context, 'Nom du modèle : champ obligatoire.');
    }
    setState(() => _busy = true);
    final t = widget.t;
    final body = {
      'title': _title.text,
      'description': _desc.text,
      'priority': _prio,
      'minutes': _minutes,
      'steps': _list,
    };
    final ok = await run(
        context,
        (a) => t == null
            ? a.post('/api/templates', body)
            : a.patch('/api/templates/${t.id}', body),
        ok: t == null
            ? 'Modèle enregistré. Il est proposé dans « Nouvelle tâche ».'
            : 'Modèle modifié.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final t = widget.t!;
    if (!await confirm(
        context,
        'Supprimer le modèle ?',
        '« ${t.title} » ne sera plus proposé. Les tâches déjà créées avec ce modèle restent.',
        'Supprimer')) {
      return;
    }
    if (!mounted) return;
    if (await run(context, (a) => a.delete('/api/templates/${t.id}'),
            ok: 'Modèle supprimé.') &&
        mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = _list.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
          controller: _title,
          autofocus: widget.t == null && widget.from == null,
          decoration: const InputDecoration(
              labelText: 'Nom du modèle',
              hintText: 'Par exemple : Arrivée d’un employé'),
          maxLength: 200),
      TextField(
          controller: _desc,
          decoration: const InputDecoration(
              labelText: 'Description (facultatif)',
              helperText: 'Reprise dans chaque tâche créée avec ce modèle.'),
          minLines: 2,
          maxLines: 6),
      _gap,
      TextField(
        controller: _steps,
        decoration: const InputDecoration(
            labelText: 'Étapes',
            helperText: 'Une étape par ligne, dans l’ordre où on les fait.',
            alignLabelWithHint: true),
        keyboardType: TextInputType.multiline,
        minLines: 5,
        maxLines: 14,
        onChanged: (_) => setState(() {}),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
            n == 0
                ? 'Aucune étape pour l’instant.'
                : '$n ${plural(n, 'étape')} : l’avancement de la tâche suivra les étapes cochées.',
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
      ),
      _gap,
      priorityField(_prio, (v) => setState(() => _prio = v)),
      _gap,
      DurationField(minutes: _minutes, onChanged: (v) => _minutes = v),
      formButtons(
          context,
          widget.t == null ? 'Enregistrer le modèle' : 'Enregistrer',
          _busy ? null : _save,
          extra: widget.t == null
              ? null
              : TextButton(
                  onPressed: _busy ? null : _delete,
                  style: TextButton.styleFrom(foregroundColor: cs.hot),
                  child: const Text('Supprimer'))),
    ]);
  }
}
