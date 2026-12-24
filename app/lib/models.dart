// Données renvoyées par l'API. SQLite renvoie les booléens sous forme d'entiers.

import 'dart:convert';

bool _b(dynamic v) => v == true || v == 1;
int _i(dynamic v) =>
    v is int ? v : (v is num ? v.round() : int.tryParse('$v') ?? 0);
int? _in(dynamic v) => v == null ? null : _i(v);
String _s(dynamic v) => v == null ? '' : '$v';
String? _sn(dynamic v) => v == null || v == '' ? null : '$v';
double? _dn(dynamic v) => v is num ? v.toDouble() : null;

/// Étiquettes : une liste, ou le texte JSON gardé tel quel par la base (["Réseau","ERP"]).
List<String> _labels(dynamic v) {
  if (v is String) {
    try {
      v = jsonDecode(v);
    } on FormatException {
      return const [];
    }
  }
  return v is List ? [for (final x in v) '$x'] : const [];
}

class User {
  User.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        email = _s(j['email']),
        role = _s(j['role']),
        active = _b(j['active']),
        mailOn = _b(j['mail_on']),
        mustChange = _b(j['must_change']),
        timerTaskId =
            j['timer'] is Map ? _in((j['timer'] as Map)['task_id']) : null,
        timerStart = j['timer'] is Map
            ? DateTime.tryParse(_s((j['timer'] as Map)['started_at']))
            : null;
  final int id;

  /// Chronomètre en cours (seulement pour soi).
  final int? timerTaskId;
  final DateTime? timerStart;
  final String name, email, role;
  final bool active, mailOn, mustChange;
  bool get isAdmin => role == 'admin';
  String get first => name.split(' ').first;
  String get initials => name
      .trim()
      .split(RegExp(r'\s+'))
      .take(2)
      .map((x) => x.isEmpty ? '' : x[0])
      .join()
      .toUpperCase();
}

class Project {
  Project.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        description = _s(j['description']),
        due = _sn(j['due']),
        creatorId = _i(j['creator_id']),
        archived = _b(j['archived']),
        total = _i(j['total']),
        done = _i(j['done']),
        progress = _i(j['progress']);
  final int id, creatorId, total, done, progress;
  final String name, description;
  final String? due;
  final bool archived;
}

class Routine {
  Routine.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        description = _s(j['description']),
        days = _s(j['days']),
        monthday = _in(j['monthday']),
        assigneeId = _i(j['assignee_id']),
        creatorId = _i(j['creator_id']),
        priority = _i(j['priority']),
        minutes = _i(j['minutes']);
  final int id, assigneeId, creatorId, priority, minutes;
  final String title, description, days;

  /// Répétée chaque mois ce jour-là (1 à 31) ; null pour une répétition à la semaine.
  final int? monthday;
}

/// Modèle de procédure (« Arrivée d’un employé ») : une tâche type et ses étapes.
class Template {
  Template.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        description = _s(j['description']),
        priority = _i(j['priority']).clamp(1, 4),
        minutes = _i(j['minutes']),
        creatorId = _in(j['creator_id']),
        steps = [for (final x in (j['steps'] as List? ?? const [])) '$x'];
  final int id, priority, minutes;
  final int? creatorId;
  final String title, description;
  final List<String> steps;
}

class Task {
  Task.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        description = _s(j['description']),
        projectId = _in(j['project_id']),
        routineId = _in(j['routine_id']),
        assetId = _in(j['asset_id']),
        assigneeId = _i(j['assignee_id']),
        creatorId = _i(j['creator_id']),
        priority = _i(j['priority']),
        status = _s(j['status']),
        progress = _i(j['progress']),
        minutes = _i(j['minutes']),
        due = _sn(j['due']),
        createdAt = _s(j['created_at']),
        doneAt = _sn(j['done_at']),
        solution = _s(j['solution']),
        comments = _i(j['comments']),
        files = _i(j['files']),
        help = _i(j['help']),
        steps = _i(j['steps']),
        stepsDone = _i(j['steps_done']),
        spentSeconds = _i(j['spent']),
        labels = _labels(j['labels']),
        waiting = _i(j['waiting']);
  final int id,
      assigneeId,
      creatorId,
      priority,
      progress,
      minutes,
      comments,
      files,
      help,
      steps,
      stepsDone,
      spentSeconds;
  final int? projectId, routineId;

