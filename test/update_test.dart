import 'dart:convert';
import 'dart:io';

import 'package:agroup_post/core/updater.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  // Тестовая пара ключей (не боевая).
  final seed = base64.encode(List<int>.generate(32, (i) => i * 7 + 3));
  late String publicKey;
  final setup = List<int>.generate(300000, (i) => (i * 31) % 251);
  final setupSha = '${sha256.convert(setup)}';
  final manifestUrl = Uri.parse('https://example.test/downloads/post/latest.json');
  late Directory tmp;

  setUpAll(() async {
    final pair = await Ed25519().newKeyPairFromSeed(base64.decode(seed));
    publicKey = base64.encode((await pair.extractPublicKey()).bytes);
  });
  setUp(() => tmp = Directory.systemTemp.createTempSync('post_update'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> manifest({String version = '1.0.1', String min = '1.0.0', String sha = '', int? size}) => {
        'product': updateProduct,
        'version': version,
        'file': 'post-agroup-setup-$version.exe',
        'size': size ?? setup.length,
        'sha256': sha.isEmpty ? setupSha : sha,
        'min_version': min,
        'notes': 'Исправлена печать',
        'published_at': '2026-12-08T10:00:00Z',
      };

  Updater updater(Map<String, dynamic> m, {List<int>? body, int status = 200}) => Updater(
        publicKey: publicKey,
        downloadDir: tmp,
        client: MockClient.streaming((req, _) async {
          if (req.url.path.endsWith('latest.json')) {
            return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(m))), status);
          }
          expect(req.url.toString(), 'https://example.test/downloads/post/post-agroup-setup-${m['version']}.exe');
          final data = body ?? setup;
          return http.StreamedResponse(Stream.fromIterable([for (var i = 0; i < data.length; i += 65536) data.sublist(i, (i + 65536).clamp(0, data.length))]), 200);
        }),
      );

  test('сравнение версий', () {
    expect(compareVersions('1.0.10', '1.0.9'), 1);
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('1.0.0+5', '1.0.0'), 0);
    expect(compareVersions('0.9.9', '1.0.0'), -1);
    expect(UpdateInfo(version: '2', file: 'f', size: 1, sha256: '', minVersion: '1.1.0', notes: '', publishedAt: '', url: manifestUrl)
        .requiredFor('1.0.5'), isTrue);
  });

  test('подписанный манифест принимается, изменённый — нет', () async {
    final signed = await signManifest(manifest(), seed);
    expect(await verifyManifest(signed, publicKey), isTrue);
    expect(await verifyManifest({...signed, 'version': '9.9.9'}, publicKey), isFalse);
    expect(await verifyManifest({...signed, 'sha256': 'a' * 64}, publicKey), isFalse);
    expect(await verifyManifest(manifest(), publicKey), isFalse); // без подписи
    // Подпись чужим ключом.
    final other = await signManifest(manifest(), base64.encode(List<int>.filled(32, 9)));
    expect(await verifyManifest(other, publicKey), isFalse);
    // Боевой ключ программы не принимает тестовую подпись.
    expect(await verifyManifest(signed, updatePublicKey), isFalse);
  });

  test('новая версия находится, скачивается и проверяется', () async {
    final u = updater(await signManifest(manifest(), seed));
    final info = await u.check(manifestUrl, '1.0.0');
    expect(info, isNotNull);
    expect(info!.version, '1.0.1');
    expect(info.notes, 'Исправлена печать');
    expect(info.requiredFor('1.0.0'), isFalse);
    final seen = <int>[];
    final file = await u.download(info, progress: (got, _) => seen.add(got));
    expect(file.readAsBytesSync(), setup);
    expect(seen.last, setup.length);
    expect(File('${file.path}.part').existsSync(), isFalse);
    // Повторно не качается: файл уже целый.
    final again = await updater(await signManifest(manifest(), seed), body: const []).download(info);
    expect(again.path, file.path);
  });

  test('та же или старая версия — обновления нет, 404 — тоже нет', () async {
    expect(await updater(await signManifest(manifest(version: '1.0.0'), seed)).check(manifestUrl, '1.0.0'), isNull);
    expect(await updater(await signManifest(manifest(version: '0.9.0'), seed)).check(manifestUrl, '1.0.0'), isNull);
    expect(await updater(const {}, status: 404).check(manifestUrl, '1.0.0'), isNull);
  });

  test('обязательное обновление по min_version', () async {
    final info = await updater(await signManifest(manifest(version: '1.2.0', min: '1.1.0'), seed)).check(manifestUrl, '1.0.0');
    expect(info!.requiredFor('1.0.0'), isTrue);
    expect(info.requiredFor('1.1.0'), isFalse);
  });

  test('поддельный манифест и чужой продукт отклоняются', () async {
    final forged = {...await signManifest(manifest(), seed), 'version': '5.0.0'};
    await expectLater(updater(forged).check(manifestUrl, '1.0.0'), throwsA(isA<UpdateError>()));
    final alien = await signManifest({...manifest(), 'product': 'other'}, seed);
    await expectLater(updater(alien).check(manifestUrl, '1.0.0'), throwsA(isA<UpdateError>()));
    final path = await signManifest({...manifest(), 'file': '../evil.exe'}, seed);
    await expectLater(updater(path).check(manifestUrl, '1.0.0'), throwsA(isA<UpdateError>()));
  });

  test('подменённый установщик не сохраняется', () async {
    final bad = List<int>.of(setup)..[1000] ^= 1;
    final u = updater(await signManifest(manifest(), seed), body: bad);
    final info = (await u.check(manifestUrl, '1.0.0'))!;
    await expectLater(u.download(info), throwsA(isA<UpdateError>()));
    expect(tmp.listSync(), isEmpty);
    final longer = updater(await signManifest(manifest(), seed), body: [...setup, 1, 2, 3]);
    await expectLater(longer.download(info), throwsA(isA<UpdateError>()));
    expect(tmp.listSync(), isEmpty);
  });

  test('обрыв связи: загрузка продолжается с того же места (Range), старые версии убираются', () async {
    final m = await signManifest(manifest(), seed);
    final ranges = <String?>[];
    var breakAt = 120000;
    final u = Updater(
      publicKey: publicKey,
      downloadDir: tmp,
      client: MockClient.streaming((req, _) async {
        if (req.url.path.endsWith('latest.json')) {
          return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(m))), 200);
        }
        final range = req.headers['Range'];
        ranges.add(range);
        final from = range == null ? 0 : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        final data = setup.sublist(from);
        final stop = breakAt;
        breakAt = 1 << 30;
        Stream<List<int>> body() async* {
          for (var i = 0; i < data.length; i += 10000) {
            if (from + i >= stop) throw const SocketException('обрыв');
            yield data.sublist(i, (i + 10000).clamp(0, data.length));
          }
        }

        return http.StreamedResponse(body(), range == null ? 200 : 206);
      }),
    );
    final info = (await u.check(manifestUrl, '1.0.0'))!;
    await expectLater(u.download(info), throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('продолжится'))));
    expect(await u.downloaded(info), 120000);
    final file = await u.download(info);
    expect(ranges, [null, 'bytes=120000-']);
    expect(await file.readAsBytes(), setup);

    // Установлена эта версия — её установщик убирается, недокачанный новый остался бы.
    File('${tmp.path}/post-agroup-setup-1.0.9.exe.part').writeAsBytesSync([1, 2, 3]);
    await u.cleanup('1.0.1');
    expect(file.existsSync(), isFalse);
    expect(File('${tmp.path}/post-agroup-setup-1.0.9.exe.part').existsSync(), isTrue);
  });
}
