import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'forms.dart';

/// Parc informatique : chaque équipement avec son lieu, son numéro de série et
/// sa garantie. Les tâches s'y rattachent : la fiche d'un matériel montre
/// l'historique de ses pannes.

const _kindIcons = <String, IconData>{
  'poste': Icons.desktop_windows_outlined,
  'portable': Icons.laptop,
  'ecran': Icons.monitor,
  'imprimante': Icons.print_outlined,
  'caisse': Icons.point_of_sale,
  'reseau': Icons.router_outlined,
  'onduleur': Icons.battery_charging_full,
  'serveur': Icons.dns_outlined,
  'telephone': Icons.smartphone,
  'autre': Icons.devices_other,
};
IconData assetIcon(String kind) => _kindIcons[kind] ?? Icons.devices_other;

/// Ce qui mérite un badge : état (hors service) et garantie (finie ou dans les 30 jours).
List<(String, String)> assetBadges(Asset a, {bool open = true}) {
  final d = a.warrantyDays();
  return [
    if (a.status == 'reparation') ('En réparation', 'soon'),
    if (a.status == 'stock') ('En stock', ''),
    if (a.retired) ('Retiré', ''),
    if (d != null && !a.retired && d < 0) ('Garantie finie', 'late'),
    if (d != null && !a.retired && d >= 0 && d <= 30)
      ('Garantie jusqu’au ${shortDate(a.warranty!)}', 'soon'),
    if (open && a.open > 0) ('${a.open} en cours', 'open'),
  ];
}

