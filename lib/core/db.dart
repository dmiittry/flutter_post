import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'format.dart';
import 'models.dart';

/// Пункт очереди отправки на сайт.
class OutboxItem {
  /// ПЛ этой записи: один, а у отправки в город пачкой — все её ПЛ.
  List<String> get registryRefs =>
      op == 'registry_send_city' ? [for (final u in (body['uuids'] as List? ?? const [])) '$u'] : [ref];

  OutboxItem(this.seq, this.op, this.ref, this.body, this.status, this.error, this.tries, this.createdAt);

  final int seq;

  /// registry_create — новый ПЛ; registry_patch — изменение ПЛ (приём, правка); registry_delete — удаление;
  /// registry_send_city — отправка в город пачкой; ref_create / ref_patch — водитель, ТС или подрядчик.
  final String op;

  /// Ключ записи реестра (uuid).
  final String ref;
  final Map<String, dynamic> body;
  final String status;
  final String? error;
  final int tries;
  final DateTime createdAt;

  bool get failed => status == 'error';
}

/// Локальная база программы (SQLite): справочники и реестр с сайта, очередь отправки.
/// Всё, что делает диспетчер, сначала пишется сюда — программа работает и без интернета.
class LocalDb {
  LocalDb._(this.db);

  final Database db;

  /// Растёт при каждом изменении реестра в базе: программа перечитывает реестр, только если он менялся.
  int registryVersion = 0;

  static LocalDb open(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA synchronous=FULL');
    final local = LocalDb._(db);
    local._migrate();
    return local;
  }

  static LocalDb memory() {
    final local = LocalDb._(sqlite3.openInMemory());
    local._migrate();
    return local;
  }

  void close() => db.close();

  void _migrate() {
    final version = db.select('PRAGMA user_version').first.values.first as int;
    if (version < 1) {
      db.execute('''
        CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE refs (
          kind TEXT NOT NULL, id INTEGER NOT NULL, name TEXT NOT NULL, search TEXT NOT NULL, data TEXT NOT NULL,
          PRIMARY KEY (kind, id));
        CREATE INDEX refs_name ON refs(kind, name);
        CREATE TABLE registry (
          uuid TEXT PRIMARY KEY, id INTEGER UNIQUE, number TEXT NOT NULL, car_id INTEGER, issued TEXT,
          pending INTEGER NOT NULL DEFAULT 0, error TEXT, data TEXT NOT NULL);
        CREATE INDEX registry_number ON registry(number);
        CREATE INDEX registry_car ON registry(car_id);
        CREATE INDEX registry_issued ON registry(issued);
        CREATE TABLE outbox (
          seq INTEGER PRIMARY KEY AUTOINCREMENT, op TEXT NOT NULL, ref TEXT NOT NULL, body TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'pending', error TEXT, tries INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL);
        PRAGMA user_version = 1;
      ''');
    }
    if (version < 2) {
      // Месячные ПЛ легковых и спецтехники и их водители/машинисты: только на этом ПК, с сайтом не сверяются.
      db.execute('''
        CREATE TABLE local_people (id INTEGER PRIMARY KEY AUTOINCREMENT, data TEXT NOT NULL);
        CREATE TABLE local_waybills (id INTEGER PRIMARY KEY AUTOINCREMENT, data TEXT NOT NULL);
        PRAGMA user_version = 2;
      ''');
    }
  }

  T transaction<T>(T Function() body) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final r = body();
      db.execute('COMMIT');
      return r;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ------------------------------------------------------------ настройки

  String? getString(String key) {
    final rs = db.select('SELECT value FROM kv WHERE key = ?', [key]);
    return rs.isEmpty ? null : rs.first['value'] as String?;
  }

  void setString(String key, String? value) {
    if (value == null) {
      db.execute('DELETE FROM kv WHERE key = ?', [key]);
    } else {
      db.execute('INSERT INTO kv(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
          [key, value]);
    }
  }

