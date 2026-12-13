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
}

/// Копия справочников и реестра сайта на ПК и отправка очереди.
///
/// Первый раз реестр скачивается целиком. Дальше каждые несколько секунд приходят только ПЛ,
/// изменённые на сайте (`updated_after`) — новые ПЛ с других постов, приём, правки в админке.
/// Раз в сутки реестр сверяется целиком: удалённые на сайте ПЛ убираются из копии.
class SyncService {
  SyncService(this.db, this.api, this.log);

  final LocalDb db;
  final PostApi api;
  final AppLog log;

  /// Запас по времени для изменений: дубли не страшны, пропуски недопустимы.
  static const overlap = Duration(seconds: 60);

  bool get registryLoaded => db.getString('reg_cursor') != null;

  /// Справочники: водители, ТС, подрядчики, марки, пункты, грузы, организации, заказчики, сезоны.
  Future<void> pullRefs({void Function(String what)? progress}) async {
    final loaded = <RefKind, List<Map<String, dynamic>>>{};
    for (final kind in RefKind.values) {
      progress?.call(kind.name);
      loaded[kind] = await api.getAll(kind.path, {'ordering': 'id'});
    }
    db.transaction(() {
      for (final e in loaded.entries) {
        db.replaceRefs(e.key, e.value);
      }
      db.setString('refs_at', DateTime.now().toIso8601String());
    });
    log.info('Справочники обновлены: ${loaded.entries.map((e) => '${e.key.name} ${e.value.length}').join(', ')}');
  }

  /// Обновить копию реестра. Возвращает ПЛ, которых раньше не было (для уведомления диспетчера).
  Future<List<RegistryEntry>> pullRegistry({bool full = false}) async {
    final cursor = db.getString('reg_cursor');
    final isFull = full || cursor == null;
    final rows = await api.getAll('registries/', {
      'ordering': isFull ? 'id' : 'updated_at',
      if (!isFull) 'updated_after': cursor,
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

  /// Отправить очередь по порядку. Без связи — остановиться; ошибка данных — отметить запись и идти дальше.
  Future<PushResult> push() async {
    final result = PushResult();
    final blocked = <String>{};
    for (final item in db.outbox()) {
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
        result.failed++;
        blocked.add(item.ref);
        db.transaction(() {
          db.outboxFail(item.seq, e.message, fatal: true);
          for (final ref in item.registryRefs) {
            db.setRegistryState(ref, pending: true, error: e.message);
          }
        });
        log.error('Сайт не принял ${item.op} ${item.ref}', e.message);
      }
    }
    return result;
  }

  /// false — запись пока нельзя отправить (ПЛ ещё не создан на сайте).
  Future<bool> _send(OutboxItem item) async {
    switch (item.op) {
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