class AssetBadge extends StatelessWidget {
  const AssetBadge(this.text, this.tone, {super.key});
  final String text, tone;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (fg, bg) = switch (tone) {
      'late' => (cs.hot, cs.hotBg),
      'soon' => (cs.warn, cs.warnBg),
      'open' => (cs.primary, cs.primaryContainer.withValues(alpha: .5)),
      _ => (cs.onSurfaceVariant, cs.surfaceContainerHighest),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(text,
          style:
              TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

Future<List<Asset>> _fetch(BuildContext context) async {
  final j = await Store.read(context).api!.get('/api/assets');
  return [
    for (final x in (j['assets'] as List))
      Asset.fromJson(Map<String, dynamic>.from(x as Map))
  ];
}

String _place(Asset a) => [
      if (a.holder.isNotEmpty) a.holder,
      if (a.site.isNotEmpty) a.site,
    ].join(' · ');

// ---------- Écran Parc ----------
class ParcView extends StatefulWidget {
  const ParcView({super.key});
  @override
  State<ParcView> createState() => _ParcViewState();
}

class _ParcViewState extends State<ParcView> {
  List<Asset>? _all;
  String? _error;
  final _q = TextEditingController();
  String? _kind;
  bool _watch = false, _retired = false, _busy = false;
  Object? _seen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Les données de l'équipe ont changé (un collègue a modifié le parc) : on recharge.
    final b = Store.of(context).boot;
    if (!identical(b, _seen)) {
      _seen = b;
      _load();
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await _fetch(context);
      if (mounted) {
        setState(() {
          _all = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _error = e is ApiException ? e.message : 'Chargement impossible.');
      }
    }
  }

  List<Asset> get _shown {
    final words = _q.text.trim().toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    return [
      for (final a in _all!)
        if (a.retired == _retired &&
            (_kind == null || a.kind == _kind) &&
            (!_watch || a.warrantyWatch) &&
            words.every(a.haystack.contains))
          a
    ];
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final bytes = await Store.read(context).api!.getBytes('/api/assets.csv');
      final where = await FileSaver.instance.saveFile(
        name: 'parc-${ymd(DateTime.now())}',
        bytes: bytes,
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      if (mounted) {
        toast(
            context,
            where.isEmpty
                ? 'Fichier enregistré : il s’ouvre dans Excel.'
                : 'Fichier enregistré : $where');
      }
    } catch (e) {
      if (mounted) {
        toast(context, e is ApiException ? e.message : 'Export impossible.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: const ['csv', 'txt']);
    if (files.isEmpty || !mounted) return;
    final bytes = await files.first.readAsBytes();
    // Excel enregistre souvent en UTF-8, parfois en Windows-1252 : on essaie l'un puis l'autre.
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      text = latin1.decode(bytes);
    }
    if (!mounted) return;
    if (utf8.encode(text).length > 190000) {
      return toast(context,
          'Fichier trop gros pour un seul import (1 500 lignes environ). Coupez-le en plusieurs fichiers.');
    }
    setState(() => _busy = true);
    try {
      final r = await Store.read(context)
          .api!
          .post('/api/assets/import', {'csv': text}) as Map;
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      await showImportResult(context, r);
    } catch (e) {
      if (mounted) {
        toast(context, e is ApiException ? e.message : 'Import impossible.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final all = _all;
    final live = all?.where((a) => !a.retired).toList() ?? const <Asset>[];
    final kinds = <String, int>{};
    for (final a in live) {
      kinds[a.kind] = (kinds[a.kind] ?? 0) + 1;
    }
    final watch = live.where((a) => a.warrantyWatch).length;
    final repair = live.where((a) => a.status == 'reparation').length;
    final retired = (all?.length ?? 0) - live.length;

    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      FilledButton.icon(
          onPressed: () async {
            await assetForm(context);
            _load();
          },
          icon: const Icon(Icons.add),
          label: const Text('Ajouter')),
      PopupMenuButton<String>(
        tooltip: 'Exporter ou importer',
        enabled: !_busy,
        icon: const Icon(Icons.more_vert),
        onSelected: (v) => v == 'export' ? _export() : _import(),
        itemBuilder: (_) => const [
          PopupMenuItem(
              value: 'export',
              child: ListTile(
                  leading: Icon(Icons.download_outlined),
                  title: Text('Exporter pour Excel'))),
          PopupMenuItem(
              value: 'import',
              child: ListTile(
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('Importer un fichier CSV'))),
        ],
      ),
    ]);

    Widget body;
    if (all == null) {
      body = _error != null
          ? EmptyBox(_error!)
          : const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()));
    } else if (all.isEmpty) {
      body = Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
                'Notez ici les postes, imprimantes, caisses, switchs et onduleurs : où ils sont, qui les utilise, leur numéro de série et leur fin de garantie. Rattachez ensuite chaque tâche au matériel concerné pour voir l’historique de ses pannes.'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                  onPressed: () async {
                    await assetForm(context);
                    _load();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Ajouter un matériel')),
              OutlinedButton.icon(
                  onPressed: _busy ? null : _import,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Importer un fichier Excel (CSV)')),
            ]),
            const SizedBox(height: 10),
            Text(
                'Dans Excel : Fichier › Enregistrer sous › CSV. La colonne « Numéro » est obligatoire ; Type, Modèle, N° de série, Utilisateur, Lieu, État, Achat, Fin de garantie et Notes sont reconnues.',
                style: small),
          ]),
        ),
      );
    } else {
      final shown = _shown;
      body = shown.isEmpty
          ? const EmptyBox('Aucun matériel ne correspond à cette recherche.')
          : CardList(children: [
              for (final a in shown) _AssetTile(a, onChanged: _load)
            ]);
    }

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
                  Section(
                    'Matériel',
                    trailing: actions,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (all != null && all.isNotEmpty) ...[
                            Text(
                                [
                                  '${live.length} ${plural(live.length, 'matériel')}',
                                  if (repair > 0) '$repair en réparation',
                                  if (watch > 0)
                                    '$watch ${plural(watch, 'garantie')} à surveiller',
                                ].join(' · '),
                                style: small),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _q,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search),
                                hintText:
                                    'Numéro, modèle, utilisateur, lieu, n° de série',
                                suffixIcon: _q.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Effacer',
                                        icon: const Icon(Icons.close),
                                        onPressed: () =>
                                            setState(() => _q.clear())),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(spacing: 6, runSpacing: 6, children: [
                              ChoiceChip(
                                  label: const Text('Tout'),
                                  selected: _kind == null,
                                  onSelected: (_) =>
                                      setState(() => _kind = null)),
                              for (final k in assetKinds.keys)
                                if (kinds.containsKey(k))
                                  ChoiceChip(
                                      avatar: Icon(assetIcon(k), size: 16),
                                      label: Text(
                                          '${assetKinds[k]} (${kinds[k]})'),
                                      selected: _kind == k,
                                      onSelected: (v) =>
                                          setState(() => _kind = v ? k : null)),
                              if (watch > 0 || _watch)
                                FilterChip(
                                    label:
                                        Text('Garantie à surveiller ($watch)'),
                                    selected: _watch,
                                    onSelected: (v) =>
                                        setState(() => _watch = v)),
                              if (retired > 0 || _retired)
                                FilterChip(
                                    label: Text('Retirés ($retired)'),
                                    selected: _retired,
                                    onSelected: (v) =>
                                        setState(() => _retired = v)),
                            ]),
                            const SizedBox(height: 12),
                          ],
                          body,
                        ]),
                  ),
                ]),
          ),
        ),
      ],
    );
  }
}

