import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

IconData toolIcon(String kind) => switch (kind) {
      'kuma' => Icons.monitor_heart_outlined,
      'zabbix' => Icons.dns_outlined,
      'grafana' => Icons.query_stats,
      'email' => Icons.mail_outline,
      _ => Icons.webhook,
    };

/// Supervision : les outils qui créent seuls une tâche urgente quand quelque chose tombe en panne.
class SupervisionScreen extends StatefulWidget {
  const SupervisionScreen({super.key});
  @override
  State<SupervisionScreen> createState() => _SupervisionScreenState();
}

class _SupervisionScreenState extends State<SupervisionScreen> {
  List<AlertSource>? _list;
  Map? _smtp;
  String? _error;
  Object? _seen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Une alerte est arrivée ou un réglage a changé : on recharge.
    final b = Store.of(context).boot;
    if (!identical(b, _seen)) {
      _seen = b;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final j = await Store.read(context).api!.get('/api/supervision') as Map;
      if (!mounted) return;
      setState(() {
        _list = [
          for (final x in j['sources'] as List? ?? const [])
            AlertSource.fromJson(Map<String, dynamic>.from(x as Map))
        ];
        _smtp = j['smtp'] as Map?;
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
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final list = _list;
    final Widget body;
    if (_error != null) {
      body = EmptyBox(_error!,
          action: TextButton(onPressed: _load, child: const Text('Réessayer')));
    } else if (list == null) {
      body = const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()));
    } else if (list.isEmpty) {
      body = const EmptyBox(
          'Aucun outil branché pour l’instant. Ajoutez Uptime Kuma, Zabbix, Grafana ou l’adresse où envoyer les e-mails de sauvegarde.');
    } else {
      body = Column(children: [
        for (final s in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _SourceCard(s, smtp: _smtp),
          ),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Supervision')),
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
                          'Chaque outil a son adresse secrète. Une alerte crée une tâche urgente ; si elle revient, elle complète la même tâche ; quand c’est rétabli, la personne est prévenue.',
                          style: small),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                            onPressed: () => sourceForm(context),
                            icon: const Icon(Icons.add),
                            label: const Text('Brancher un outil')),
                      ),
                      const SizedBox(height: 16),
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

class _SourceCard extends StatelessWidget {
  const _SourceCard(this.s, {required this.smtp});
  final AlertSource s;
  final Map? smtp;

  List<String> _steps() => switch (s.kind) {
        'kuma' => [
            'Dans Uptime Kuma : Paramètres › Notifications › Configurer une notification.',
            'Type « Webhook », URL : l’adresse ci-dessus, corps « application/json ».',
            'Cochez « Appliquer sur toutes les sondes existantes », puis « Tester » : « Message de test reçu » s’affiche ici.',
          ],
        'zabbix' => [
            'Dans Zabbix : Alertes › Types de média › Créer un type de média « Webhook ».',
            'Collez le script de la section « Supervision » du README, avec le paramètre url = l’adresse ci-dessus.',
            'Donnez ce média à l’utilisateur qui reçoit les alertes, et cochez les messages de problème et de rétablissement dans l’action.',
          ],
        'grafana' => [
            'Grafana : Alertes › Points de contact › Ajouter, intégration « Webhook », URL : l’adresse ci-dessus.',
            'Prometheus Alertmanager : un « receiver » avec webhook_configs et cette URL.',
            'Le bouton « Tester » de Grafana affiche « Message de test reçu » ici.',
          ],
        'email' => [
            if (smtp != null)
              'Dans l’outil de sauvegarde, envoi des e-mails : serveur SMTP ${smtp!['host']} (le serveur Cadence), port ${smtp!['port']}, sans chiffrement. Si un identifiant est exigé, n’importe lequel convient.',
            'Destinataire : l’adresse ci-dessus.',
            'Un échec crée une tâche urgente ; un e-mail « réussi » pour la même sauvegarde marque l’alerte comme rétablie.',
          ],
        _ => [
            'L’outil envoie une requête POST en JSON à l’adresse ci-dessus :',
            '{"title": "…", "message": "…", "id": "…", "status": "problem" ou "resolved", "severity": "high"}',
            'La même valeur de « id » relie l’alerte et son rétablissement.',
          ],
      };

  Future<void> _act(BuildContext context, String what) async {
    switch (what) {
      case 'edit':
        await sourceForm(context, s);
      case 'pause':
        await run(context,
            (a) => a.patch('/api/supervision/${s.id}', {'active': !s.active}),
            ok: s.active
                ? 'Source en pause : ses alertes sont refusées.'
                : 'Source réactivée.');
      case 'key':
        if (!await confirm(
                context,
                'Changer l’adresse ?',
                'L’adresse actuelle cessera de marcher : il faudra coller la nouvelle dans l’outil. À faire si elle a été divulguée.',
                'Changer') ||
            !context.mounted) {
          return;
        }
        await run(context,
            (a) => a.patch('/api/supervision/${s.id}', {'new_key': true}),
            ok: 'Nouvelle adresse créée : collez-la dans l’outil.');
      case 'delete':
        if (!await confirm(
                context,
                'Supprimer « ${s.name} » ?',
                'Ses alertes ne créeront plus de tâches. Les tâches déjà créées restent.',
                'Supprimer') ||
            !context.mounted) {
          return;
        }
        await run(context, (a) => a.delete('/api/supervision/${s.id}'),
            ok: 'Source supprimée.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(toolIcon(s.kind), color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16)),
                    Text(alertTools[s.kind]!, style: small),
                  ]),
            ),
            if (!s.active) const Tag('En pause'),
            PopupMenuButton<String>(
              tooltip: 'Plus d’actions',
              onSelected: (v) => _act(context, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Modifier')),
                PopupMenuItem(
                    value: 'pause',
                    child: Text(s.active ? 'Mettre en pause' : 'Réactiver')),
                const PopupMenuItem(
                    value: 'key', child: Text('Changer l’adresse')),
                const PopupMenuItem(value: 'delete', child: Text('Supprimer')),
              ],
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  Text(
                      s.byMail
                          ? 'Adresse où envoyer les e-mails'
                          : 'Adresse à coller dans l’outil',
                      style: small),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
                    decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: .7),
                        borderRadius: BorderRadius.circular(8)),
                    child: Row(children: [
                      Expanded(
                          child: SelectableText(s.address,
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 13))),
                      IconButton(
                        tooltip: 'Copier l’adresse',
                        icon: const Icon(Icons.copy, size: 20),
                        onPressed: () async {
                          await Clipboard.setData(
                              ClipboardData(text: s.address));
                          if (context.mounted) {
                            toast(context, 'Adresse copiée.');
                          }
                        },
                      ),
                    ]),
                  ),
                  if (s.byMail && smtp == null) ...[
                    const SizedBox(height: 6),
                    Text(
                        'La réception des e-mails n’est pas activée sur le serveur : ajoutez SUPERVISION_SMTP_PORT=2525 à sa configuration, puis redémarrez-le.',
                        style: TextStyle(
                            fontSize: 13,
                            color: cs.hot,
                            fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 10),
                  Text(
                      s.assigneeId == null
                          ? 'Tâches confiées au responsable'
                          : 'Tâches confiées à ${st.user(s.assigneeId).name}',
                      style: small),
                  if (st.boot!.oncall != null) ...[
                    const SizedBox(height: 2),
                    Text(
                        s.oncall
                            ? 'Urgences hors des heures de bureau : la personne d’astreinte'
                            : 'Hors des heures de bureau : la tâche attend le matin',
                        style: small),
                  ],
                  const SizedBox(height: 2),
                  Text(
                      s.lastAt == null
                          ? 'Rien reçu pour l’instant.'
                          : 'Reçu ${ago(s.lastAt!)} : ${s.lastText}',
                      style: small),
                  if (s.open > 0) ...[
                    const SizedBox(height: 2),
                    Text(
                        '${s.open} ${plural(s.open, 'tâche en cours', 'tâches en cours')}',
                        style: TextStyle(
                            fontSize: 13,
                            color: cs.hot,
                            fontWeight: FontWeight.w600)),
                  ],
                  Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 12),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      title: Text('Comment le brancher',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: cs.primary)),
                      children: [
                        for (final (i, t) in _steps().indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text('${i + 1}. $t'),
                          ),
                      ],
                    ),
                  ),
                ]),
          ),
        ]),
      ),
    );
  }
}

