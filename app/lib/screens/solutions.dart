import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../widgets.dart';

/// Base de connaissances : les solutions notées en terminant les tâches.
class SolutionsScreen extends StatefulWidget {
  const SolutionsScreen({super.key});
  @override
  State<SolutionsScreen> createState() => _SolutionsScreenState();
}

class _SolutionsScreenState extends State<SolutionsScreen> {
  List<Solution>? _list;
  int _total = 0;
  String? _error;
  final _q = TextEditingController();
  Timer? _wait;
  Object? _seen;
  int _seq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Une solution a été notée ou modifiée par un collègue : on recharge.
    final b = Store.of(context).boot;
    if (!identical(b, _seen)) {
      _seen = b;
      _load();
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    try {
      final j = await Store.read(context).api!.get(
              '/api/solutions?q=${Uri.encodeQueryComponent(_q.text.trim())}')
          as Map;
      if (!mounted || seq != _seq) return;
      setState(() {
        _list = [
          for (final x in j['solutions'] as List? ?? const [])
            Solution.fromJson(Map<String, dynamic>.from(x as Map))
        ];
        _total = (j['total'] as num?)?.toInt() ?? 0;
        _error = null;
      });
    } catch (e) {
      if (mounted && seq == _seq) {
        setState(() =>
            _error = e is ApiException ? e.message : 'Chargement impossible.');
      }
    }
  }

  void _search() {
    setState(() {});
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 300), _load);
  }

  void _clear() {
    _q.clear();
    _wait?.cancel();
    setState(() {});
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final q = _q.text.trim();
    final list = _list;
    Widget body;
    String? count;
    if (_error != null) {
      body = EmptyBox(_error!,
          action: TextButton(onPressed: _load, child: const Text('Réessayer')));
    } else if (list == null) {
      body = const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()));
    } else if (_total == 0) {
      body = const EmptyBox(
          'Aucune solution notée pour l’instant. En terminant une tâche, notez en une ligne comment vous l’avez résolue : elle apparaîtra ici.');
    } else if (list.isEmpty) {
      body = EmptyBox('Aucune solution ne correspond à « $q ».',
          action: TextButton(
              onPressed: _clear, child: const Text('Tout afficher')));
    } else {
      count = q.isEmpty
          ? '$_total ${plural(_total, 'solution notée', 'solutions notées')}${_total > list.length ? ' · les ${list.length} plus récentes' : ''}'
          : '${list.length} ${plural(list.length, 'solution trouvée', 'solutions trouvées')}';
      body = CardList(children: [for (final s in list) SolutionTile(s)]);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Base de connaissances')),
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
                    children: [
                      Text(
                          'Comment l’équipe a déjà réglé chaque problème. Cherchez un mot de la panne : licence, imprimante, VPN…',
                          style: small),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _q,
                        onChanged: (_) => _search(),
                        onSubmitted: (_) => _load(),
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Rechercher une solution',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: q.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Effacer la recherche',
                                  onPressed: _clear,
                                  icon: const Icon(Icons.close)),
                        ),
                      ),
                      if (count != null) ...[
                        const SizedBox(height: 10),
                        Text(count, style: small),
                      ],
                      const SizedBox(height: 10),
                      body,
                    ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Une solution : la tâche d'origine, ce qui l'a réglée, qui et quand.
class SolutionTile extends StatelessWidget {
  const SolutionTile(this.s, {super.key});
  final Solution s;

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final meta = [
      st.user(s.assigneeId).name,
      if (s.doneAt != null) solvedOn(s.doneAt!),
      if (s.asset.isNotEmpty) s.asset,
      if (s.status != 'done') 'tâche ${statusLabels[s.status]?.toLowerCase()}',
    ].join(' · ');
    return InkWell(
      onTap: () => openTask(context, s.id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.lightbulb_outline, size: 20, color: cs.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(s.solution),
              const SizedBox(height: 4),
              Text(meta, style: small),
            ]),
          ),
          Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
        ]),
      ),
    );
  }
}

/// Sur une tâche en cours : les solutions déjà trouvées pour un problème proche.
class SimilarSolutions extends StatelessWidget {
  const SimilarSolutions(this.list, {super.key});
  final List<Solution> list;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: .35),
        border: Border.all(color: cs.primary.withValues(alpha: .3)),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
          child: Text(
              list.length == 1
                  ? 'Déjà résolu : une solution pour un problème proche'
                  : 'Déjà résolu : ${list.length} solutions pour des problèmes proches',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        for (final s in list) SolutionTile(s),
      ]),
    );
  }
}

String solvedOn(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : 'le ${longDate(ymd(d))}';
}

/// Note, modifie ou retire la solution d'une tâche. Renvoie vrai si elle a changé.
Future<bool> noteSolution(BuildContext context, Task t,
    {String? initial}) async {
  final c = TextEditingController(text: initial ?? t.solution);
  final had = (initial ?? t.solution).isNotEmpty;
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Comment l’avez-vous résolue ?'),
      content: SizedBox(
        width: 460,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.title,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              TextField(
                controller: c,
                autofocus: true,
                minLines: 2,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: solutionHint),
              ),
              const SizedBox(height: 8),
              Text(
                  'Une ligne suffit : la prochaine fois, l’équipe la retrouvera dans la base de connaissances.',
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(d).colorScheme.onSurfaceVariant)),
            ]),
      ),
      actions: [
        if (had)
          TextButton(
              onPressed: () => Navigator.pop(d, ''),
              child: const Text('Retirer')),
        TextButton(
            onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
        FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: const Text('Enregistrer')),
      ],
    ),
  );
  // Le champ sert encore pendant la fermeture du dialogue : on ne libère pas le contrôleur ici.
  if (r == null || !context.mounted) return false;
  if (r.isEmpty && !had) return false;
  return run(context, (a) => a.patch('/api/tasks/${t.id}', {'solution': r}),
      ok: r.isEmpty ? 'Solution retirée.' : 'Solution enregistrée.');
}

const solutionHint =
    'Ex. : licence réactivée dans Odoo › Paramètres, puis caisse redémarrée';
