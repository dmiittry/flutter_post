// Поднять версию программы перед выпуском (на Mac или на Windows):
//   dart run tool/bump.dart 1.0.1 "Что изменилось" [--min 1.0.1]
// Меняет version в pubspec.yaml (номер сборки +1), appVersion в lib/core/controller.dart
// и описание/минимальную версию в installer/release.json.
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final rest = [...args];
  String? min;
  final i = rest.indexOf('--min');
  if (i >= 0) {
    if (i + 1 >= rest.length) _fail('После --min укажите версию.');
    min = rest[i + 1];
    rest.removeRange(i, i + 2);
  }
  if (rest.isEmpty || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(rest.first)) {
    _fail('Использование: dart run tool/bump.dart 1.0.1 "Что изменилось" [--min 1.0.1]');
  }
  final version = rest.first;
  final notes = rest.length > 1 ? rest.sublist(1).join(' ') : null;

  final pubspec = File('pubspec.yaml');
  final m = RegExp(r'^version:\s*([0-9.]+)\+(\d+)', multiLine: true).firstMatch(pubspec.readAsStringSync());
  if (m == null) _fail('Не найдена строка version в pubspec.yaml');
  final old = m.group(1)!;
  if (_cmp(version, old) <= 0) _fail('Новая версия $version должна быть больше текущей $old.');
  final build = int.parse(m.group(2)!) + 1;
  pubspec.writeAsStringSync(pubspec.readAsStringSync().replaceFirst(m.group(0)!, 'version: $version+$build'));

  final controller = File('lib/core/controller.dart');
  final src = controller.readAsStringSync();
  final re = RegExp(r"^const appVersion = '[0-9.]+';", multiLine: true);
  if (!re.hasMatch(src)) _fail('Не найден appVersion в lib/core/controller.dart');
  controller.writeAsStringSync(src.replaceFirst(re, "const appVersion = '$version';"));

  final releaseFile = File('installer/release.json');
  final release = Map<String, dynamic>.from(jsonDecode(releaseFile.readAsStringSync()) as Map);
  if (notes != null) release['notes'] = notes;
  if (min != null) {
    if (_cmp(min, version) > 0) _fail('--min $min больше новой версии $version.');
    release['min_version'] = min;
  }
  releaseFile.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(release)}\n');

  stdout.writeln('Версия $old → $version (сборка $build).');
  stdout.writeln('Описание: ${release['notes']}');
  stdout.writeln('Обязательна для версий ниже: ${release['min_version']}');
  stdout.writeln('Дальше: git commit -am "Версия $version" && git push, затем на Windows: git pull и release.cmd');
}

int _cmp(String a, String b) {
  final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}

Never _fail(String m) {
  stderr.writeln(m);
  exit(1);
}