  /// Étiquettes (Réseau, ERP…), pour regrouper et filtrer.
  final List<String> labels;

  /// Tâches attendues pas encore terminées (« bloquée par… »).
  final int waiting;

  /// Matériel du parc concerné par la tâche.
  final int? assetId;
  final String title, description, status, createdAt;
  final String? due, doneAt;

  /// Comment la tâche a été résolue, noté en la terminant (base de connaissances).
  final String solution;
  bool get isDone => status == 'done';

  /// Temps restant estimé, en minutes.
  int get left => (minutes * (100 - progress) / 100).round();
}

class HelpRequest {
  HelpRequest.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        taskId = _i(j['task_id']),
        fromId = _i(j['from_id']),
        toId = _i(j['to_id']),
        message = _s(j['message']),
        status = _s(j['status']),
        createdAt = _s(j['created_at']);
  final int id, taskId, fromId, toId;
  final String message, status, createdAt;
  bool get isLive => status == 'open' || status == 'accepted';
}

class Notif {
  Notif.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        taskId = _in(j['task_id']),
        text = _s(j['text']),
        read = _b(j['read']),
        createdAt = _s(j['created_at']);
  final int id;
  final int? taskId;
  final String text, createdAt;
  final bool read;
}

class Comment {
  Comment.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        userId = _i(j['user_id']),
        body = _s(j['body']),
        createdAt = _s(j['created_at']);
  final int id, userId;
  final String body, createdAt;
}

class Attachment {
  Attachment.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        userId = _i(j['user_id']),
        name = _s(j['name']),
        size = _i(j['size']),
        createdAt = _s(j['created_at']);
  final String id, name, createdAt;
  final int userId, size;
  bool get isImage =>
      RegExp(r'\.(png|jpe?g|gif|webp)$', caseSensitive: false).hasMatch(name);
}

class HistoryEntry {
  HistoryEntry.fromJson(Map<String, dynamic> j)
      : userId = _in(j['user_id']),
        text = _s(j['text']),
        createdAt = _s(j['created_at']);
  final int? userId;
  final String text, createdAt;
}

List<T> _list<T>(dynamic v, T Function(Map<String, dynamic>) f) => v is List
    ? v.map((e) => f(Map<String, dynamic>.from(e as Map))).toList()
    : <T>[];

class Boot {
  Boot.fromJson(Map<String, dynamic> j)
      : me = User.fromJson(Map<String, dynamic>.from(j['me'] as Map)),
        mail = _b(j['mail']),
        push = _b(j['push']),
        maxFile = _i(j['maxFile']),
        wip = _i(j['wip']),
        today = _s(j['today']),
        users = _list(j['users'], User.fromJson),
        projects = _list(j['projects'], Project.fromJson),
        routines = _list(j['routines'], Routine.fromJson),
        labels = _labels(j['labels']),
        templates = _list(j['templates'], Template.fromJson),
        tasks = _list(j['tasks'], Task.fromJson),
        help = _list(j['help'], HelpRequest.fromJson),
        notifs = _list(j['notifs'], Notif.fromJson),
        requests = _list(j['requests'], Demande.fromJson),
        guichetUrl = _s((j['guichet'] as Map?)?['url']),
        delais = _list((j['guichet'] as Map?)?['delais'], Delai.fromJson),
        alertTasks = {
          for (final a in j['alerts'] as List? ?? const [])
            if (a is Map) _i(a['task']): _b(a['resolved'])
        },
        oncall = j['oncall'] is Map
            ? OnCall.fromJson(Map<String, dynamic>.from(j['oncall'] as Map))
            : null,
        unread = _i(j['unread']);
  final User me;
  final bool mail, push;
  final int maxFile, unread;

  /// Tâches « En cours » par personne avant l'alerte (0 : pas de limite).
  final int wip;
  final String today;
  final List<User> users;
  final List<Project> projects;
  final List<Routine> routines;

  /// Étiquettes déjà utilisées, les plus courantes d'abord.
  final List<String> labels;

