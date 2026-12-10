import 'dart:io';

/// Журнал ошибок в файле (без пароля и токена): logs/post.log, до ~1 МБ, затем post.1.log.
class AppLog {
  AppLog(this.dir);

  final Directory dir;

  File get file => File('${dir.path}${Platform.pathSeparator}post.log');

  void write(String level, String message) {
    try {
      dir.createSync(recursive: true);
      final f = file;
      if (f.existsSync() && f.lengthSync() > 1024 * 1024) {
        final old = File('${dir.path}${Platform.pathSeparator}post.1.log');
        if (old.existsSync()) old.deleteSync();
        f.renameSync(old.path);
      }
      final clean = message.replaceAll(RegExp(r'(Basic|Token) [A-Za-z0-9_\-+/=]+'), r'$1 ***');
      file.writeAsStringSync('${DateTime.now().toIso8601String()} [$level] $clean\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // Журнал не должен ломать работу программы.
    }
  }

  void info(String m) => write('INFO', m);
  void error(String m, [Object? e, StackTrace? st]) =>
      write('ERROR', '$m${e == null ? '' : ': $e'}${st == null ? '' : '\n$st'}');
}
