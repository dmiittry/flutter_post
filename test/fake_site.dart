import 'dart:convert';
import 'dart:io';

import 'package:agroup_post/core/format.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Подставной сайт: справочники, реестр ПЛ (создание по client_uuid без дублей, правка), отказ по данным.
class FakeSite {
  bool offline = false;
  final refs = <String, List<Map<String, dynamic>>>{
    'drivers/': [
      {'id': 1, 'full_name': 'ИВАНОВ ИВАН ИВАНОВИЧ', 'driver_license': '1414 123456', 'snils': '123-456-789 00', 'cars': [10], 'contractor': 100, 'status': 'approved'},
      {'id': 2, 'full_name': 'петров пётр', 'driver_license': '1414 654321', 'snils': '', 'cars': [11], 'status': 'approved'},
    ],
    'cars/': [
      {'id': 10, 'number': 'Н144НО14', 'marka': 5, 'model': 6},
      {'id': 11, 'number': 'А001АА14', 'marka': 5, 'model': 6, 'board_number': '15'},
    ],
    'podryads/': [
      {'id': 100, 'org_name': 'ИП Иванов', 'inn': '140000000000', 'drivers': [1], 'cars': [10], 'status': 'APPROVED'},
    ],
    'car-markas/': [
      {'id': 5, 'name': 'SHACMAN'},
    ],
    'loading-points/': [
      {'id': 7, 'name': 'НГОК'},
    ],
    'unloading-points/': [
      {'id': 8, 'name': 'Нежданка'},
    ],
    'gruzes/': [
      {'id': 9, 'name': 'Руда'},
      {'id': 19, 'name': 'Сборный груз', 'short_name': 'С'},
    ],
  };
  final registry = <Map<String, dynamic>>[];
  final requests = <String>[];
  var _clock = DateTime(2026, 12, 1, 10);

  String _now() {
    _clock = _clock.add(const Duration(minutes: 1));
    return apiDateTime(_clock);
  }

  http.Response _json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

  late final client = MockClient((req) async {
    if (offline) throw const SocketException('нет сети');
    final path = req.url.path.replaceFirst('/api/v1/', '');
    requests.add('${req.method} $path');
    if (path == 'users/me/') return _json({'id': 3, 'username': 'dispatcher', 'first_name': 'Диспетчер'});
    if (path == 'registries/' && req.method == 'GET') {
      final after = req.url.queryParameters['updated_after'];
      final season = int.tryParse(req.url.queryParameters['season'] ?? '');
      return _json({
        'results': [
          for (final r in registry)
            if ((after == null || '${r['updated_at']}'.compareTo(after) >= 0) && (season == null || r['season'] == season)) r,
        ],
        'next': null,
      });
    }
    if (path == 'registries/' && req.method == 'POST') {
      final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
      if (body['numberPL'] == 'ПЛОХОЙ') return _json({'numberPL': ['Недопустимый номер.']}, 400);
      final same = registry.where((r) => r['client_uuid'] == body['client_uuid']).firstOrNull;
      if (same != null) return _json(same, 200);
      final row = {...body, 'id': registry.length + 1, 'updated_at': _now(), 'fuel_consumption': null};
      registry.add(row);
      return _json(row, 201);
    }
    if (path == 'registries/send-to-city/' && req.method == 'POST') {
      // Как на сайте: отметка «Отправлен в город» и строка истории в «Отправке»; повтор не дублирует.
      final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
      final cancel = body['cancel'] == true;
      final at = '${body['sent_at']}';
      final t = DateTime.parse(at);
      String two(int v) => v.toString().padLeft(2, '0');
      var line = '${two(t.day)}.${two(t.month)}.${t.year} ${two(t.hour)}:${two(t.minute)} '
          '${cancel ? 'Отправка в город отменена' : 'Отправлен в город'}';
      if ('${body['dispatcher']}'.isNotEmpty) line += ' (${body['dispatcher']})';
      if ('${body['comment']}'.isNotEmpty) line += ': ${body['comment']}';
      final ids = [for (final i in body['ids'] as List) i as int];
      var updated = 0;
      final rows = registry.where((r) => ids.contains(r['id'])).toList();
      for (final row in rows) {
        if (cancel ? row['sent_to_city_at'] == null : row['sent_to_city_at'] == at) continue;
        row['sent_to_city_at'] = cancel ? null : at;
        final info = '${row['dispatch_info'] ?? ''}'.trim();
        row['dispatch_info'] = info.isEmpty ? line : '$info\n$line';
        row['updated_at'] = _now();
        updated++;
      }
      return _json({'updated': updated, 'missing': [for (final i in ids) if (!rows.any((r) => r['id'] == i)) i], 'results': rows});
    }
    if (path == 'registries/ids/' && req.method == 'GET') {
      final season = int.tryParse(req.url.queryParameters['season'] ?? '');
      final ids = [for (final r in registry) if (season == null || r['season'] == season) r['id'] as int]..sort();
      final ranges = <List<int>>[];
      for (final id in ids) {
        if (ranges.isNotEmpty && ranges.last[1] == id - 1) {
          ranges.last[1] = id;
        } else {
          ranges.add([id, id]);
        }
      }
      return _json({'count': ids.length, 'ranges': ranges, 'season': season});
    }
    final m = RegExp(r'^registries/(\d+)/$').firstMatch(path);
    final found = m == null ? null : registry.where((r) => r['id'] == int.parse(m.group(1)!)).firstOrNull;
    if (m != null && found == null) return _json({'detail': 'Страница не найдена.'}, 404);
    if (m != null && req.method == 'GET') return _json(found!);
    if (m != null && req.method == 'DELETE') {
      if (found!['fuel_lock'] == true) return _json({'detail': 'По ПЛ уже есть заправки ГСМ (1) — удалить нельзя.'}, 409);
      registry.remove(found);
      return http.Response('', 204);
    }
    // Водители, ТС, подрядчики: создание и правка (как DRF: ответ — вся запись).
    final ref = RegExp(r'^(drivers|cars|podryads|loading-points|unloading-points|gruzes)/(?:(\d+)/)?$').firstMatch(path);
    if (ref != null && (req.method == 'POST' || req.method == 'PATCH')) {
      final list = refs['${ref.group(1)}/']!;
      final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
      if (body['full_name'] == 'ПЛОХОЙ') return _json({'full_name': ['Недопустимое ФИО.']}, 400);
      if (req.method == 'POST') {
        final row = {...body, 'id': 1000 + list.length};
        list.add(row);
        return _json(row, 201);
      }
      final row = list.firstWhere((r) => r['id'] == int.parse(ref.group(2)!));
      row.addAll(body);
      return _json(row);
    }
    if (m != null && req.method == 'PATCH') {
      final row = found!;
      row.addAll(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
      row['updated_at'] = _now();
      return _json(row);
    }
    return _json({'results': refs[path] ?? const [], 'next': null});
  });
}
