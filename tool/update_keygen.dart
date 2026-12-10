// Создать пару ключей для подписи обновлений (делается один раз).
//   dart run tool/update_keygen.dart [путь-к-секретному-ключу]
// Секретный ключ записывается в файл (по умолчанию ~/.agroup-post-update-key) и в консоль не выводится.
// Его содержимое кладётся в секрет GitHub UPDATE_SIGNING_KEY, а открытый ключ — в
// updatePublicKey в lib/core/updater.dart.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.';
  final path = args.isNotEmpty ? args.first : '$home${Platform.pathSeparator}.agroup-post-update-key';
  final file = File(path);
  if (file.existsSync()) {
    stderr.writeln('Файл $path уже есть — ключ не перезаписан. Удалите его вручную, если нужен новый ключ.');
    exit(1);
  }
  final rnd = Random.secure();
  final seed = List<int>.generate(32, (_) => rnd.nextInt(256));
  final pair = await Ed25519().newKeyPairFromSeed(seed);
  final pub = await pair.extractPublicKey();
  file.writeAsStringSync(base64.encode(seed));
  if (!Platform.isWindows) await Process.run('chmod', ['600', path]);
  stdout.writeln('Секретный ключ: $path');
  stdout.writeln('Открытый ключ:  ${base64.encode(pub.bytes)}');
}