  /// Modèles de procédures : une tâche type et ses étapes.
  final List<Template> templates;
  final List<Task> tasks;
  final List<HelpRequest> help;
  final List<Notif> notifs;

  /// Demandes du guichet : à trier, en cours, et celles du dernier mois.
  final List<Demande> requests;
  final String guichetUrl;

  /// Délais de prise en charge et de résolution, de l'urgente à la basse.
  final List<Delai> delais;

  /// Demande du guichet à l'origine de chaque tâche.
  late final Map<int, Demande> requestByTask = {
    for (final d in requests)
      if (d.taskId != null && d.state == 'taken') d.taskId!: d
  };
  late final Set<int> requestTasks = requestByTask.keys.toSet();

  /// Tâches nées d'une alerte de la supervision : vrai si l'alerte s'est rétablie depuis.
  final Map<int, bool> alertTasks;

  /// La personne de garde maintenant, s'il y a une astreinte.
  final OnCall? oncall;
}

/// Astreinte : la personne de garde maintenant, jusqu'à quand, et si c'est l'heure du bureau.
class OnCall {
  OnCall.fromJson(Map<String, dynamic> j)
      : userId = _i(j['user_id']),
        until = _sn(j['until']),
        swap = j['swap'] != null,
        office = _b(j['office']);
  final int userId;
  final String? until;

  /// Vrai pendant un remplacement.
  final bool swap;
  final bool office;
}

/// Une semaine du tour de garde, avec les remplacements qui la touchent.
class Garde {
  Garde.fromJson(Map<String, dynamic> j)
      : from = _s(j['from']),
        to = _s(j['to']),
        userId = _i(j['user_id']),
        swaps = [for (final x in j['swaps'] as List? ?? const []) _i(x)];
  final String from, to;
  final int userId;
  final List<int> swaps;
}

/// Un remplacement : du premier au dernier jour compris, de relève en relève.
class Remplacement {
  Remplacement.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        userId = _i(j['user_id']),
        fromDay = _s(j['from_day']),
        toDay = _s(j['to_day']);
  final int id, userId;
  final String fromDay, toDay;
}

/// L'astreinte : heures de bureau, tour, personne de garde, prochaines semaines et remplacements.
class Astreinte {
  Astreinte.fromJson(Map<String, dynamic> j)
      : officeLabel = _s((j['office'] as Map?)?['label']),
        officeNow = _b((j['office'] as Map?)?['now']),
        users = [
          for (final x in (j['config'] as Map?)?['users'] as List? ?? const [])
            _i(x)
        ],
        day = _i((j['config'] as Map?)?['day'] ?? 1),
        time = _s((j['config'] as Map?)?['time'] ?? '08:00'),
        now = j['now'] is Map
            ? OnCall.fromJson(Map<String, dynamic>.from(j['now'] as Map))
            : null,
        weeks = _list(j['weeks'], Garde.fromJson),
        swaps = _list(j['swaps'], Remplacement.fromJson);
  final String officeLabel, time;
  final bool officeNow;
  final List<int> users;

  /// Jour de la relève : 0 = dimanche … 6 = samedi.
  final int day;
  final OnCall? now;
  final List<Garde> weeks;
  final List<Remplacement> swaps;
}

/// Délais d'une priorité, déjà mis en forme (« 1 h », « 1 j »).
class Delai {
  Delai.fromJson(Map<String, dynamic> j)
      : priority = _i(j['priority']),
        take = _s(j['take']),
        fix = _s(j['fix']);
  final int priority;
  final String take, fix;
}

/// Où en sont les délais d'une demande ouverte.
/// [take] et [fix] : pending (en cours), soon (bientôt dépassé), late (dépassé),
/// met (tenu), missed (fait, mais en retard).
class Sla {
  Sla.fromJson(Map<String, dynamic> j)
      : priority = _i(j['priority']),
        takeBy = _s(j['take_by']),
        fixBy = _s(j['fix_by']),
        take = _s(j['take']),
        fix = _s(j['fix']),
        late = _b(j['late']);
  final int priority;
  final String takeBy, fixBy, take, fix;
  final bool late;

  static bool open(String s) => s == 'pending' || s == 'soon' || s == 'late';

