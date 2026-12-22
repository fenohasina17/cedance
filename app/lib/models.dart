// Données renvoyées par l'API. SQLite renvoie les booléens sous forme d'entiers.

bool _b(dynamic v) => v == true || v == 1;
int _i(dynamic v) => v is int ? v : (v is num ? v.round() : int.tryParse('$v') ?? 0);
int? _in(dynamic v) => v == null ? null : _i(v);
String _s(dynamic v) => v == null ? '' : '$v';
String? _sn(dynamic v) => v == null || v == '' ? null : '$v';

class User {
  User.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        name = _s(j['name']),
        email = _s(j['email']),
        role = _s(j['role']),
        active = _b(j['active']),
        mailOn = _b(j['mail_on']),
        mustChange = _b(j['must_change']),
        timerTaskId = j['timer'] is Map ? _in((j['timer'] as Map)['task_id']) : null,
        timerStart = j['timer'] is Map ? DateTime.tryParse(_s((j['timer'] as Map)['started_at'])) : null;
  final int id;
  /// Chronomètre en cours (seulement pour soi).
  final int? timerTaskId;
  final DateTime? timerStart;
  final String name, email, role;
  final bool active, mailOn, mustChange;
  bool get isAdmin => role == 'admin';
  String get first => name.split(' ').first;
  String get initials =>
      name.trim().split(RegExp(r'\s+')).take(2).map((x) => x.isEmpty ? '' : x[0]).join().toUpperCase();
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
        assigneeId = _i(j['assignee_id']),
        creatorId = _i(j['creator_id']),
        priority = _i(j['priority']),
        minutes = _i(j['minutes']);
  final int id, assigneeId, creatorId, priority, minutes;
  final String title, description, days;
}

class Task {
  Task.fromJson(Map<String, dynamic> j)
      : id = _i(j['id']),
        title = _s(j['title']),
        description = _s(j['description']),
        projectId = _in(j['project_id']),
        routineId = _in(j['routine_id']),
        assigneeId = _i(j['assignee_id']),
        creatorId = _i(j['creator_id']),
        priority = _i(j['priority']),
        status = _s(j['status']),
        progress = _i(j['progress']),
        minutes = _i(j['minutes']),
        due = _sn(j['due']),
        createdAt = _s(j['created_at']),
        doneAt = _sn(j['done_at']),
        comments = _i(j['comments']),
        files = _i(j['files']),
        help = _i(j['help']),
        steps = _i(j['steps']),
        stepsDone = _i(j['steps_done']),
        spentSeconds = _i(j['spent']);
  final int id, assigneeId, creatorId, priority, progress, minutes, comments, files, help, steps, stepsDone, spentSeconds;
  final int? projectId, routineId;
  final String title, description, status, createdAt;
  final String? due, doneAt;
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
  bool get isImage => RegExp(r'\.(png|jpe?g|gif|webp)$', caseSensitive: false).hasMatch(name);
}

class HistoryEntry {
  HistoryEntry.fromJson(Map<String, dynamic> j)
      : userId = _in(j['user_id']),
        text = _s(j['text']),
        createdAt = _s(j['created_at']);
  final int? userId;
  final String text, createdAt;
}

List<T> _list<T>(dynamic v, T Function(Map<String, dynamic>) f) =>
    v is List ? v.map((e) => f(Map<String, dynamic>.from(e as Map))).toList() : <T>[];

class Boot {
  Boot.fromJson(Map<String, dynamic> j)
      : me = User.fromJson(Map<String, dynamic>.from(j['me'] as Map)),
        mail = _b(j['mail']),
        push = _b(j['push']),
        maxFile = _i(j['maxFile']),
        today = _s(j['today']),
        users = _list(j['users'], User.fromJson),
        projects = _list(j['projects'], Project.fromJson),
        routines = _list(j['routines'], Routine.fromJson),
        tasks = _list(j['tasks'], Task.fromJson),
        help = _list(j['help'], HelpRequest.fromJson),
        notifs = _list(j['notifs'], Notif.fromJson),
        unread = _i(j['unread']);
  final User me;
  final bool mail, push;
  final int maxFile, unread;
  final String today;
  final List<User> users;
  final List<Project> projects;
  final List<Routine> routines;
  final List<Task> tasks;
  final List<HelpRequest> help;
  final List<Notif> notifs;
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
        times = _list(j['times'], TimeEntry.fromJson),
        spentSeconds = _i(j['spent']);
  final Task task;
  final List<TaskStep> steps;
  final List<TimeEntry> times;
  final int spentSeconds;
  final bool canOwn, canWork, canHelp;
  final List<Comment> comments;
  final List<Attachment> files;
  final List<HelpRequest> help;
  final List<HistoryEntry> history;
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
        late = _i(j['late']);
  final int? id;
  final String name;
  final int done, runDone, buildDone, planned, spent, runSpent, buildSpent, late;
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
        totals = ReportLine.fromJson({'name': 'Total', ...Map<String, dynamic>.from(j['totals'] as Map)}),
        members = _list(j['members'], ReportLine.fromJson),
        tasks = _list(j['tasks'], ReportTask.fromJson);
  final String from, to;
  final ReportLine totals;
  final List<ReportLine> members;
  final List<ReportTask> tasks;
}