/// Brancher un outil, ou modifier une source.
Future<void> sourceForm(BuildContext context, [AlertSource? s]) =>
    showDialog(context: context, builder: (_) => _SourceForm(s));

class _SourceForm extends StatefulWidget {
  const _SourceForm(this.s);
  final AlertSource? s;
  @override
  State<_SourceForm> createState() => _SourceFormState();
}

class _SourceFormState extends State<_SourceForm> {
  late final _name = TextEditingController(text: widget.s?.name);
  late String _kind = widget.s?.kind ?? 'kuma';
  late int? _to = widget.s?.assigneeId;
  // Par défaut, un échec de sauvegarde attend le matin ; une panne réveille l'astreinte.
  late bool _oncall = widget.s?.oncall ?? _kind != 'email';
  bool _touched = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final body = {
      'name': _name.text,
      'kind': _kind,
      'assignee_id': _to,
      'oncall': _oncall
    };
    final s = widget.s;
    final ok = await run(
        context,
        (a) => s == null
            ? a.post('/api/supervision', body)
            : a.patch('/api/supervision/${s.id}', body),
        ok: s == null
            ? 'Adresse créée : collez-la dans l’outil.'
            : 'Source enregistrée.');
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
    return AlertDialog(
      title:
          Text(widget.s == null ? 'Brancher un outil' : 'Modifier la source'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _name,
            autofocus: widget.s == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                labelText: 'Nom', hintText: 'Ex. : Sondes des magasins'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Outil'),
            items: [
              for (final e in alertTools.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value))
            ],
            onChanged: (v) => setState(() {
              _kind = v ?? _kind;
              if (widget.s == null && !_touched) _oncall = _kind != 'email';
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: _to,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Tâches confiées à'),
            items: [
              const DropdownMenuItem(
                  value: null, child: Text('Le responsable')),
              for (final u in st.activeUsers)
                DropdownMenuItem(value: u.id, child: Text(u.name)),
            ],
            onChanged: (v) => setState(() => _to = v),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _oncall,
            title: const Text(
                'Hors des heures de bureau, confier les alertes urgentes à la personne d’astreinte'),
            subtitle: Text(_oncall
                ? 'Elle est réveillée par une notification.'
                : 'La tâche attend le matin, sans réveiller personne.'),
            onChanged: (v) => setState(() {
              _oncall = v;
              _touched = true;
            }),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(widget.s == null ? 'Créer l’adresse' : 'Enregistrer')),
      ],
    );
  }
}

/// Sur la fiche d'une tâche née d'une alerte : l'outil, quand, combien de fois, et le rétablissement.
class AlertInfo extends StatelessWidget {
  const AlertInfo(this.a, {super.key, required this.done});
  final TaskAlert a;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final back = a.resolvedAt;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.primary.withValues(alpha: .25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(toolIcon(a.kind), size: 20, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
              child: Text('Alerte de « ${a.source} »',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          Tag(alertTools[a.kind] ?? 'Supervision'),
        ]),
        const SizedBox(height: 6),
        Text(
            [
              'Reçue le ${when(a.createdAt)}',
              if (a.count > 1)
                '${a.count} fois, la dernière le ${when(a.lastAt)}',
            ].join(' · '),
            style: small),
        if (back != null) ...[
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.check_circle_outline, size: 18, color: cs.ok),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  done
                      ? 'Rétabli le ${when(back)}.'
                      : 'Rétabli le ${when(back)} : vérifiez, puis terminez la tâche.',
                  style: TextStyle(color: cs.ok, fontWeight: FontWeight.w600)),
            ),
          ]),
        ],
      ]),
    );
  }
}
