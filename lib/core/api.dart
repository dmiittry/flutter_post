import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Ошибка обращения к серверу. `status == 0` — нет связи (запись остаётся в очереди).
class ApiError implements Exception {
  ApiError(this.message, {this.status = 0, this.body});

  final String message;
  final int status;
  final Object? body;

  bool get offline => status == 0 || status >= 500 || status == 429 || status == 408;
  bool get unauthorized => status == 401 || status == 403;
  bool get validation => status == 400 || status == 404;

  @override
  String toString() => message;
}

class ApiResponse {
  ApiResponse(this.status, this.data, [this.headers = const {}]);

  final int status;
  final dynamic data;
  final Map<String, String> headers;

  Map<String, dynamic> get map => data is Map ? Map<String, dynamic>.from(data as Map) : <String, dynamic>{};
}

/// Вход на сайт: логин и пароль (Basic) или ключ API из админки (Token).
class Credentials {
  const Credentials.password(this.username, String this.password) : token = null;
  const Credentials.token(String this.token)
      : username = '',
        password = null;

  final String username;
  final String? password;
  final String? token;

  String get header =>
      token != null ? 'Token $token' : 'Basic ${base64Encode(utf8.encode('$username:${password ?? ''}'))}';

  Map<String, dynamic> toJson() => token != null ? {'token': token} : {'username': username, 'password': password};

  static Credentials? fromJson(Object? j) {
    if (j is! Map) return null;
    if (j['token'] is String) return Credentials.token(j['token'] as String);
    if (j['username'] is String) return Credentials.password(j['username'] as String, '${j['password'] ?? ''}');
    return null;
  }
}

/// Клиент общего API сайта `/api/v1/` — того же, с которым работала программа «Пост» на Python.
/// Сайт при этом не меняется: реестр, водители, ТС и подрядчики пишутся существующими методами.
class PostApi {
  PostApi({required this.baseUrl, required this.machineId, required this.appVersion, this.credentials, http.Client? client})
      : _client = client ?? http.Client();

  String baseUrl;
  final String machineId;
  final String appVersion;
  Credentials? credentials;
  final http.Client _client;
  http.Client get httpClient => _client;
  static const timeout = Duration(seconds: 30);

  Uri uri(String path, [Map<String, String>? query]) {
    if (path.startsWith('http://') || path.startsWith('https://')) return Uri.parse(path);
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final q = query == null ? null : (Map.of(query)..removeWhere((_, v) => v.isEmpty));
    return Uri.parse('$base/api/v1/$path').replace(queryParameters: q == null || q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json; charset=utf-8',
        'X-Machine-Id': machineId,
        'X-App-Version': 'agroup_post/$appVersion',
        if (credentials != null) 'Authorization': credentials!.header,
      };

  Future<ApiResponse> get(String path, [Map<String, String>? query]) =>
      _send(() => _client.get(uri(path, query), headers: _headers));

  Future<ApiResponse> post(String path, Object body) =>
      _send(() => _client.post(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<ApiResponse> patch(String path, Object body) =>
      _send(() => _client.patch(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<ApiResponse> delete(String path) => _send(() => _client.delete(uri(path), headers: _headers));

  /// Весь список (страницы DRF по 1000 записей, или сразу список).
  Future<List<Map<String, dynamic>>> getAll(String path, [Map<String, String>? query]) async {
    final out = <Map<String, dynamic>>[];
    String? next = uri(path, {'page_size': '1000', ...?query}).toString();
    var guard = 0;
    while (next != null && guard++ < 10000) {
      final r = await get(next);
      final data = r.data;
      if (data is List) {
        out.addAll(data.map((e) => Map<String, dynamic>.from(e as Map)));
        break;
      }
      final m = r.map;
      out.addAll([for (final e in (m['results'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)]);
      next = m['next'] as String?;
    }
    return out;
  }

  Future<ApiResponse> _send(Future<http.Response> Function() call) async {
    http.Response r;
    try {
      r = await call().timeout(timeout);
    } on TimeoutException {
      throw ApiError('Сервер не отвечает.');
    } on SocketException {
      throw ApiError('Нет связи с сервером.');
    } on HandshakeException {
      throw ApiError('Ошибка защищённого соединения с сервером.');
    } on http.ClientException {
      throw ApiError('Нет связи с сервером.');
    } on HttpException {
      throw ApiError('Нет связи с сервером.');
    }
    dynamic body;
    try {
      body = r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      body = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return ApiResponse(r.statusCode, body, r.headers);
    throw ApiError(errorText(body, r.statusCode), status: r.statusCode, body: body);
  }

  /// Текст ошибки сервера по-русски — можно показывать диспетчеру как есть.
  static String errorText(Object? body, int status) {
    if (status == 401) return 'Неверный логин или пароль.';
    if (status == 403) {
      return 'Нет доступа к API сайта. Попросите администратора выдать право «api | access api».';
    }
    if (body is Map) {
      if (body['detail'] != null) return '${body['detail']}';
      final parts = <String>[];
      for (final e in body.entries) {
        final v = e.value;
        final text = v is List ? v.join(' ') : '$v';
        parts.add('${_fieldNames[e.key] ?? e.key}: $text');
      }
      if (parts.isNotEmpty) return parts.join('\n');
    }
    if (status == 404) return 'Не найдено на сервере.';
    if (status == 429) return 'Слишком много запросов. Подождите и попробуйте снова.';
    if (status >= 500) return 'Ошибка сервера ($status). Попробуйте позже.';
    return 'Ошибка запроса ($status).';
  }

  static const _fieldNames = {
    'numberPL': 'Номер ПЛ',
    'numberTN': 'Номер ТТН',
    'full_name': 'ФИО',
    'number': 'Номер ТС',
    'org_name': 'Название',
    'driver': 'Водитель',
    'tonn': 'Тонны',
    'marka': 'Марка',
    'model': 'Вид ТС',
    'inn': 'ИНН',
    'ogrn': 'ОГРН',
  };
}