  Object? getJson(String key) {
    final s = getString(key);
    if (s == null) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  void setJson(String key, Object? value) => setString(key, value == null ? null : jsonEncode(value));

  // ------------------------------------------------------------ справочники сайта

  /// Заменить справочник целиком (пришёл с сайта).
  void replaceRefs(RefKind kind, List<Map<String, dynamic>> rows) {
    db.execute('DELETE FROM refs WHERE kind = ?', [kind.name]);
    final st = db.prepare('INSERT OR REPLACE INTO refs(kind, id, name, search, data) VALUES(?, ?, ?, ?, ?)');
    try {
      for (final j in rows) {
        st.execute([kind.name, j['id'], kind.nameOf(j), kind.searchOf(j), jsonEncode(j)]);
      }
    } finally {
      st.close();
    }
  }

  /// Одна запись справочника (после создания или правки на сайте).
  void putRef(RefKind kind, Map<String, dynamic> j) {
    db.execute('INSERT OR REPLACE INTO refs(kind, id, name, search, data) VALUES(?, ?, ?, ?, ?)',
        [kind.name, j['id'], kind.nameOf(j), kind.searchOf(j), jsonEncode(j)]);
  }

  Map<String, dynamic>? ref(RefKind kind, int id) {
    final rs = db.select('SELECT data FROM refs WHERE kind = ? AND id = ?', [kind.name, id]);
    return rs.isEmpty ? null : Map<String, dynamic>.from(jsonDecode(rs.first['data'] as String) as Map);
  }

  void deleteRef(RefKind kind, int id) => db.execute('DELETE FROM refs WHERE kind = ? AND id = ?', [kind.name, id]);

  /// Записи справочника, изменённые или созданные на этом ПК без связи (ещё не на сайте).
  List<Map<String, dynamic>> pendingRefs(RefKind kind) => [
        for (final r in db.select("SELECT data FROM refs WHERE kind = ? AND data LIKE '%\"_pending\":true%'", [kind.name]))
          Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map)
      ];

  /// Новый временный id для записи справочника, созданной без связи (отрицательный, не совпадёт с сайтом).
  int nextTempId() {
    final next = (int.tryParse(getString('temp_id') ?? '') ?? 0) - 1;
    setString('temp_id', '$next');
    return next;
  }

  /// Запись справочника создана на сайте: временный id заменить настоящим везде — в очереди,
  /// справочниках и копии реестра.
  void remapTempId(String kind, int temp, int id) {
    Object? fix(Object? v) => switch (v) {
          int x when x == temp => id,
          List l => [for (final x in l) fix(x)],
          Map m => {for (final e in m.entries) e.key: fix(e.value)},
          _ => v,
        };
    for (final r in db.select('SELECT seq, ref, body FROM outbox')) {
      final body = jsonDecode(r['body'] as String);
      final fixed = fix(body);
      final ref = r['ref'] == '$kind:$temp' ? '$kind:$id' : r['ref'] as String;
      if (jsonEncode(fixed) != r['body'] || ref != r['ref']) {
        db.execute('UPDATE outbox SET body = ?, ref = ? WHERE seq = ?', [jsonEncode(fixed), ref, r['seq']]);
      }
    }
    for (final r in db.select('SELECT kind, id, data FROM refs WHERE data LIKE ?', ['%$temp%'])) {
      final fixed = fix(jsonDecode(r['data'] as String)) as Map;
      db.execute('UPDATE refs SET data = ? WHERE kind = ? AND id = ?', [jsonEncode(fixed), r['kind'], r['id']]);
    }
    // Маршруты (кнопки «Путевого листа») хранят id пунктов и груза — тоже заменить.
    final routes = getJson('routes');
    if (routes != null && jsonEncode(fix(routes)) != jsonEncode(routes)) setJson('routes', fix(routes));
    for (final r in db.select('SELECT uuid, data FROM registry WHERE data LIKE ?', ['%$temp%'])) {
      final data = Map<String, dynamic>.from(fix(jsonDecode(r['data'] as String)) as Map);
      registryVersion++;
      db.execute('UPDATE registry SET data = ?, car_id = ? WHERE uuid = ?', [jsonEncode(data), data['number'], r['uuid']]);
    }
  }