  /// Le délai qui compte maintenant : la prise en charge tant que personne
  /// n'a pris la demande, puis la résolution.
  bool get waitingTake => open(take);
  String get current => waitingTake ? take : fix;
  String get currentBy => waitingTake ? takeBy : fixBy;
}

/// Outils de supervision qui peuvent créer des tâches.
const alertTools = {
  'kuma': 'Uptime Kuma',
  'zabbix': 'Zabbix',
  'grafana': 'Grafana / Prometheus',
  'json': 'Autre outil',
  'email': 'E-mails (sauvegardes…)',
};

/// Une source de supervision : un outil, son adresse secrète et la personne qui reçoit ses tâches.
class AlertSource {
  AlertSource.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        kind = alertTools.containsKey(j['kind']) ? j['kind'] as String : 'json',
        assigneeId = _in(j['assignee_id']),
        active = _b(j['active']),
        lastAt = _sn(j['last_at']),
        lastText = _s(j['last_text']),
        url = _s(j['url']),
        email = _s(j['email']),
        open = _i(j['open']),
        total = _i(j['total']),
        oncall = j['oncall'] != false;
  final int id, open, total;
  final int? assigneeId;
  final String name, kind, lastText, url, email;
  final String? lastAt;
  final bool active;

  /// Hors des heures de bureau, ses alertes urgentes vont à la personne d'astreinte.
  final bool oncall;
  bool get byMail => kind == 'email';
  String get address => byMail ? email : url;
}

/// L'alerte à l'origine d'une tâche : sa source, combien de fois elle est arrivée, son rétablissement.
class TaskAlert {
  TaskAlert.fromJson(Map<String, dynamic> j)
      : source = _s(j['source']),
        kind = _s(j['kind']),
        count = _i(j['count']),
        createdAt = _s(j['created_at']),
        lastAt = _s(j['last_at']),
        resolvedAt = _sn(j['resolved_at']);
  final String source, kind, createdAt, lastAt;
  final int count;
  final String? resolvedAt;
}

/// Une solution de la base de connaissances : la tâche qu'elle a réglée.
class Solution {
  Solution.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        solution = _s(j['solution']),
        assigneeId = _i(j['assignee_id']),
        status = _s(j['status']),
        doneAt = _sn(j['done_at']),
        asset = j['asset'] is Map ? _s((j['asset'] as Map)['tag']) : '';
  final int id, assigneeId;
  final String title, solution, status, asset;
  final String? doneAt;
}

class TaskDetail {
  TaskDetail.fromJson(Map<String, dynamic> j)
      : task = Task.fromJson(Map<String, dynamic>.from(j['task'] as Map)),
        canOwn = _b((j['can'] as Map)['own']),
        canWork = _b((j['can'] as Map)['work']),
        canHelp = _b((j['can'] as Map)['help']),
        comments = _list(j['comments'], Comment.fromJson),
        files = _list(j['files'], Attachment.fromJson),
        help = _list(j['help'], HelpRequest.fromJson),
        history = _list(j['history'], HistoryEntry.fromJson),
        steps = _list(j['steps'], TaskStep.fromJson),
        waitsFor = _list(j['waits_for'], DepTask.fromJson),
        blocks = _list(j['blocks'], DepTask.fromJson),
        times = _list(j['times'], TimeEntry.fromJson),
        request = j['request'] is Map
            ? Demande.fromJson(Map<String, dynamic>.from(j['request'] as Map))
            : null,
        asset = j['asset'] is Map
            ? Asset.fromJson(Map<String, dynamic>.from(j['asset'] as Map))
            : null,
        similar = _list(j['similar'], Solution.fromJson),
        alert = j['alert'] is Map
            ? TaskAlert.fromJson(Map<String, dynamic>.from(j['alert'] as Map))
            : null,
        spentSeconds = _i(j['spent']);
  final Task task;

  /// Solutions déjà trouvées pour un problème proche (tâche en cours seulement).
  final List<Solution> similar;

  /// Alerte de la supervision à l'origine de la tâche.
  final TaskAlert? alert;
  final Demande? request;
  final Asset? asset;
  final List<TaskStep> steps;

