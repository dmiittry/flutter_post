import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'api.dart';
import 'db.dart';
import 'format.dart';
import 'log.dart';
import 'models.dart';

/// Итог отправки очереди.
class PushResult {
  int sent = 0;
  int failed = 0;
  bool offline = false;
  bool unauthorized = false;

  /// Ушли правки водителей, ТС или подрядчиков — справочники в памяти пора перечитать.
  bool refs = false;
}

/// Копия справочников и реестра сайта на ПК и отправка очереди.
///
/// Первый раз реестр скачивается целиком. Дальше каждые несколько секунд приходят только ПЛ,
/// изменённые на сайте (`updated_after`) — новые ПЛ с других постов, приём, правки в админке.
/// Каждые пару минут копия сверяется со списком id сайта ([reconcileIds]): удалённые на сайте ПЛ
/// убираются, пропущенные догружаются. Раз в сутки реестр ещё и скачивается целиком.
class SyncService {
  SyncService(this.db, this.api, this.log);

  final LocalDb db;
  final PostApi api;
  final AppLog log;

  /// Сезон, который держит копия реестра (выбирается в «Настройках»). null — все сезоны.
  int? season;

  /// Запас по времени для изменений: дубли не страшны, пропуски недопустимы.
  static const overlap = Duration(seconds: 60);

  bool get registryLoaded => db.getString('reg_cursor') != null;

  /// Справочники: водители, ТС, подрядчики, марки, пункты, грузы, организации, заказчики, сезоны.
  /// Возвращает true, если на сайте что-то поменялось (иначе база и экран не трогаются).
  Future<bool> pullRefs({void Function(String what)? progress}) async {
    final loaded = <RefKind, List<Map<String, dynamic>>>{};
    for (final kind in RefKind.values) {
      progress?.call(kind.name);
      loaded[kind] = await api.getAll(kind.path, {'ordering': 'id'});
    }
    final hash = '${sha1.convert(utf8.encode(jsonEncode([for (final e in loaded.entries) [e.key.name, e.value]])))}';
    if (hash == db.getString('refs_hash') && db.countRefs(RefKind.drivers) > 0) {
      db.setString('refs_at', DateTime.now().toIso8601String());
      return false;
    }
    db.transaction(() {
      db.setString('refs_hash', hash);
      for (final e in loaded.entries) {
        // Свои правки без связи ещё в очереди — остаются поверх данных сайта.
        final mine = db.pendingRefs(e.key);
        db.replaceRefs(e.key, e.value);
        for (final j in mine) {
          db.putRef(e.key, j);
        }
      }
      db.setString('refs_at', DateTime.now().toIso8601String());
    });
    log.info('Справочники обновлены: ${loaded.entries.map((e) => '${e.key.name} ${e.value.length}').join(', ')}');
    return true;
  }

  /// Обновить копию реестра. Возвращает ПЛ, которых раньше не было (для уведомления диспетчера).
  Future<List<RegistryEntry>> pullRegistry({bool full = false}) async {
    final cursor = db.getString('reg_cursor');
    final isFull = full || cursor == null;
    final rows = await api.getAll('registries/', {
      'ordering': isFull ? 'id' : 'updated_at',
      if (!isFull) 'updated_after': cursor,
      if (season != null) 'season': '$season',
    });
    final fresh = <RegistryEntry>[];
    db.transaction(() {
      var maxUpdated = parseTime(cursor);
      for (final j in rows) {
        if (j['id'] is! int) continue;
        final known = db.registryById(j['id'] as int) != null ||
            (j['client_uuid'] is String && db.registryByUuid(j['client_uuid'] as String) != null);
        final uuid = db.putServerRegistry(j);
        if (!known && !isFull) fresh.add(db.registryByUuid(uuid)!);
        final u = parseTime(j['updated_at']);
        if (u != null && (maxUpdated == null || u.isAfter(maxUpdated))) maxUpdated = u;
      }
      if (isFull) {
        final gone = db.dropRegistryExcept({for (final j in rows) if (j['id'] is int) j['id'] as int});
        if (gone > 0) log.info('Из копии реестра убраны удалённые на сайте ПЛ: $gone');
        db.setString('reg_full_at', DateTime.now().toIso8601String());
      }
      final next = (maxUpdated ?? DateTime.now()).subtract(overlap);
      db.setString('reg_cursor', apiDateTime(next));
      db.setString('reg_synced_at', DateTime.now().toIso8601String());
    });
    if (isFull) log.info('Реестр ПЛ загружен: ${db.countRegistry()} ПЛ');
    return fresh;
  }