Future<void> showImportResult(BuildContext context, Map r) {
  final skipped = (r['skipped'] as List? ?? const []).cast<Map>();
  final more = (r['more'] as num?)?.toInt() ?? 0;
  final added = (r['added'] as num?)?.toInt() ?? 0;
  final updated = (r['updated'] as num?)?.toInt() ?? 0;
  return showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Import terminé'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    '$added ${plural(added, 'matériel ajouté', 'matériels ajoutés')}, $updated ${plural(updated, 'mis à jour', 'mis à jour')}.'),
                if (skipped.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                      '${skipped.length + more} ${plural(skipped.length + more, 'ligne ignorée', 'lignes ignorées')} :',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  for (final x in skipped)
                    Text('Ligne ${x['line']} : ${x['reason']}'),
                  if (more > 0) Text('… et $more autres.'),
                ],
              ]),
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))
      ],
    ),
  );
}

class _AssetTile extends StatelessWidget {
  const _AssetTile(this.a, {required this.onChanged});
  final Asset a;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final cs = Theme.of(context).colorScheme;
    final badges = [
      for (final (t, tone) in assetBadges(a)) AssetBadge(t, tone)
    ];
    final place = _place(a);
    return ListTile(
      leading: Icon(assetIcon(a.kind), color: cs.onSurfaceVariant),
      title: Text(a.label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(place.isEmpty ? assetKinds[a.kind]! : place),
        if (narrow && badges.isNotEmpty) ...[
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, children: badges),
        ],
      ]),
      trailing: !narrow && badges.isNotEmpty
          ? Wrap(spacing: 6, children: badges)
          : null,
      onTap: () async {
        await openAsset(context, a.id);
        onChanged();
      },
    );
  }
}

// ---------- Fiche d'un matériel ----------
Future<void> openAsset(BuildContext context, int id) =>
    showForm(context, 'Matériel', (c) => _AssetSheet(id));

class _AssetSheet extends StatefulWidget {
  const _AssetSheet(this.id);
  final int id;
  @override
  State<_AssetSheet> createState() => _AssetSheetState();
}

class _AssetSheetState extends State<_AssetSheet> {
  AssetDetail? _d;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final j = await Store.read(context).api!.get('/api/assets/${widget.id}');
      if (mounted) {
        setState(() =>
            _d = AssetDetail.fromJson(Map<String, dynamic>.from(j as Map)));
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _error = e is ApiException ? e.message : 'Chargement impossible.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) {
      return _error != null
          ? Text(_error!)
          : const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()));
    }
    final s = Store.of(context);
    final a = d.asset;
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final days = a.warrantyDays();
    final warranty = a.warranty == null
        ? '—'
        : (days! < 0
            ? 'finie le ${longDate(a.warranty!)}'
            : 'jusqu’au ${longDate(a.warranty!)}');
    Widget info(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 130, child: Text(label, style: small)),
            Expanded(child: SelectableText(value.isEmpty ? '—' : value)),
          ]),
        );
    final badges = assetBadges(a, open: false);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(assetIcon(a.kind), size: 30, color: cs.primary),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.tag,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700)),
            if (a.model.isNotEmpty) Text(a.model),
          ]),
        ),
        // En fenêtre (grand écran), pas de flèche retour : un bouton pour fermer.
        if (MediaQuery.sizeOf(context).width >= 600)
          IconButton(
              tooltip: 'Fermer',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close)),
      ]),
      if (badges.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [for (final (t, tone) in badges) AssetBadge(t, tone)]),
      ],
      const SizedBox(height: 16),
      info('Type', assetKinds[a.kind]!),
      info('Utilisateur', a.holder),
      info('Lieu', a.site),
      info('N° de série', a.serial),
      info('État', assetStates[a.status]!),
      info('Achat', a.bought == null ? '' : longDate(a.bought!)),
      info('Garantie', warranty),
      if (a.notes.isNotEmpty) info('Notes', a.notes),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton.icon(
            onPressed: () async {
              await newTask(context, asset: a);
              _load();
            },
            icon: const Icon(Icons.build_outlined),
            label: const Text('Nouvelle intervention')),
        OutlinedButton.icon(
            onPressed: () async {
              await assetForm(context, a: a);
              _load();
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Modifier')),
        if (s.isAdmin)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: cs.hot),
            onPressed: () async {
              if (!await confirm(
                  context,
                  'Supprimer ${a.tag} ?',
                  'Le matériel sort du parc. Ses tâches restent, sans matériel rattaché. Pour garder son historique, marquez-le plutôt « Retiré ».',
                  'Supprimer')) {
                return;
              }
              if (!context.mounted) return;
              if (await run(context, (x) => x.delete('/api/assets/${a.id}'),
                      ok: 'Matériel supprimé.') &&
                  context.mounted) {
                Navigator.pop(context);
              }
            },
            child: const Text('Supprimer'),
          ),
      ]),
      const SizedBox(height: 20),
      Text('Interventions (${d.tasks.length})',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      const SizedBox(height: 6),
      if (d.tasks.isEmpty)
        Text(
            'Aucune intervention pour l’instant. Rattachez une tâche à ce matériel depuis sa fiche, ou créez-la ici.',
            style: small)
      else
        for (final t in d.tasks)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
                t.status == 'done'
                    ? Icons.check_circle_outline
                    : Icons.build_circle_outlined,
                color: t.status == 'done' ? cs.ok : cs.primary),
            title: Text(t.title),
            subtitle: Text(
                '${statusLabels[t.status] ?? t.status} · ${s.user(t.assigneeId).first} · ${when(t.createdAt)}'),
            onTap: () => openTask(context, t.id),
          ),
    ]);
  }
}