  /// Les tâches que celle-ci attend, et celles qui l'attendent.
  final List<DepTask> waitsFor, blocks;
  final List<TimeEntry> times;
  final int spentSeconds;
  final bool canOwn, canWork, canHelp;
  final List<Comment> comments;
  final List<Attachment> files;
  final List<HelpRequest> help;
  final List<HistoryEntry> history;
}

// ---------- Parc informatique ----------
const assetKinds = {
  'poste': 'Poste fixe',
  'portable': 'Portable',
  'ecran': 'Écran',
  'imprimante': 'Imprimante',
  'caisse': 'Caisse',
  'reseau': 'Réseau',
  'onduleur': 'Onduleur',
  'serveur': 'Serveur',
  'telephone': 'Téléphone',
  'autre': 'Autre',
};
const assetStates = {
  'service': 'En service',
  'stock': 'En stock',
  'reparation': 'En réparation',
  'retire': 'Retiré',
};

/// Un équipement du parc : poste, imprimante, caisse, switch…
class Asset {
  Asset.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        tag = _s(j['tag']),
        kind =
            assetKinds.containsKey(j['kind']) ? j['kind'] as String : 'autre',
        model = _s(j['model']),
        serial = _s(j['serial']),
        holder = _s(j['holder']),
        site = _s(j['site']),
        status = assetStates.containsKey(j['status'])
            ? j['status'] as String
            : 'service',
        bought = _sn(j['bought']),
        warranty = _sn(j['warranty']),
        notes = _s(j['notes']),
        tasks = _i(j['tasks']),
        open = _i(j['open']);
  final int id, tasks, open;
  final String tag, kind, model, serial, holder, site, status, notes;
  final String? bought, warranty;

  String get label => model.isEmpty ? tag : '$tag · $model';
  bool get retired => status == 'retire';

  /// Jours avant la fin de garantie (négatif : finie) ; null sans date.
  int? warrantyDays([DateTime? now]) {
    if (warranty == null) return null;
    final n = now ?? DateTime.now();
    return DateTime.parse(warranty!)
        .difference(DateTime(n.year, n.month, n.day))
        .inDays;
  }

  /// À surveiller : garantie finie ou qui finit dans les 30 jours (sauf matériel retiré).
  bool get warrantyWatch {
    final d = warrantyDays();
    return d != null && d <= 30 && !retired;
  }

  /// Texte de recherche : numéro, modèle, utilisateur, lieu, n° de série, type.
  String get haystack =>
      '$tag $model $holder $site $serial ${assetKinds[kind]} ${assetStates[status]}'
          .toLowerCase();
}

/// Fiche d'un matériel : ses interventions (tâches rattachées).
class AssetDetail {
  AssetDetail.fromJson(Map<String, dynamic> j)
      : asset = Asset.fromJson(Map<String, dynamic>.from(j['asset'] as Map)),
        tasks = _list(j['tasks'], AssetTask.fromJson);
  final Asset asset;
  final List<AssetTask> tasks;
}

class AssetTask {
  AssetTask.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        status = _s(j['status']),
        priority = _i(j['priority']),
        assigneeId = _i(j['assignee_id']),
        createdAt = _s(j['created_at']),
        doneAt = _sn(j['done_at']);
  final int id, priority, assigneeId;
  final String title, status, createdAt;
  final String? doneAt;
}

class TaskStep {
  TaskStep.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        done = _b(j['done']);
  final int id;
  final String title;
  final bool done;
}

class TimeEntry {
  TimeEntry.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        userId = _i(j['user_id']),
        startedAt = _s(j['started_at']),
        endedAt = _sn(j['ended_at']),
        seconds = _i(j['seconds']);
  final int id, userId, seconds;
  final String startedAt;
  final String? endedAt;
  bool get running => endedAt == null;
}

class ReportLine {
  ReportLine.fromJson(Map<String, dynamic> j)
      : id = _in(j['id']),
        name = _s(j['name']),
        done = _i(j['done']),
        runDone = _i(j['run_done']),
        buildDone = _i(j['build_done']),
        planned = _i(j['planned']),
        spent = _i(j['spent']),
        runSpent = _i(j['run_spent']),
        buildSpent = _i(j['build_spent']),
        late = _i(j['late']),
        rated = _i(j['rated']),
        buildShare = _in(j['build_share']),
        satisfaction = _dn(j['satisfaction']);
  final int? id;