  /// Сверить копию со списком id сайта: убрать удалённые на сайте ПЛ, догрузить пропущенные.
  /// Возвращает, сколько ПЛ убрано и догружено. Старый сайт без этого запроса — ничего не делает.
  Future<({int dropped, int added})> reconcileIds() async {
    final ApiResponse r;
    try {
      r = await api.get('registries/ids/', {if (season != null) 'season': '$season'});
    } on ApiError catch (e) {
      if (e.status == 404) return (dropped: 0, added: 0);
      rethrow;
    }
    // Старый сайт не знает отбора по сезону — сверять всю копию с одним сезоном нельзя.
    if (season != null && r.map['season'] != season) return (dropped: 0, added: 0);
    final server = <int>{};
    for (final x in (r.map['ranges'] as List? ?? const [])) {
      if (x is! List || x.length != 2 || x[0] is! int || x[1] is! int) continue;
      for (var i = x[0] as int; i <= (x[1] as int); i++) {
        server.add(i);
      }
    }
    if (server.isEmpty && (r.map['count'] ?? 0) != 0) return (dropped: 0, added: 0);
    final dropped = db.transaction(() => db.dropRegistryExcept(server));
    if (dropped > 0) log.info('Из копии реестра убраны удалённые на сайте ПЛ: $dropped');
    final missing = server.difference(db.registryIds()).toList()..sort();
    var added = 0;
    if (missing.length > 60) {
      // Пропущено много — проще скачать реестр заново при следующем шаге.
      db.setString('reg_full_at', null);
    } else {
      for (final id in missing) {
        try {
          final row = (await api.get('registries/$id/')).map;
          if (row['id'] is int) {
            db.transaction(() => db.putServerRegistry(row));
            added++;
          }
        } on ApiError catch (e) {
          if (e.status != 404) rethrow; // удалили, пока сверяли
        }
      }
      if (added > 0) log.info('В копию реестра догружены пропущенные ПЛ: $added');
    }
    db.setString('reg_ids_at', DateTime.now().toIso8601String());
    return (dropped: dropped, added: added);
  }

  /// Отправить очередь по порядку. Без связи — остановиться; ошибка данных — отметить запись и идти дальше.
  Future<PushResult> push() async {
    final result = PushResult();
    final blocked = <String>{};
    for (final queued in db.outbox()) {
      final item = db.outboxItem(queued.seq);
      if (item == null) continue; // уже отправлена вместе с другой записью
      if (item.failed) {
        blocked.add(item.ref);
        continue;
      }
      if (blocked.contains(item.ref)) continue;
      try {
        final ok = await _send(item);
        if (!ok) {
          blocked.add(item.ref);
          continue;
        }
        result.sent++;
        if (item.op.startsWith('ref_')) result.refs = true;
      } on ApiError catch (e) {
        if (e.unauthorized) {
          result.unauthorized = true;
          break;
        }
        if (e.offline) {
          db.outboxFail(item.seq, e.message);
          result.offline = true;
          break;
        }
        if (e.status == 404 && (item.op == 'registry_patch' || item.op == 'registry_delete')) {
          // ПЛ уже удалён на сайте — убрать его и здесь вместе с очередью.
          db.transaction(() {
            for (final o in db.outboxFor(item.ref)) {
              db.outboxDone(o.seq);
            }
            db.deleteRegistry(item.ref);
          });
          log.info('ПЛ ${item.ref} удалён на сайте — убран из копии');
          result.sent++;
          continue;
        }
        result.failed++;
        blocked.add(item.ref);
        db.transaction(() {
          db.outboxFail(item.seq, e.message, fatal: true);
          if (item.op == 'registry_delete') {
            // Сайт не дал удалить (заправки, нет права) — ПЛ снова виден, с причиной.
            final local = db.registryByUuid(item.ref);
            if (local != null) {
              db.putLocalRegistry(item.ref, {...local.data}..remove('_deleted'), pending: true, error: 'Не удалён: ${e.message}');
            }
          } else if (item.op.startsWith('ref_')) {
            // Справочник: ошибка видна в «Очереди».
          } else {
            for (final ref in item.registryRefs) {
              db.setRegistryState(ref, pending: true, error: e.message);
            }
          }
        });
        log.error('Сайт не принял ${item.op} ${item.ref}', e.message);
      }
    }
    return result;
  }

  /// В записи ещё есть временный id (водитель, ТС или подрядчик созданы без связи и пока не на сайте).
  static bool hasTempIds(Object? v) => switch (v) {
        int x => x < 0,
        List l => l.any(hasTempIds),
        Map m => m.values.any(hasTempIds),
        _ => false,
      };