// ---------- Formulaire ----------
Future<void> assetForm(BuildContext context, {Asset? a}) => showForm(context,
    a == null ? 'Nouveau matériel' : 'Modifier ${a.tag}', (c) => _AssetForm(a));

class _AssetForm extends StatefulWidget {
  const _AssetForm(this.a);
  final Asset? a;
  @override
  State<_AssetForm> createState() => _AssetFormState();
}

class _AssetFormState extends State<_AssetForm> {
  late final a = widget.a;
  late final _tag = TextEditingController(text: a?.tag ?? '');
  late final _model = TextEditingController(text: a?.model ?? '');
  late final _serial = TextEditingController(text: a?.serial ?? '');
  late final _holder = TextEditingController(text: a?.holder ?? '');
  late final _site = TextEditingController(text: a?.site ?? '');
  late final _notes = TextEditingController(text: a?.notes ?? '');
  late String _kind = a?.kind ?? 'poste', _status = a?.status ?? 'service';
  late String? _bought = a?.bought, _warranty = a?.warranty;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_tag, _model, _serial, _holder, _site, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_tag.text.trim().isEmpty) {
      return toast(context, 'Numéro d’inventaire : champ obligatoire.');
    }
    setState(() => _busy = true);
    final body = {
      'tag': _tag.text,
      'kind': _kind,
      'model': _model.text,
      'serial': _serial.text,
      'holder': _holder.text,
      'site': _site.text,
      'status': _status,
      'bought': _bought,
      'warranty': _warranty,
      'notes': _notes.text,
    };
    final ok = await run(
        context,
        (x) => a == null
            ? x.post('/api/assets', body)
            : x.patch('/api/assets/${a!.id}', body),
        ok: a == null ? 'Matériel ajouté au parc.' : 'Matériel enregistré.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
          controller: _tag,
          autofocus: a == null,
          decoration: const InputDecoration(
              labelText: 'Numéro d’inventaire',
              hintText: 'Par exemple : PC-012, IMP-03, CAISSE-2'),
          maxLength: 40),
      DropdownButtonFormField<String>(
        key: ValueKey('type-$_kind'),
        initialValue: _kind,
        decoration: const InputDecoration(labelText: 'Type'),
        items: [
          for (final e in assetKinds.entries)
            DropdownMenuItem(
                value: e.key,
                child: Row(children: [
                  Icon(assetIcon(e.key), size: 18),
                  const SizedBox(width: 10),
                  Text(e.value),
                ])),
        ],
        onChanged: (v) => setState(() => _kind = v ?? 'poste'),
      ),
      gap,
      TextField(
          controller: _model,
          decoration: const InputDecoration(
              labelText: 'Modèle',
              hintText: 'Par exemple : Dell Latitude 5440')),
      gap,
      TextField(
          controller: _serial,
          decoration: const InputDecoration(labelText: 'N° de série')),
      gap,
      TextField(
          controller: _holder,
          decoration: const InputDecoration(
              labelText: 'Utilisateur',
              hintText: 'La personne ou le service qui s’en sert')),
      gap,
      TextField(
          controller: _site,
          decoration: const InputDecoration(
              labelText: 'Lieu', hintText: 'Site, magasin, bureau')),
      gap,
      DropdownButtonFormField<String>(
        key: ValueKey('etat-$_status'),
        initialValue: _status,
        decoration: const InputDecoration(labelText: 'État'),
        items: [
          for (final e in assetStates.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) => setState(() => _status = v ?? 'service'),
      ),
      gap,
      DateField(
          label: 'Date d’achat',
          value: _bought,
          yearsBack: 20,
          onChanged: (v) => setState(() => _bought = v)),
      gap,
      DateField(
          label: 'Fin de garantie',
          value: _warranty,
          yearsBack: 20,
          onChanged: (v) => setState(() => _warranty = v)),
      gap,
      TextField(
          controller: _notes,
          decoration: const InputDecoration(labelText: 'Notes (facultatif)'),
          minLines: 2,
          maxLines: 6),
      formButtons(context, a == null ? 'Ajouter au parc' : 'Enregistrer',
          _busy ? null : _save),
    ]);
  }
}