  /// Part du temps passé sur les projets, en % (null sans temps saisi).
  final int? buildShare;
  final String name;
  final int done,
      runDone,
      buildDone,
      planned,
      spent,
      runSpent,
      buildSpent,
      late,
      rated;
  final double? satisfaction;
}

class ReportTask {
  ReportTask.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        build = j['kind'] == 'build',
        project = _sn(j['project']),
        assigneeId = _i(j['assignee_id']),
        status = _s(j['status']),
        doneAt = _sn(j['done_at']),
        planned = _i(j['planned']),
        spent = _i(j['spent']),
        late = _b(j['late']);
  final int id, assigneeId, planned, spent;
  final String title, status;
  final String? project, doneAt;
  final bool build, late;
}

class Report {
  Report.fromJson(Map<String, dynamic> j)
      : from = _s(j['from']),
        to = _s(j['to']),
        totals = ReportLine.fromJson({
          'name': 'Total',
          ...Map<String, dynamic>.from(j['totals'] as Map)
        }),
        members = _list(j['members'], ReportLine.fromJson),
        tasks = _list(j['tasks'], ReportTask.fromJson),
        buildTarget = _i(j['build_target']),
        guichet = j['guichet'] is Map
            ? GuichetStats.fromJson(
                Map<String, dynamic>.from(j['guichet'] as Map))
            : null;
  final String from, to;
  final ReportLine totals;

  /// Objectif : au moins ce % du temps sur les projets (0 : pas d'objectif).
  final int buildTarget;
  final GuichetStats? guichet;
  final List<ReportLine> members;
  final List<ReportTask> tasks;
}

// ---------- Guichet ----------

class DemandeFile {
  DemandeFile.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        name = _s(j['name']),
        size = _i(j['size']);
  final String id, name;
  final int size;
  bool get isImage =>
      RegExp(r'\.(png|jpe?g|gif|webp)$', caseSensitive: false).hasMatch(name);
}

/// Avis du demandeur une fois sa demande réglée.
class Avis {
  Avis.fromJson(Map<String, dynamic> j)
      : solved = _b(j['solved']),
        rating = _i(j['rating']).clamp(1, 5),
        comment = _s(j['comment']),
        assigneeId = _in(j['assignee_id']),
        createdAt = _s(j['created_at']);
  final bool solved;
  final int rating;
  final String comment, createdAt;
  final int? assigneeId;
}

/// Demande d'un collègue, arrivée par le guichet.
class Demande {
  Demande.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        email = _s(j['email']),
        place = _s(j['place']),
        category = _s(j['category']),
        categoryLabel = _s(j['category_label']),
        title = _s(j['title']),
        details = _s(j['details']),
        urgency = _i(j['urgency']).clamp(1, 4),
        state = _s(j['state']),
        taskId = _in(j['task_id']),
        assigneeId = _in(j['assignee_id']),
        taskStatus = _sn(j['task_status']),
        plannedAt = _sn(j['planned_at']),
        note = _s(j['note']),
        solved = j['solved'] == null ? null : _b(j['solved']),
        reopened = _i(j['reopened']),
        createdAt = _s(j['created_at']),
        updatedAt = _s(j['updated_at']),
        defaultMinutes = _i(j['default_minutes']),
        ahead = _in(j['ahead']),
        eta = _sn(j['eta']),
        manual = _b(j['manual']),
        waiting = _in(j['waiting']),
        files = _list(j['files'], DemandeFile.fromJson),
        feedback = _list(j['feedback'], Avis.fromJson),
        sla = j['sla'] is Map
            ? Sla.fromJson(Map<String, dynamic>.from(j['sla'] as Map))
            : null;
  final int id, urgency, reopened, defaultMinutes;
  final int? taskId, assigneeId, ahead, waiting;
  final String name,
      email,
      place,
      category,
      categoryLabel,
      title,
      details,
      state,
      note,
      createdAt,
      updatedAt;
  final String? taskStatus, plannedAt, eta;
  final bool? solved;
  final bool manual;
  final List<DemandeFile> files;
  final List<Avis> feedback;
  final Sla? sla;

