import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Clé de zone : le choix fait devant l'avertissement « mot de passe » (voir [ApiException.secret]).
const secretChoice = #secrets;

/// Erreur renvoyée par le serveur, avec son message en français.
class ApiException implements Exception {
  ApiException(this.status, this.message, [this.secret]);
  final int status;
  final String message;

  /// Garde-fou : le texte ou le fichier semble contenir un mot de passe (kinds, preview, maskable).
  final Map? secret;
  @override
  String toString() => message;
}

/// Client de l'API « Tâches d'équipe ». L'authentification passe par un jeton
/// Bearer, renvoyé par /api/login.
class Api {
  /// [client] : un faux client HTTP pour les tests.
  Api(this.baseUrl, {this.token, http.Client? client}) : _http = client ?? http.Client();

  final String baseUrl;
  String? token;
  final http.Client _http;

  /// Appelé quand le serveur répond 401 (session expirée ou compte désactivé).
  void Function()? onUnauthorized;

  Map<String, String> get _headers => {
        'X-App': '1',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, String>? query}) async {
    final req = http.Request(method, _uri(path, query))..headers.addAll(_headers);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      // Réponse au garde-fou des mots de passe : « mask » ou « keep », pour cet envoi seulement.
      final choice = Zone.current[secretChoice] as String?;
      req.body = jsonEncode(choice != null && body is Map ? {...body, 'secrets': choice} : body);
    }
    late http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req)).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException(0, 'Connexion au serveur impossible. Vérifiez le réseau puis réessayez.');
    }
    return _decode(res, path);
  }

  dynamic _decode(http.Response res, String path) {
    dynamic j;
    try {
      j = res.body.isEmpty ? {} : jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      j = {};
    }
    if (res.statusCode == 401 && path != '/api/login') onUnauthorized?.call();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = j is Map && j['error'] is String ? j['error'] as String : 'Une erreur est survenue. Réessayez.';
      throw ApiException(res.statusCode, msg, j is Map && j['secret'] is Map ? j['secret'] as Map : null);
    }
    return j;
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body: body ?? {});
  Future<dynamic> patch(String path, Object body) => _send('PATCH', path, body: body);
  Future<dynamic> delete(String path, [Object? body]) => _send('DELETE', path, body: body);

  Future<String> login(String email, String password) async {
    final j = await post('/api/login', {'email': email, 'password': password});
    final t = j['token'];
    if (t is! String) {
      throw ApiException(0, 'Ce serveur est trop ancien : mettez-le à jour pour utiliser l’application.');
    }
    token = t;
    return t;
  }

  Future<void> upload(int taskId, String name, Uint8List bytes) async {
    final choice = Zone.current[secretChoice] as String?;
    final req = http.Request('POST', _uri('/api/tasks/$taskId/files', {'name': name, if (choice != null) 'secrets': choice}))
      ..headers.addAll(_headers)
      ..headers['Content-Type'] = 'application/octet-stream'
      ..bodyBytes = bytes;
    late http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req));
    } catch (_) {
      throw ApiException(0, 'Envoi du fichier impossible. Vérifiez le réseau puis réessayez.');
    }
    _decode(res, '');
  }

  Future<Uint8List> download(String fileId) => getBytes('/api/files/$fileId');

  Future<dynamic> getQuery(String path, Map<String, String> query) => _send('GET', path, query: query);

  Future<Uint8List> getBytes(String path, [Map<String, String>? query]) async {
    late http.Response res;
    try {
      res = await _http.get(_uri(path, query), headers: _headers);
    } catch (_) {
      throw ApiException(0, 'Téléchargement impossible. Vérifiez le réseau puis réessayez.');
    }
    if (res.statusCode != 200) _decode(res, '');
    return res.bodyBytes;
  }

  /// Flux temps réel (Server-Sent Events). Émet l'id de la tâche modifiée, ou null.
  /// Se reconnecte tout seul ; s'arrête quand on annule l'abonnement.
  Stream<int?> events() {
    late StreamController<int?> ctrl;
    var stopped = false;
    http.Client? client;

    Future<void> loop() async {
      while (!stopped) {
        client = http.Client();
        try {
          final req = http.Request('GET', _uri('/api/events'))..headers.addAll(_headers);
          final res = await client!.send(req);
          if (res.statusCode == 401) {
            onUnauthorized?.call();
            return;
          }
          if (res.statusCode == 200) {
            ctrl.add(null); // rattrapage après (re)connexion
            await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
              if (stopped) break;
              if (line.startsWith('data:')) {
                try {
                  final d = jsonDecode(line.substring(5).trim());
                  ctrl.add(d is Map && d['task'] is int ? d['task'] as int : null);
                } catch (_) {
                  ctrl.add(null);
                }
              }
            }
          }
        } catch (_) {
          // coupure réseau : on réessaie
        } finally {
          client?.close();
        }
        if (!stopped) await Future<void>.delayed(const Duration(seconds: 5));
      }
    }

    ctrl = StreamController<int?>(
      onListen: loop,
      onCancel: () {
        stopped = true;
        client?.close();
      },
    );
    return ctrl.stream;
  }

  void close() => _http.close();
}