// ---------- Choisir un matériel (pour une tâche) ----------
/// [person] : le demandeur d'une demande du guichet ; son matériel est proposé en premier.
Future<Asset?> pickAsset(BuildContext context, {String? person}) =>
    showDialog<Asset>(
        context: context, builder: (_) => _AssetPicker(person: person));

class _AssetPicker extends StatefulWidget {
  const _AssetPicker({this.person});
  final String? person;
  @override
  State<_AssetPicker> createState() => _AssetPickerState();
}

class _AssetPickerState extends State<_AssetPicker> {
  List<Asset>? _all;
  String? _error;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetch(context).then((l) {
      if (mounted) setState(() => _all = l.where((a) => !a.retired).toList());
    }, onError: (Object e) {
      if (mounted) {
        setState(() =>
            _error = e is ApiException ? e.message : 'Chargement impossible.');
      }
    });
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  bool _his(Asset a) {
    final p = widget.person?.trim().toLowerCase() ?? '';
    if (p.isEmpty || a.holder.isEmpty) return false;
    final h = a.holder.toLowerCase();
    return h.contains(p) || p.contains(h);
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final words = _q.text.trim().toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    final shown = all == null
        ? const <Asset>[]
        : [
            for (final a in all)
              if (words.every(a.haystack.contains)) a
          ];
    final his = shown.where(_his).toList();
    final rest = shown.where((a) => !_his(a)).toList();
    Widget tile(Asset a) => ListTile(
          leading: Icon(assetIcon(a.kind)),
          title: Text(a.label),
          subtitle: _place(a).isEmpty ? null : Text(_place(a)),
          onTap: () => Navigator.pop(context, a),
        );
    final head = TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant);
    return AlertDialog(
      title: const Text('Matériel concerné'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 480,
        height: 460,
        child: Column(children: [
          TextField(
            controller: _q,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Numéro, modèle, utilisateur, lieu'),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: all == null
                ? Center(
                    child: _error != null
                        ? Text(_error!)
                        : const CircularProgressIndicator())
                : shown.isEmpty
                    ? Center(
                        child: Text(all.isEmpty
                            ? 'Le parc est vide : ajoutez d’abord du matériel dans « Parc ».'
                            : 'Aucun matériel ne correspond.'))
                    : ListView(children: [
                        if (his.isNotEmpty) ...[
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                              child: Text('Matériel de ${widget.person}',
                                  style: head)),
                          for (final a in his) tile(a),
                          if (rest.isNotEmpty)
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                child: Text('Tout le parc', style: head)),
                        ],
                        for (final a in rest) tile(a),
                      ]),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'))
      ],
    );
  }
}

/// Champ « Matériel concerné » d'un formulaire de tâche.
class AssetField extends StatelessWidget {
  const AssetField(
      {super.key, required this.value, required this.onChanged, this.person});
  final Asset? value;
  final ValueChanged<Asset?> onChanged;
  final String? person;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () async {
          final a = await pickAsset(context, person: person);
          if (a != null) onChanged(a);
        },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: 'Matériel concerné (facultatif)',
            prefixIcon: Icon(value == null
                ? Icons.devices_outlined
                : assetIcon(value!.kind)),
            suffixIcon: value == null
                ? const Icon(Icons.search)
                : IconButton(
                    tooltip: 'Retirer le matériel',
                    icon: const Icon(Icons.close),
                    onPressed: () => onChanged(null)),
          ),
          child: Text(value?.label ?? 'Aucun'),
        ),
      );
}
