import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// État global : connexion, données du serveur, rafraîchissement en temps réel.
class AppState extends ChangeNotifier {
  AppState(this._prefs) {
    serverUrl = _prefs.getString('server') ?? '';
    final token = _prefs.getString('token');
    if (serverUrl.isNotEmpty && token != null) _setApi(serverUrl, token);
  }

  final SharedPreferences _prefs;
  String serverUrl = '';
  Api? api;
  Boot? boot;
  bool loading = false;
  String? error;

  /// Incrémenté à chaque changement signalé par le serveur ; les écrans de tâche l'écoutent.
  final ValueNotifier<int> changes = ValueNotifier(0);
  int? lastChangedTask;

  /// Appelé une fois par connexion, quand les données sont chargées (notifications push).
  void Function(AppState)? onReady;
  /// Appelé avant la déconnexion, tant que le jeton est encore valable.
  Future<void> Function(Api)? beforeLogout;
  bool _readyFired = false;

  StreamSubscription<int?>? _events;
  Timer? _poll, _debounce;
  Future<void>? _refreshing;
  bool _again = false;

  bool get signedIn => api?.token != null;
  User get me => boot!.me;
  bool get isAdmin => boot?.me.isAdmin ?? false;

  static String normalize(String url) {
    var u = url.trim();
    if (u.isEmpty) return u;
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  void _setApi(String url, String? token) {
    api?.close();
    api = Api(url, token: token)..onUnauthorized = _expired;
  }

  Future<void> login(String url, String email, String password) async {
    serverUrl = normalize(url);
    _setApi(serverUrl, null);
    final token = await api!.login(email.trim(), password);
    await _prefs.setString('server', serverUrl);
    await _prefs.setString('token', token);
    await refresh();
  }

  void _expired() {
    if (!signedIn) return;
    _stop();
    _readyFired = false;
    api!.token = null;
    _prefs.remove('token');
    boot = null;
    error = 'Votre session a expiré. Reconnectez-vous.';
    notifyListeners();
  }

  Future<void> logout() async {
    if (api != null) await beforeLogout?.call(api!);
    _readyFired = false;
    try {
      await api?.post('/api/logout');
    } catch (_) {}
    _stop();
    api?.token = null;
    await _prefs.remove('token');
    boot = null;
    error = null;
    notifyListeners();
  }

  /// Recharge toutes les données. Plusieurs appels rapprochés n'en font qu'un.
  Future<void> refresh() {
    if (_refreshing != null) {
      _again = true;
      return _refreshing!;
    }
    _refreshing = () async {
      loading = boot == null;
      notifyListeners();
      try {
        do {
          _again = false;
          final j = await api!.get('/api/boot');
          boot = Boot.fromJson(Map<String, dynamic>.from(j as Map));
        } while (_again);
        error = null;
        if (!boot!.me.mustChange) {
          _listen();
          if (!_readyFired) {
            _readyFired = true;
            onReady?.call(this);
          }
        }
      } on ApiException catch (e) {
        if (e.status != 401) error = e.message;
      } finally {
        loading = false;
        _refreshing = null;
        notifyListeners();
      }
    }();
    return _refreshing!;
  }

  void _listen() {
    if (_events != null || _poll != null) return;
    if (kIsWeb) {
      // Le navigateur ne lit pas les flux via package:http : on interroge régulièrement.
      _poll = Timer.periodic(const Duration(seconds: 15), (_) => _changed(null));
    } else {
      _events = api!.events().listen(_changed);
    }
  }

  void _changed(int? taskId) {
    lastChangedTask = taskId;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!signedIn) return;
      refresh().catchError((_) {});
      changes.value++;
    });
  }

  void _stop() {
    _events?.cancel();
    _events = null;
    _poll?.cancel();
    _poll = null;
  }

  /// Exécute une action, puis recharge. Renvoie le message d'erreur s'il y en a un.
  Future<String?> act(Future<dynamic> Function(Api api) fn) async {
    lastError = null;
    lastResult = null;
    try {
      lastResult = await fn(api!);
      await refresh();
      changes.value++;
      return null;
    } on ApiException catch (e) {
      lastError = e;
      return e.message;
    }
  }

  /// La dernière erreur de [act], avec ses détails (par exemple l'avertissement « mot de passe »).
  ApiException? lastError;

  /// La dernière réponse de [act] (par exemple l'alerte « trop de tâches en cours »).
  dynamic lastResult;

  /// Les membres qui ont plus de tâches « En cours » que la limite, du plus chargé au moins chargé.
  List<(User, int)> get overLimit {
    final limit = boot!.wip;
    if (limit <= 0) return const [];
    final n = <int, int>{};
    for (final t in boot!.tasks) {
      if (t.status == 'doing') n[t.assigneeId] = (n[t.assigneeId] ?? 0) + 1;
    }
    final out = [for (final u in activeUsers) if ((n[u.id] ?? 0) > limit) (u, n[u.id]!)];
    return out..sort((a, b) => b.$2.compareTo(a.$2));
  }

  // ---------- Raccourcis de lecture ----------
  User user(int? id) => boot!.users.firstWhere((u) => u.id == id,
      orElse: () => User.fromJson({'id': 0, 'name': 'Système', 'email': '', 'role': 'member', 'active': 0}));
  List<User> get activeUsers => boot!.users.where((u) => u.active).toList();
  String? projectName(int? id) {
    for (final p in boot!.projects) {
      if (p.id == id) return p.name;
    }
    return null;
  }

  Task? task(int id) {
    for (final t in boot!.tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  bool canWork(Task t) =>
      isAdmin ||
      t.assigneeId == me.id ||
      t.creatorId == me.id ||
      boot!.help.any((h) => h.taskId == t.id && h.toId == me.id && h.status == 'accepted');

  String kind(Task t) {
    if (t.projectId != null) return projectName(t.projectId) ?? 'Projet';
    if (t.routineId == null) return '';
    return boot!.routines.where((r) => r.id == t.routineId).firstOrNull?.monthday != null ? 'Mensuelle' : 'Quotidienne';
  }

  // ---------- Filtres du tableau, gardés entre deux lancements ----------
  String get filterWho => _prefs.getString('f_who') ?? '';
  String get filterPrio => _prefs.getString('f_prio') ?? '';
  String get filterType => _prefs.getString('f_type') ?? '';
  String get filterLabel => _prefs.getString('f_label') ?? '';
  /// Sans [notify], seulement l'enregistrer : le tableau le fait en s'ouvrant, avant d'être construit.
  void setFilter(String key, String value, {bool notify = true}) {
    _prefs.setString('f_$key', value);
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _stop();
    api?.close();
    super.dispose();
  }
}
