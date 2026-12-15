// Обновление программы через свой сервер.
//
// На сервере лежат два файла: установщик post-agroup-setup-<версия>.exe и описание
// последней версии latest.json, подписанное ключом Ed25519. Секретная часть ключа хранится вне
// репозитория (~/.agroup-post-update-key), открытая зашита в программу ниже. Поэтому даже
// если на сервер положат чужой файл, программа его не поставит: подпись не сойдётся.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

/// Открытый ключ проверки обновлений (Ed25519, base64). Пара создаётся tool/update_keygen.dart.
const updatePublicKey = 'fKPi/3Rx4mfNhfZX+aClfCloFkjJluLawq7eSESHQDE=';

/// Имя программы в манифесте: защищает от подсовывания манифеста другой программы.
const updateProduct = 'agroup_post';

class UpdateError implements Exception {
  UpdateError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Сравнение версий вида 1.2.10 (номер сборки после «+» не учитывается).
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split('+').first.trim().split('.').map((p) => int.tryParse(p) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// Описание выпуска из latest.json.
class UpdateInfo {
  UpdateInfo({
    required this.version,
    required this.file,
    required this.size,
    required this.sha256,
    required this.minVersion,
    required this.notes,
    required this.publishedAt,
    required this.url,
  });

  final String version;
  final String file;
  final int size;
  final String sha256;
  final String minVersion;
  final String notes;
  final String publishedAt;

  /// Полный адрес установщика (file считается относительно адреса latest.json).
  final Uri url;

  /// Текущая версия ниже минимальной — обновление обязательно.
  bool requiredFor(String current) => minVersion.isNotEmpty && compareVersions(current, minVersion) < 0;
}

/// Поля манифеста, которые подписываются, в одном и том же порядке у подписи и у проверки.
List<int> signedBytes(Map<String, dynamic> manifest) {
  final fields = SplayTreeMap<String, dynamic>();
  for (final e in manifest.entries) {
    if (e.key != 'signature') fields[e.key] = e.value;
  }
  return utf8.encode(jsonEncode(fields));
}

/// Подписать манифест секретным ключом (32 байта seed в base64). Используется в tool/sign_update.dart.
Future<Map<String, dynamic>> signManifest(Map<String, dynamic> manifest, String privateKeyB64) async {
  final algorithm = Ed25519();
  final pair = await algorithm.newKeyPairFromSeed(base64.decode(privateKeyB64.trim()));
  final sig = await algorithm.sign(signedBytes(manifest), keyPair: pair);
  return {...manifest, 'signature': base64.encode(sig.bytes)};
}

Future<bool> verifyManifest(Map<String, dynamic> manifest, String publicKeyB64) async {
  final sig = manifest['signature'];
  if (sig is! String || sig.isEmpty) return false;
  try {
    final pk = SimplePublicKey(base64.decode(publicKeyB64), type: KeyPairType.ed25519);
    return await Ed25519().verify(signedBytes(manifest), signature: Signature(base64.decode(sig), publicKey: pk));
  } catch (_) {
    return false;
  }
}

class Updater {
  Updater({required this.client, required this.downloadDir, this.publicKey = updatePublicKey});

  final http.Client client;
  final Directory downloadDir;
  final String publicKey;

  static const _maxSize = 500 * 1024 * 1024;

  /// Прочитать и проверить latest.json. Возвращает выпуск, только если он новее [current].
  Future<UpdateInfo?> check(Uri manifestUrl, String current) async {
    final http.Response r;
    try {
      r = await client.get(manifestUrl, headers: {'Cache-Control': 'no-cache'}).timeout(const Duration(seconds: 20));
    } on Exception {
      throw UpdateError('Нет связи с сервером обновлений');
    }
    if (r.statusCode == 404) return null; // обновлений ещё не публиковали
    if (r.statusCode != 200) throw UpdateError('Сервер обновлений ответил ${r.statusCode}');
    final Map<String, dynamic> m;
    try {
      m = Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
    } catch (_) {
      throw UpdateError('Файл обновления повреждён');
    }
    if (!await verifyManifest(m, publicKey)) throw UpdateError('Подпись обновления не прошла проверку — обновление не установлено');
    if (m['product'] != updateProduct) throw UpdateError('Файл обновления от другой программы');
    final version = '${m['version'] ?? ''}';
    final file = '${m['file'] ?? ''}';
    final sha = '${m['sha256'] ?? ''}'.toLowerCase();
    final size = m['size'] is int ? m['size'] as int : 0;
    if (version.isEmpty || file.isEmpty || file.contains('/') || file.contains('\\') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) || size <= 0) {
      throw UpdateError('В файле обновления не хватает данных');
    }
    if (compareVersions(version, current) <= 0) return null;
    return UpdateInfo(
      version: version,
      file: file,
      size: size,
      sha256: sha,
      minVersion: '${m['min_version'] ?? ''}',
      notes: '${m['notes'] ?? ''}',
      publishedAt: '${m['published_at'] ?? ''}',
      url: manifestUrl.resolve(Uri.encodeComponent(file)),
    );
  }

  /// Скачать установщик с проверкой размера и SHA-256. Уже скачанный целый файл не качается заново,
  /// а прерванная загрузка продолжается с места остановки (файл .part и запрос Range): на медленной связи
  /// обрыв не начинает всё сначала.
  Future<File> download(UpdateInfo u, {void Function(int got, int total)? progress}) async {
    if (u.size > _maxSize) throw UpdateError('Установщик слишком большой');
    await downloadDir.create(recursive: true);
    final target = fileFor(u);
    if (await target.exists() && await target.length() == u.size && await _sha(target) == u.sha256) return target;

    final part = File('${target.path}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have > u.size) {
      await part.delete();
      have = 0;
    }
    if (have < u.size) {
      final req = http.Request('GET', u.url);
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final http.StreamedResponse r;
      try {
        r = await client.send(req).timeout(const Duration(seconds: 30));
      } on Exception {
        throw UpdateError('Нет связи с сервером обновлений — загрузка продолжится сама');
      }
      if (r.statusCode == 200) {
        have = 0; // сервер не умеет докачку — с начала
      } else if (r.statusCode == 416) {
        await r.stream.drain<void>();
      } else if (r.statusCode != 206) {
        await r.stream.drain<void>();
        throw UpdateError('Не удалось скачать обновление (${r.statusCode})');
      }
      if (r.statusCode != 416) {
        final out = part.openWrite(mode: have == 0 ? FileMode.write : FileMode.append);
        var got = have;
        progress?.call(got, u.size);
        try {
          await for (final chunk in r.stream.timeout(const Duration(seconds: 60))) {
            got += chunk.length;
            if (got > u.size) throw UpdateError('Файл обновления больше заявленного');
            out.add(chunk);
            progress?.call(got, u.size);
          }
        } on UpdateError {
          await out.close();
          await part.delete();
          rethrow;
        } on Exception {
          await out.close(); // скачанное остаётся: следующая попытка продолжит отсюда
          throw UpdateError('Связь прервалась на ${(got * 100 / u.size).floor()}% — загрузка продолжится сама');
        }
        await out.close();
      }
    }
    if (await part.length() != u.size || await _sha(part) != u.sha256) {
      await part.delete();
      throw UpdateError('Скачанный файл не совпадает с опубликованным — загрузка начнётся заново');
    }
    if (await target.exists()) await target.delete();
    return part.rename(target.path);
  }

  /// Куда кладётся установщик этой версии.
  File fileFor(UpdateInfo u) => File('${downloadDir.path}${Platform.pathSeparator}${u.file}');

  /// Сколько уже скачано (для полосы загрузки после перезапуска программы).
  Future<int> downloaded(UpdateInfo u) async {
    final target = fileFor(u);
    if (await target.exists()) return await target.length();
    final part = File('${target.path}.part');
    return await part.exists() ? await part.length() : 0;
  }

  /// Запустить тихую установку. Программу после этого нужно закрыть: установщик заменит файлы
  /// и сам запустит новую версию (параметр /UPDATE=1, см. installer/post.iss).
  Future<void> install(File setup, {String? logPath}) async {
    if (!Platform.isWindows) throw UpdateError('Автоматическая установка работает только в Windows');
    await Process.start(
      setup.path,
      ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/UPDATE=1', if (logPath != null) '/LOG=$logPath'],
      mode: ProcessStartMode.detached,
    );
  }

  /// Удалить скачанные установщики уже установленных (или более старых) версий. Недокачанная новая
  /// версия остаётся — загрузка продолжится с того же места.
  Future<void> cleanup(String current) async {
    try {
      if (!await downloadDir.exists()) return;
      await for (final f in downloadDir.list()) {
        final m = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(f.path.split(Platform.pathSeparator).last);
        if (m == null || compareVersions(m.group(1)!, current) <= 0) await f.delete(recursive: true);
      }
    } catch (_) {
      // файл ещё занят установщиком — удалим при следующем запуске
    }
  }

  static Future<String> _sha(File f) async => '${await hash.sha256.bind(f.openRead()).first}';
}
