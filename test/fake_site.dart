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
      {'id': 11, 'number': 'А001АА14', 'marka': 5, 'model': 6},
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
    if (path == 'registries/' && req.method == 'GET') return _json({'results': registry, 'next': null});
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
    final m = RegExp(r'^registries/(\d+)/$').firstMatch(path);
    if (m != null && req.method == 'PATCH') {
      final row = registry.firstWhere((r) => r['id'] == int.parse(m.group(1)!));
      row.addAll(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
      row['updated_at'] = _now();
      return _json(row);
    }
    return _json({'results': refs[path] ?? const [], 'next': null});
  });
}
