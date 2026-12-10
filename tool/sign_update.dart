// Подготовить подписанный latest.json для установщика.
//   UPDATE_SIGNING_KEY=<секретный ключ> dart run tool/sign_update.dart <setup.exe> <версия> <latest.json>
// min_version и описание изменений берутся из installer/release.json.
import 'dart:convert';
import 'dart:io';

import 'package:agroup_post/core/updater.dart';
import 'package:crypto/crypto.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln('Использование: dart run tool/sign_update.dart <setup.exe> <версия> <latest.json>');
    exit(2);
  }
  final key = Platform.environment['UPDATE_SIGNING_KEY'] ?? '';
  if (key.trim().isEmpty) {
    stderr.writeln('Не задан UPDATE_SIGNING_KEY.');
    exit(2);
  }
  final setup = File(args[0]);
  final version = args[1];
  final release = jsonDecode(File('installer/release.json').readAsStringSync()) as Map<String, dynamic>;
  final minVersion = '${release['min_version'] ?? ''}';
  if (minVersion.isNotEmpty && compareVersions(minVersion, version) > 0) {
    stderr.writeln('min_version $minVersion больше выпускаемой версии $version.');
    exit(2);
  }
  final manifest = await signManifest({
    'product': updateProduct,
    'version': version,
    'file': setup.uri.pathSegments.last,
    'size': setup.lengthSync(),
    'sha256': '${await sha256.bind(setup.openRead()).first}',
    'min_version': minVersion,
    'notes': '${release['notes'] ?? ''}',
    'published_at': DateTime.now().toUtc().toIso8601String(),
  }, key);
  if (!await verifyManifest(manifest, updatePublicKey)) {
    stderr.writeln('Подпись не сходится с updatePublicKey в программе — проверьте секрет UPDATE_SIGNING_KEY.');
    exit(1);
  }
  File(args[2]).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(manifest));
  stdout.writeln('Готово: ${args[2]} (версия $version)');
}