  bool get toTriage => state == 'new';

  /// Prise en charge et pas encore réglée.
  bool get inQueue =>
      state == 'taken' && taskStatus != null && taskStatus != 'done';

  /// Réglée, en attente de la confirmation du demandeur.
  bool get awaitingReview =>
      state == 'taken' && taskStatus == 'done' && solved == null;
  Avis? get lastAvis => feedback.isEmpty ? null : feedback.last;

  /// L'heure prévue dans la file tombe après le délai de résolution.
  bool get atRisk {
    final s = sla, e = eta == null ? null : DateTime.tryParse(eta!);
    final by = s == null ? null : DateTime.tryParse(s.fixBy);
    return s != null &&
        e != null &&
        by != null &&
        (s.fix == 'pending' || s.fix == 'soon') &&
        e.isAfter(by);
  }
}

class AvisComment {
  AvisComment.fromJson(Map<String, dynamic> j)
      : rating = _i(j['rating']).clamp(1, 5),
        solved = _b(j['solved']),
        comment = _s(j['comment']),
        assigneeId = _in(j['assignee_id']),
        createdAt = _s(j['created_at']),
        name = _s(j['name']);
  final int rating;
  final bool solved;
  final String comment, createdAt, name;
  final int? assigneeId;
}

class GuichetStats {
  GuichetStats.fromJson(Map<String, dynamic> j)
      : received = _i(j['received']),
        resolved = _i(j['resolved']),
        rated = _i(j['rated']),
        unsolved = _i(j['unsolved']),
        satisfaction = _dn(j['satisfaction']),
        comments = _list(j['comments'], AvisComment.fromJson),
        taken = _i((j['sla'] as Map?)?['taken']),
        takenOk = _i((j['sla'] as Map?)?['taken_ok']),
        resolvedSla = _i((j['sla'] as Map?)?['resolved']),
        resolvedOk = _i((j['sla'] as Map?)?['resolved_ok']);
  final int received, resolved, rated, unsolved;

  /// Demandes prises en charge / réglées sur la période, et combien à temps.
  final int taken, takenOk, resolvedSla, resolvedOk;
  final double? satisfaction;
  final List<AvisComment> comments;
}

// ---------- Point du matin ----------

class PointTask {
  PointTask.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        status = _s(j['status']),
        priority = _i(j['priority']),
        due = _sn(j['due']),
        progress = _i(j['progress']),
        project = _sn(j['project']);
  final int id, priority, progress;
  final String title, status;
  final String? due, project;
}

/// Une demande d'aide encore ouverte : ce qui bloque la personne qui l'a faite.
class PointHelp {
  PointHelp.fromJson(Map<String, dynamic> j)
      : taskId = _i(j['task_id']),
        title = _s(j['title']),
        toName = _s(j['to_name']),
        accepted = _s(j['status']) == 'accepted';
  final int taskId;
  final String title, toName;
  final bool accepted;
}

class PointMember {
  PointMember.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        spent = _i(j['spent']),
        done = _list(j['done'], PointTask.fromJson),
        today = _list(j['today'], PointTask.fromJson),
        blocked = _list(j['blocked'], PointTask.fromJson),
        help = _list(j['help'], PointHelp.fromJson);
  final int id, spent;
  final String name;
  final List<PointTask> done, today, blocked;
  final List<PointHelp> help;
}

/// Résumé du point du matin : depuis le dernier jour de bureau ([since]), aujourd'hui, ce qui bloque.
class Point {
  Point.fromJson(Map<String, dynamic> j)
      : date = _s(j['date']),
        since = _s(j['since']),
        triage = _i(j['triage']),
        members = _list(j['members'], PointMember.fromJson);
  final String date, since;
  final int triage;
  final List<PointMember> members;
}

/// Une tâche attendue, ou qui attend (« bloquée par… »).
class DepTask {
  DepTask.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        status = _s(j['status']),
        assigneeId = _i(j['assignee_id']);
  final int id, assigneeId;
  final String title, status;
  bool get isDone => status == 'done';
}
