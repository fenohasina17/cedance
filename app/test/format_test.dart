import 'package:cadence/format.dart';
import 'package:cadence/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  test('durées', () {
    expect(dur(0), '');
    expect(dur(45), '45 min');
    expect(dur(60), '1 h');
    expect(dur(95), '1 h 35');
  });

  test('échéances', () {
    expect(dueText(null, '2026-12-22'), isNull);
    expect(dueText('2026-12-22', '2026-12-22')!.$1, 'Aujourd’hui');
    expect(dueText('2026-12-23', '2026-12-22')!.$1, 'Demain');
    final late = dueText('2026-12-19', '2026-12-22')!;
    expect(late.$1, 'En retard de 3 j');
    expect(late.$2, isTrue);
    expect(dueText('2026-12-19', '2026-12-22', done: true)!.$2, isFalse);
  });

  test('lecture d’une tâche SQLite (booléens en entiers, champs nuls)', () {
    final t = Task.fromJson({
      'id': 3, 'title': 'Sauvegarde', 'description': '', 'project_id': null, 'routine_id': 1,
      'assignee_id': 2, 'creator_id': 1, 'priority': 4, 'status': 'doing', 'progress': 50,
      'minutes': 120, 'due': '2026-12-22', 'created_at': '2026-12-22T05:00:00.000Z', 'done_at': null,
      'comments': 2, 'files': 0, 'help': 1,
    });
    expect(t.left, 60);
    expect(t.isDone, isFalse);
    expect(t.projectId, isNull);
    final u = User.fromJson({'id': 1, 'name': 'Jean Rakoto', 'email': 'j@t.mg', 'role': 'admin', 'active': 1});
    expect(u.isAdmin, isTrue);
    expect(u.initials, 'JR');
  });
}