  /// false — запись пока нельзя отправить (ПЛ ещё не создан на сайте).
  Future<bool> _send(OutboxItem item) async {
    if (hasTempIds(item.body['fields'] ?? item.body)) return false;
    switch (item.op) {
      case 'ref_create' || 'ref_patch':
        final kind = RefKind.values.byName('${item.body['kind']}');
        final fields = Map<String, dynamic>.from(item.body['fields'] as Map);
        if (item.op == 'ref_create') {
          final r = await api.post(kind.path, fields);
          final temp = int.parse(item.ref.split(':').last);
          final id = r.map['id'] as int;
          db.transaction(() {
            db.outboxDone(item.seq);
            db.deleteRef(kind, temp);
            db.remapTempId(kind.name, temp, id);
            if (db.outboxFor('${kind.name}:$id').isEmpty) {
              db.putRef(kind, r.map);
            } else {
              db.putRef(kind, {...?db.ref(kind, id), ...r.map, '_pending': true});
            }
          });
          log.info('${kind.name}: создано на сайте, id $id');
        } else {
          final id = item.body['id'] as int;
          final r = await api.patch('${kind.path}$id/', fields);
          db.transaction(() {
            db.outboxDone(item.seq);
            if (db.outboxFor(item.ref).isEmpty) db.putRef(kind, r.map);
          });
          log.info('${kind.name} $id: изменения отправлены на сайт');
        }
        return true;
      case 'registry_create':
        final r = await api.post('registries/', item.body);
        _accepted(item, r.map);
        return true;
      case 'registry_patch':
        final id = db.registryByUuid(item.ref)?.id;
        if (id == null) return false;
        final r = await api.patch('registries/$id/', item.body);
        _accepted(item, r.map);
        return true;
      case 'registry_delete':
        final id = db.registryByUuid(item.ref)?.id ?? (item.body['id'] is int ? item.body['id'] as int : null);
        if (id != null) {
          try {
            await api.delete('registries/$id/');
          } on ApiError catch (e) {
            // Нет права удалять — это не «неверный пароль»: запись остаётся с ошибкой в очереди.
            if (e.status == 403) throw ApiError(e.message, status: 409, body: e.body);
            rethrow;
          }
        }
        db.transaction(() {
          for (final o in db.outboxFor(item.ref)) {
            db.outboxDone(o.seq);
          }
          db.deleteRegistry(item.ref);
        });
        log.info('ПЛ ${item.body['number'] ?? item.ref} удалён на сайте');
        return true;
      case 'registry_send_city':
        // Все ПЛ пачки должны уже быть на сайте (созданы раньше по очереди).
        final ids = <int>[];
        for (final u in item.registryRefs) {
          final id = db.registryByUuid(u)?.id;
          if (id == null) return false;
          ids.add(id);
        }
        final r = await api.post('registries/send-to-city/', {
          'ids': ids,
          'comment': item.body['comment'] ?? '',
          'dispatcher': item.body['dispatcher'] ?? '',
          'sent_at': item.body['sent_at'],
          if (item.body['cancel'] == true) 'cancel': true,
        });
        db.transaction(() {
          db.outboxDone(item.seq);
          for (final j in (r.map['results'] as List? ?? const [])) {
            final row = Map<String, dynamic>.from(j as Map);
            final local = row['id'] is int ? db.registryById(row['id'] as int) : null;
            if (local == null) continue;
            if (db.outboxFor(local.uuid).isEmpty) {
              db.putLocalRegistry(local.uuid, row, pending: false);
            } else {
              // У ПЛ есть ещё неотправленная правка — берём только отметку и историю.
              db.putLocalRegistry(local.uuid,
                  {...local.data, 'sent_to_city_at': row['sent_to_city_at'], 'dispatch_info': row['dispatch_info']},
                  pending: true);
            }
          }
          // ПЛ, удалённые на сайте, ответ не вернул — снять с них «ждёт отправки».
          for (final u in item.registryRefs) {
            final e = db.registryByUuid(u);
            if (e != null && e.pending && db.outboxFor(u).isEmpty) db.setRegistryState(u, pending: false);
          }
        });
        return true;
      default:
        db.outboxDone(item.seq);
        return true;
    }
  }

  void _accepted(OutboxItem item, Map<String, dynamic> server) {
    db.transaction(() {
      if (item.op == 'registry_create' && db.outboxItem(item.seq) == null && db.registryByUuid(item.ref) == null) {
        // Пока ПЛ создавался на сайте, диспетчер его удалил (или отменил) — удалить и на сайте.
        db.putLocalRegistry(item.ref, {...server, '_deleted': true}, pending: true);
        db.addOutbox('registry_delete', item.ref, {'id': server['id'], 'number': server['numberPL']});
        return;
      }
      db.outboxDone(item.seq);
      final rest = db.outboxFor(item.ref);
      if (rest.isEmpty) {
        db.putLocalRegistry(item.ref, server, pending: false);
      } else {
        // Дальше в очереди ещё изменения этого ПЛ: оставляем свои данные, но запоминаем id.
        final local = db.registryByUuid(item.ref);
        if (local != null && local.id == null) {
          db.putLocalRegistry(item.ref, {...local.data, 'id': server['id']}, pending: true);
        }
      }
    });
  }
}
