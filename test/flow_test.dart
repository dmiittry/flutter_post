// Путь диспетчера целиком и только с клавиатуры: выдать ПЛ → найти его в «Реестре ПЛ» → принять
// (номер, ТТН, дни, тонны — каждый раз Enter) → приём ушёл на сайт.
import 'dart:io';

import 'package:agroup_post/core/api.dart';
import 'package:agroup_post/core/controller.dart';
import 'package:agroup_post/core/db.dart';
import 'package:agroup_post/core/format.dart';
import 'package:agroup_post/core/models.dart';
import 'package:agroup_post/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fake_site.dart';

const _fonts = [
  ['/System/Library/Fonts/Supplemental/Arial.ttf', '/System/Library/Fonts/Supplemental/Arial Bold.ttf'],
  [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf'],
  [r'C:\Windows\Fonts\arial.ttf', r'C:\Windows\Fonts\arialbd.ttf'],
];

void main() {
  testWidgets('выдать ПЛ и принять его одной клавиатурой', (tester) async {
    final files = _fonts.firstWhere((f) => File(f.first).existsSync(), orElse: () => const []);
    if (files.isEmpty) {
      markTestSkipped('Нет шрифта Arial/Segoe UI — без него вёрстка в тесте не помещается.');
      return;
    }
    await tester.runAsync(() async {
      await initializeDateFormatting('ru');
      for (final family in ['Segoe UI', 'Arial', 'Roboto']) {
        final loader = FontLoader(family);
        for (final f in files) {
          loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
        }
        await loader.load();
      }
    });
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    tester.view.devicePixelRatio = 1;

    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('post_flow_')))!;
    final site = FakeSite();
    final app = AppController.test(LocalDb.memory(), site.client, dir);
    app.api.credentials = const Credentials.token('test');
    app.me = {'id': 3, 'username': 'dispatcher', 'first_name': 'Диспетчер'};
    app.setOutputDir(dir.path);
    app.setTemplatePath(File('assets/shablon.xlsx').absolute.path);
    app.openAfterCreate = false;
    app.dispatcher = 'Софронов В.Д.';
    app.saveRoute(RoutePreset(key: 'ngok', name: 'НГОК-Нежданка', prefix: 'НГОК-', ttnPrefix: 'Т_', marsh: 'НГОК-Нежданка',
        loadingPointId: 7, unloadingPointId: 8, cargoId: 9, distance: '120'));
    app.selectRoute('ngok');
    await tester.runAsync(() => app.refreshAll(fullRegistry: true));

    /// Подпись поля, где сейчас курсор.
    String focused() {
      final f = tester.widgetList<TextField>(find.byType(TextField)).where((t) => t.focusNode?.hasFocus ?? false);
      return f.isEmpty ? '—' : '${f.single.decoration?.labelText}';
    }

    String textOf(String label) => tester.widget<TextField>(find.widgetWithText(TextField, label)).controller!.text;

    /// Набрать в поле с курсором (замещая выделенное) и нажать Enter.
    Future<void> typeEnter(String text) async {
      tester.testTextInput.enterText(text);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    /// Дождаться реальной записи файла бланка и отправки на сайт.
    Future<void> settleIo() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(ChangeNotifierProvider.value(value: app, child: const PostApp()));
    await tester.pumpAndSettle();

    // ---- Путевой лист: водитель по номеру машины → Enter, выдать — Ctrl+Enter.
    expect(focused(), 'ФИО или номер машины');
    await typeEnter('h144');
    expect(focused(), 'Второй водитель (если есть)');
    expect(find.textContaining('ИП Иванов'), findsWidgets);
    await typeEnter('петр');
    expect(find.text('Петров Пётр'), findsWidgets);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo();
    expect(app.registry, hasLength(1));
    final pl = app.registry.single;
    expect(pl.numberPL, 'НГОК-1');
    expect(pl.dispatcher, 'Софронов В.Д.');
    expect(pl.driver2Id, 2);
    expect(File('${dir.path}/Путевой лист НГОК-1 от ${date(DateTime.now())}.xlsx').existsSync(), isTrue);
    await tester.runAsync(app.syncNow);
    expect(site.registry.single['numberPL'], 'НГОК-1');

    // ---- Реестр ПЛ: курсор сразу в номере путёвки.
    await tester.tap(find.text('Реестр ПЛ'));
    await tester.pumpAndSettle();
    expect(focused(), 'Номер путёвки');

    await typeEnter('999');
    expect(find.textContaining('не найден'), findsOneWidget);
    expect(focused(), 'Номер путёвки'); // курсор не потерялся

    await typeEnter('1'); // без приставки
    expect(find.text('ПЛ НГОК-1'), findsOneWidget);
    expect(focused(), 'Номер ТТН');
    await typeEnter('555');
    expect(focused(), 'День погрузки');
    await typeEnter('45'); // опечатка в дне
    expect(focused(), 'День выгрузки');
    await typeEnter('6');
    expect(focused(), 'Кол-во тонн');
    await typeEnter('40,5');
    expect(focused(), 'Примечание');
    await typeEnter('');
    // Неверный день: ничего не сохранено, курсор в поле погрузки, остальное на месте.
    expect(find.textContaining('День погрузки: число'), findsOneWidget);
    expect(focused(), 'День погрузки');
    expect(app.registry.single.returned, isFalse);
    await typeEnter('5'); // выделенное «45» заменилось
    expect(textOf('День погрузки'), '5');
    for (final next in ['Кол-во тонн', 'Примечание']) {
      await tester.testTextInput.receiveAction(TextInputAction.done); // Enter по готовым полям
      await tester.pumpAndSettle();
      expect(focused(), next);
    }
    await typeEnter('');

    // Сохранено, форма чистая, курсор снова в номере — можно принимать следующую.
    final load = parseUserDate('5', past: true)!;
    final unload = parseUserDate('6', past: true)!;
    final ttn = formatTtn('555', 'Т_', load);
    expect(find.textContaining('ПЛ НГОК-1 сохранён, ТТН $ttn'), findsOneWidget);
    expect(focused(), 'Номер путёвки');
    expect(textOf('Номер путёвки'), isEmpty);
    final e = app.registry.single;
    expect(e.returned, isTrue);
    expect(e.numberTN, ttn);
    expect(e.tonn, 40.5);
    expect(e.loadingTime, load);
    expect(e.unloadingTime, unload);

    await settleIo();
    await tester.runAsync(app.syncNow);
    final row = site.registry.single;
    expect(row['numberTN'], ttn);
    expect(row['tonn'], '40.5');
    expect(row['dataSDPL'], isNotNull);
    expect(app.outbox, isEmpty);

    // Esc — очистить и вернуться к номеру.
    await typeEnter('1');
    expect(focused(), 'Номер ТТН');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(focused(), 'Номер путёвки');
    expect(find.text('ПЛ НГОК-1'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    app.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  });
}