  List<Map<String, dynamic>> refs(RefKind kind) => [
        for (final r in db.select('SELECT data FROM refs WHERE kind = ? ORDER BY name COLLATE NOCASE, id', [kind.name]))
          Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map)
      ];

  int countRefs(RefKind kind) => db.select('SELECT COUNT(*) c FROM refs WHERE kind = ?', [kind.name]).first['c'] as int;

  // ------------------------------------------------------------ реестр ПЛ

  RegistryEntry _entry(Row r) => RegistryEntry(
        r['uuid'] as String,
        Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
        pending: (r['pending'] as int) == 1,
        error: r['error'] as String?,
      );

  List<RegistryEntry> registry() => [
        for (final r in db.select('SELECT * FROM registry ORDER BY COALESCE(issued, \'9999\') DESC, id DESC'))
          _entry(r)
      ];

  /// Реестр как есть в базе (без разбора JSON) — программа разбирает только изменившиеся ПЛ.
  ResultSet registryRows() =>
      db.select('SELECT uuid, pending, error, data FROM registry ORDER BY COALESCE(issued, \'9999\') DESC, id DESC');

  int countRegistry() => db.select('SELECT COUNT(*) c FROM registry').first['c'] as int;

  RegistryEntry? registryByUuid(String uuid) {
    final rs = db.select('SELECT * FROM registry WHERE uuid = ?', [uuid]);
    return rs.isEmpty ? null : _entry(rs.first);
  }

  RegistryEntry? registryById(int id) {
    final rs = db.select('SELECT * FROM registry WHERE id = ?', [id]);
    return rs.isEmpty ? null : _entry(rs.first);
  }

  /// id всех ПЛ копии, уже записанных на сайте.
  Set<int> registryIds() => {for (final r in db.select('SELECT id FROM registry WHERE id IS NOT NULL')) r['id'] as int};

  List<String> registryNumbers() => [for (final r in db.select('SELECT number FROM registry')) r['number'] as String];

  /// Записать ПЛ этого ПК (новый или изменённый, ещё не отправленный).
  void putLocalRegistry(String uuid, Map<String, dynamic> data, {bool pending = true, String? error}) {
    registryVersion++;
    db.execute(
        'INSERT INTO registry(uuid, id, number, car_id, issued, pending, error, data) VALUES(?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(uuid) DO UPDATE SET id = excluded.id, number = excluded.number, car_id = excluded.car_id, '
        'issued = excluded.issued, pending = excluded.pending, error = excluded.error, data = excluded.data',
        [
          uuid,
          data['id'],
          '${data['numberPL'] ?? ''}'.trim(),
          data['number'],
          _issued(data),
          pending ? 1 : 0,
          error,
          jsonEncode(data),
        ]);
  }

  /// ПЛ с сайта. Запись этого ПК с неотправленными изменениями не перезаписывается — только узнаёт свой id.
  /// Возвращает uuid записи.
  String putServerRegistry(Map<String, dynamic> j) {
    final id = j['id'] as int;
    final clientUuid = j['client_uuid'] as String?;
    var rs = db.select('SELECT uuid, pending, data FROM registry WHERE id = ?', [id]);
    if (rs.isEmpty && clientUuid != null) {
      rs = db.select('SELECT uuid, pending, data FROM registry WHERE uuid = ?', [clientUuid]);
    }
    final uuid = rs.isNotEmpty ? rs.first['uuid'] as String : (clientUuid ?? 'id:$id');
    if (rs.isNotEmpty && (rs.first['pending'] as int) == 0 && rs.first['data'] == jsonEncode(j)) {
      return uuid; // ничего не изменилось — не трогать базу и экран
    }
    if (rs.isNotEmpty && (rs.first['pending'] as int) == 1) {
      final local = Map<String, dynamic>.from(jsonDecode(rs.first['data'] as String) as Map);
      if (local['id'] == null) {
        local['id'] = id;
        registryVersion++;
        db.execute('UPDATE registry SET id = ?, data = ? WHERE uuid = ?', [id, jsonEncode(local), uuid]);
      }
      return uuid;
    }
    putLocalRegistry(uuid, j, pending: false);
    return uuid;
  }

  void setRegistryState(String uuid, {required bool pending, String? error}) {
    registryVersion++;
    db.execute('UPDATE registry SET pending = ?, error = ? WHERE uuid = ?', [pending ? 1 : 0, error, uuid]);
  }

  void deleteRegistry(String uuid) {
    registryVersion++;
    db.execute('DELETE FROM registry WHERE uuid = ?', [uuid]);
  }

  /// Убрать ПЛ, которых больше нет на сайте (после полной загрузки). Свои неотправленные остаются.
  int dropRegistryExcept(Set<int> serverIds) {
    final gone = <String>[];
    for (final r in db.select('SELECT uuid, id FROM registry WHERE pending = 0 AND id IS NOT NULL')) {
      if (!serverIds.contains(r['id'])) gone.add(r['uuid'] as String);
    }
    for (final u in gone) {
      deleteRegistry(u);
    }
    return gone.length;
  }

  static String? _issued(Map<String, dynamic> j) {
    final t = parseTime(j['dataPOPL']);
    return t == null ? null : apiDateTime(t);
  }

  // ------------------------------------------------------------ месячные ПЛ и люди этого ПК

  List<(int, Map<String, dynamic>)> localRows(String table) => [
        for (final r in db.select('SELECT id, data FROM $table ORDER BY id DESC'))
          (r['id'] as int, Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map)),
      ];

  int putLocalRow(String table, int? id, Map<String, dynamic> data) {
    if (id == null) {
      db.execute('INSERT INTO $table(data) VALUES(?)', [jsonEncode(data)]);
      return db.lastInsertRowId;
    }
    db.execute('UPDATE $table SET data = ? WHERE id = ?', [jsonEncode(data), id]);
    return id;
  }

  void deleteLocalRow(String table, int id) => db.execute('DELETE FROM $table WHERE id = ?', [id]);

  // ------------------------------------------------------------ очередь

  int addOutbox(String op, String ref, Map<String, dynamic> body) {
    db.execute('INSERT INTO outbox(op, ref, body, created_at) VALUES(?, ?, ?, ?)',
        [op, ref, jsonEncode(body), DateTime.now().toIso8601String()]);
    return db.lastInsertRowId;
  }

  OutboxItem _item(Row r) => OutboxItem(
        r['seq'] as int,
        r['op'] as String,
        r['ref'] as String,
        Map<String, dynamic>.from(jsonDecode(r['body'] as String) as Map),
        r['status'] as String,
        r['error'] as String?,
        r['tries'] as int,
        DateTime.parse(r['created_at'] as String),
      );

  /// Запись очереди как она сейчас в базе (тело могло обновиться: временный id заменён настоящим).
  OutboxItem? outboxItem(int seq) {
    final rs = db.select('SELECT * FROM outbox WHERE seq = ?', [seq]);
    return rs.isEmpty ? null : _item(rs.first);
  }

  List<OutboxItem> outbox() => [for (final r in db.select('SELECT * FROM outbox ORDER BY seq')) _item(r)];

  List<OutboxItem> outboxFor(String ref) =>
      [for (final r in db.select('SELECT * FROM outbox WHERE ref = ? ORDER BY seq', [ref])) _item(r)];

  int countOutbox() => db.select('SELECT COUNT(*) c FROM outbox').first['c'] as int;
  int countOutboxErrors() => db.select("SELECT COUNT(*) c FROM outbox WHERE status = 'error'").first['c'] as int;

  void outboxDone(int seq) => db.execute('DELETE FROM outbox WHERE seq = ?', [seq]);

  void outboxFail(int seq, String error, {bool fatal = false}) => db.execute(
      'UPDATE outbox SET tries = tries + 1, error = ?, status = ? WHERE seq = ?', [error, fatal ? 'error' : 'pending', seq]);

  void outboxUpdate(int seq, Map<String, dynamic> body) =>
      db.execute("UPDATE outbox SET body = ?, status = 'pending', error = NULL WHERE seq = ?", [jsonEncode(body), seq]);

  void outboxRemoveFor(String ref, String op) => db.execute('DELETE FROM outbox WHERE ref = ? AND op = ?', [ref, op]);

  void outboxRetry(int seq) => db.execute("UPDATE outbox SET status = 'pending', error = NULL WHERE seq = ?", [seq]);
}
