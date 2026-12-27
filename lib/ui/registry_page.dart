import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'dispatcher_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

/// Не сданы → сданы → отправлены в город. «Ждут связи» — ещё не дошли до сайта.
enum _Filter { all, open, returned, sent, pending }

/// Реестр ПЛ: таблица с поиском и фильтрами, приём ПЛ по номеру, карточка и правка.
class RegistryPage extends StatefulWidget {
  const RegistryPage({super.key});

  @override
  State<RegistryPage> createState() => _RegistryPageState();
}

class _RegistryPageState extends State<RegistryPage> {
  final query = TextEditingController();
  final hScroll = ScrollController();
  _Filter filter = _Filter.all;

  /// Маршруты (как в колонке «Маршрут»), по которым показывать ПЛ. Пусто — все.
  final routesPicked = <String>{};

  /// Фильтр по сезону: null — все сезоны.
  int? season;

  /// Отмеченные галочкой ПЛ (uuid) — для отправки в город пачкой.
  final selected = <String>{};
  static const maxRows = 500;

  @override
  void dispose() {
    _debounce?.cancel();
    query.dispose();
    hScroll.dispose();
    super.dispose();
  }

  /// Что ищем сейчас (поле поиска применяется с паузой 250 мс, чтобы не пересчитывать реестр на каждую букву).
  String _q = '';
  Timer? _debounce;

  /// Отобранные строки: пересчитываются, только если сменился реестр или условия отбора.
  String? _rowsKey;
  List<RegistryEntry> _rows = const [];
  int _total = 0;

  bool _match(AppController app, RegistryEntry e, String q, String qc) {
    if (q.isEmpty) return true;
    return app.searchKey(e).contains(q) || (qc.isNotEmpty && app.carKey(e).contains(qc));
  }

  void _filterRows(AppController app) {
    final routes = (routesPicked.toList()..sort()).join('|');
    final key = '${app.registryRevision}|${app.refsRevision}|$filter|$season|$routes|$_q';
    if (key == _rowsKey) return;
    _rowsKey = key;
    final q = _q;
    final qc = normCar(query.text);
    final rows = <RegistryEntry>[];
    var total = 0;
    for (final e in app.registry) {
      if (routesPicked.isNotEmpty && !routesPicked.contains(e.marsh)) continue;
      if (season != null && e.seasonId != season) continue;
      switch (filter) {
        case _Filter.open when e.returned:
        case _Filter.returned when !e.returned || e.sent:
        case _Filter.sent when !e.sent:
        case _Filter.pending when !(e.pending || e.error != null):
          continue;
        default:
      }
      if (!_match(app, e, q, qc)) continue;
      total++;
      if (rows.length < maxRows) rows.add(e);
    }
    _rows = rows;
    _total = total;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    _filterRows(app);
    final rows = _rows;
    final total = _total;
    final picked = [for (final u in selected) ?app.entryByUuid(u)];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 420,
            child: SingleChildScrollView(child: AcceptancePanel(key: AcceptancePanel.globalKey)),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Card(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 320,
                          child: TextField(
                            controller: query,
                            decoration: const InputDecoration(
                              hintText: 'Поиск: № ПЛ, ТТН, ФИО, номер ТС, подрядчик',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (v) {
                              _debounce?.cancel();
                              _debounce = Timer(const Duration(milliseconds: 250), () {
                                if (mounted) setState(() => _q = norm(v));
                              });
                            },
                          ),
                        ),
                        SegmentedButton<_Filter>(
                          segments: const [
                            ButtonSegment(value: _Filter.all, label: Text('Все')),
                            ButtonSegment(value: _Filter.open, label: Text('Не сданы')),
                            ButtonSegment(value: _Filter.returned, label: Text('Сданы')),
                            ButtonSegment(value: _Filter.sent, label: Text('Отправлены')),
                            ButtonSegment(value: _Filter.pending, label: Text('Ждут связи')),
                          ],
                          selected: {filter},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) => setState(() => filter = s.first),
                        ),
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<int?>(
                            key: const ValueKey('season-filter'),
                            initialValue: app.seasons.containsKey(season) ? season : null,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Сезон', isDense: true),
                            items: [
                              const DropdownMenuItem<int?>(value: null, child: Text('Все сезоны')),
                              for (final s in app.seasons.values) DropdownMenuItem<int?>(value: s.id, child: Text(s.name)),
                            ],
                            onChanged: (v) => setState(() => season = v),
                          ),
                        ),
                        InputChip(
                          key: const ValueKey('route-filter'),
                          avatar: const Icon(Icons.alt_route, size: 18),
                          label: Text(routesPicked.isEmpty
                              ? 'Маршруты: все'
                              : routesPicked.length <= 3
                                  ? 'Маршруты: ${(routesPicked.toList()..sort()).join(', ')}'
                                  : 'Маршрутов: ${routesPicked.length}'),
                          selected: routesPicked.isNotEmpty,
                          onPressed: () async {
                            final v = await showRouteFilterDialog(context, app, routesPicked, season: season);
                            if (v != null && mounted) {
                              setState(() => routesPicked
                                ..clear()
                                ..addAll(v));
                            }
                          },
                          onDeleted: routesPicked.isEmpty ? null : () => setState(routesPicked.clear),
                          deleteButtonTooltipMessage: 'Все маршруты',
                        ),
                        Text(
                          total > rows.length ? 'Показано ${rows.length} из $total' : '$total ${plural(total, 'ПЛ', 'ПЛ', 'ПЛ')}',
                          style: const TextStyle(color: C.muted),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.checklist, size: 18),
                          label: const Text('Выделить сданные'),
                          onPressed: () => setState(() {
                            selected.addAll([for (final e in rows) if (e.returned && !e.sent) e.uuid]);
                          }),
                        ),
                        if (picked.isNotEmpty) ...[
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: C.sent),
                            icon: const Icon(Icons.local_shipping_outlined, size: 18),
                            label: Text('Отправить в город (${picked.length})'),
                            onPressed: () async {
                              if (await showSendToCityDialog(context, picked) && mounted) setState(selected.clear);
                            },
                          ),
                          TextButton(onPressed: () => setState(selected.clear), child: const Text('Снять выделение')),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: rows.isEmpty
                        ? EmptyNote(app.registry.isEmpty ? 'Реестр ещё не загружен с сайта' : 'Ничего не найдено')
                        : LayoutBuilder(
                            // Колонок больше, чем помещается: таблица целиком прокручивается вбок.
                            builder: (context, box) => Scrollbar(
                              controller: hScroll,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: hScroll,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  width: box.maxWidth > _tableWidth ? box.maxWidth : _tableWidth,
                                  child: Column(
                                    children: [
                                      _Header(
                                        all: rows.isNotEmpty && rows.every((e) => selected.contains(e.uuid)),
                                        onAll: (v) => setState(() {
                                          v ? selected.addAll(rows.map((e) => e.uuid)) : selected.removeAll(rows.map((e) => e.uuid));
                                        }),
                                      ),
                                      const Divider(),
                                      Expanded(
                                        child: ListView.builder(
                                          itemCount: rows.length,
                                          itemExtent: 46,
                                          itemBuilder: (_, i) => _Row(
                                            rows[i],
                                            odd: i.isOdd,
                                            selected: selected.contains(rows[i].uuid),
                                            onSelect: (v) => setState(() => v ? selected.add(rows[i].uuid) : selected.remove(rows[i].uuid)),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                    child: Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      const Icon(Icons.table_rows_outlined, size: 18, color: C.muted),
                      Text(
                        key: const ValueKey('registry-count'),
                        total == app.registry.length
                            ? 'ПЛ в реестре: $total'
                            : 'Найдено ПЛ: $total из ${app.registry.length}',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      if (total > rows.length)
                        Text('на экране первые ${rows.length} — уточните поиск или фильтр', style: const TextStyle(color: C.muted)),
                      if (picked.isNotEmpty)
                        Text('Отмечено: ${picked.length}', style: const TextStyle(color: C.sent, fontWeight: FontWeight.w700)),
                      if (app.syncSeasonId != null)
                        Text('Сезон на ПК: ${app.syncSeasonName}', style: const TextStyle(color: C.muted)),
                    ])),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _cols = <(String, double)>[
  ('№ ПЛ', 110),
  ('Выдан', 120),
  ('Водитель', 220),
  ('Подрядчик', 150),
  ('ТС', 110),
  ('Маршрут', 110),
  ('Сдан', 120),
  ('В город', 120),
  ('ТТН', 120),
  ('Погр.', 82),
  ('Выгр.', 82),
  ('Тонн', 70),
  ('ГСМ, л', 70),
  ('Диспетчер', 150),
];

const double _checkWidth = 40;
final double _tableWidth = _cols.fold<double>(32 + _checkWidth, (s, c) => s + c.$2);

class _Header extends StatelessWidget {
  const _Header({required this.all, required this.onAll});
  final bool all;
  final ValueChanged<bool> onAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(
      children: [
        SizedBox(
          width: _checkWidth,
          child: Checkbox(value: all, onChanged: (v) => onAll(v ?? false), visualDensity: VisualDensity.compact),
        ),
        for (final c in _cols)
          SizedBox(
            width: c.$2,
            child: Text(
              c.$1,
              style: const TextStyle(color: C.muted, fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row(this.e, {required this.odd, required this.selected, required this.onSelect});
  final RegistryEntry e;
  final bool odd;
  final bool selected;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    final driver = [
      titleCase(app.driverName(e.driverId)),
      if (e.driver2Id != null) titleCase(app.driverName(e.driver2Id)),
    ].join(' / ');
    final cells = [
      e.numberPL,
      dateTime(e.issuedAt),
      driver,
      app.contractorName(e.contractorId),
      app.carNumber(e.carId),
      e.marsh,
      e.returned ? dateTime(e.returnedAt) : '',
      dateTime(e.sentAt),
      e.numberTN,
      date(e.loadingTime).replaceAll(RegExp(r'\.\d{4}$'), ''),
      date(e.unloadingTime).replaceAll(RegExp(r'\.\d{4}$'), ''),
      num2text(e.tonn),
      num2text(e.fuel),
      e.dispatcher,
    ];
    // Отправленные в город — фиолетовые сразу, даже пока отметка ждёт связи с сайтом.
    final color = e.error != null
        ? C.badSoft
        : e.sent
        ? C.sentSoft
        : e.pending
        ? C.infoSoft
        : !e.returned
        ? C.warnSoft.withValues(alpha: 0.5)
        : (odd ? C.surfaceAlt.withValues(alpha: 0.5) : null);
    return InkWell(
      onTap: () => AcceptancePanel.load(context, e),
      onDoubleTap: () => showRegistryCard(context, e),
      child: Container(
        color: color,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            SizedBox(
              width: _checkWidth,
              child: Checkbox(value: selected, onChanged: (v) => onSelect(v ?? false), visualDensity: VisualDensity.compact),
            ),
            for (var i = 0; i < _cols.length; i++)
              SizedBox(
                width: _cols[i].$2,
                child: i == 6 && !e.returned
                    ? Text(
                        e.pending ? 'не отправлен' : 'НЕ СДАЛ',
                        style: TextStyle(color: e.pending ? C.info : C.warn, fontWeight: FontWeight.w800, fontSize: 13),
                      )
                    : Text(
                        cells[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w500),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Приём ПЛ: номер путёвки → Enter, затем по Enter: ТТН → день погрузки → день выгрузки → тонны → примечание → сохранить.
class AcceptancePanel extends StatefulWidget {
  const AcceptancePanel({super.key});

  static final globalKey = GlobalKey<AcceptancePanelState>();

  /// Открыть ПЛ в панели приёма (щелчок по строке реестра).
  static void load(BuildContext context, RegistryEntry e) => globalKey.currentState?.open(e);

  @override
  State<AcceptancePanel> createState() => AcceptancePanelState();
}

class AcceptancePanelState extends State<AcceptancePanel> {
  final number = TextEditingController();
  final ttn = TextEditingController();
  final loadDay = TextEditingController();
  final unloadDay = TextEditingController();
  final tonn = TextEditingController();
  final comment = TextEditingController();
  final fNumber = FocusNode(),
      fTtn = FocusNode(),
      fLoad = FocusNode(),
      fUnload = FocusNode(),
      fTonn = FocusNode(),
      fComment = FocusNode();
  RegistryEntry? entry;
  bool markReturned = true;
  String? message;

  List<(FocusNode, TextEditingController)> get _fields =>
      [(fNumber, number), (fTtn, ttn), (fLoad, loadDay), (fUnload, unloadDay), (fTonn, tonn), (fComment, comment)];

  @override
  void initState() {
    super.initState();
    // Только клавиатура: поле, куда перешли (Enter, Tab), выделено целиком — набранное заменяет старое значение.
    for (final (f, c) in _fields) {
      f.addListener(() {
        if (f.hasFocus) c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
      });
    }
  }

  /// Вкладка «Реестр ПЛ» открыта: к номеру путёвки или, если ПЛ уже найден, к ТТН.
  void focusFirst() => _go(entry == null ? fNumber : fTtn);

  /// Перейти в поле и выделить его.
  void _go(FocusNode f) {
    final c = _fields.firstWhere((x) => x.$1 == f).$2;
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    f.requestFocus();
  }

  @override
  void dispose() {
    for (final c in [number, ttn, loadDay, unloadDay, tonn, comment]) {
      c.dispose();
    }
    for (final f in [fNumber, fTtn, fLoad, fUnload, fTonn, fComment]) {
      f.dispose();
    }
    super.dispose();
  }

  void open(RegistryEntry e) {
    setState(() {
      entry = e;
      number.text = e.numberPL;
      ttn.text = e.numberTN;
      loadDay.text = date(e.loadingTime);
      unloadDay.text = date(e.unloadingTime);
      tonn.text = num2text(e.tonn);
      comment.text = e.comment;
      markReturned = !e.returned;
      message = null;
    });
    _go(fTtn);
  }

  void _find() {
    final app = context.read<AppController>();
    final e = app.findForAcceptance(number.text);
    if (e == null) {
      setState(() {
        entry = null;
        message = 'ПЛ «${number.text.trim()}» не найден в реестре.';
      });
      _go(fNumber);
      return;
    }
    open(e);
  }

  void _clear() {
    setState(() {
      entry = null;
      for (final c in [number, ttn, loadDay, unloadDay, tonn, comment]) {
        c.clear();
      }
      message = null;
    });
    fNumber.requestFocus();
  }

  void _save() {
    final app = context.read<AppController>();
    final e = entry;
    if (e == null) {
      setState(() => message = 'Сначала найдите ПЛ по номеру.');
      _go(fNumber);
      return;
    }
    final load = loadDay.text.trim().isEmpty ? null : parseUserDate(loadDay.text, past: true);
    final unload = unloadDay.text.trim().isEmpty ? null : parseUserDate(unloadDay.text, past: true);
    if (loadDay.text.trim().isNotEmpty && load == null) {
      setState(() => message = 'День погрузки: число («5») или дата («05.12.2026»).');
      _go(fLoad);
      return;
    }
    if (unloadDay.text.trim().isNotEmpty && unload == null) {
      setState(() => message = 'День выгрузки: число («6») или дата («06.12.2026»).');
      _go(fUnload);
      return;
    }
    if (load != null && unload != null && unload.isBefore(load)) {
      setState(() => message = 'Выгрузка раньше погрузки — проверьте дни.');
      _go(fUnload);
      return;
    }
    final t = tonn.text.trim().isEmpty ? null : decimalForApi(tonn.text);
    if (tonn.text.trim().isNotEmpty && t == null) {
      setState(() => message = 'Тонны — число, например 40,5.');
      _go(fTonn);
      return;
    }
    final ttnText = formatTtn(ttn.text, app.routeOf(e).ttnPrefix, load);
    app.accept(
      e,
      Acceptance(
        numberTN: ttnText,
        loadingDate: load,
        unloadingDate: unload,
        tonn: t,
        comment: comment.text,
        returnedAt: markReturned ? DateTime.now() : null,
      ),
    );
    final n = e.numberPL;
    _clear();
    setState(() => message = 'ПЛ $n сохранён${ttnText.isEmpty ? '' : ', ТТН $ttnText'}. Следующий номер — и Enter.');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final e = entry == null ? null : (app.entryByUuid(entry!.uuid) ?? entry);
    // Приставка ТТН по маршруту этого ПЛ: видна в поле сразу, набирается только число.
    final ttnRoute = e == null ? null : app.routeOf(e);
    final ttnLead = ttnRoute == null || ttnRoute.ttnPrefix.isEmpty || ttn.text.contains('/')
        ? null
        : ttnStart(ttnRoute.ttnPrefix, parseUserDate(loadDay.text, past: true) ?? e?.loadingTime);
    // Esc — очистить и вернуться к номеру путёвки.
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _clear},
      child: Panel(
      title: 'Приём ПЛ',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: number,
            focusNode: fNumber,
            autofocus: true,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            decoration: const InputDecoration(labelText: 'Номер путёвки', helperText: 'Enter — найти. Можно без приставки.'),
            onSubmitted: (_) => _find(),
          ),
          if (e != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.goldTint, borderRadius: BorderRadius.circular(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('ПЛ ${e.numberPL}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      ),
                      StatusPill(e),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(titleCase(app.driverName(e.driverId)), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(['${app.carMarka(e.carId)} ${app.carNumber(e.carId)}'.trim(), app.contractorName(e.contractorId)]
                  .where((s) => s.isNotEmpty)
                  .join(' · ')),
                  Text(
                    'Выдан ${dateTime(e.issuedAt)}${e.marsh.isEmpty ? '' : ' · ${e.marsh}'}',
                    style: const TextStyle(color: C.muted),
                  ),
                  Text(
                    'Заправлено по программе ГСМ: ${e.fuel == null ? '—' : '${num2text(e.fuel)} л'}',
                    style: const TextStyle(color: C.muted),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          // Ключи у полей: карточка ПЛ появляется над ними, и без ключей Flutter пересоздаёт поля —
          // курсор переходит в ТТН, а набранное с клавиатуры туда не попадает.
          TextField(
            key: const ValueKey('ttn'),
            controller: ttn,
            focusNode: fTtn,
            decoration: InputDecoration(
              labelText: 'Номер ТТН',
              prefixText: ttnLead,
              helperMaxLines: 2,
              helperText: ttnLead == null
                  ? 'Число → с приставкой маршрута и месяцем: Т_09/26_1234'
                  : 'Приставка маршрута «${ttnRoute!.name}» — наберите только число',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _go(fLoad),
          ),
          const SizedBox(height: 12),
          Row(
            key: const ValueKey('days'),
            children: [
              Expanded(
                child: DateInput(
                  controller: loadDay,
                  focusNode: fLoad,
                  label: 'День погрузки',
                  onSubmitted: (_) => _go(fUnload),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DateInput(
                  controller: unloadDay,
                  focusNode: fUnload,
                  label: 'День выгрузки',
                  onSubmitted: (_) => _go(fTonn),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('tonn'),
            controller: tonn,
            focusNode: fTonn,
            inputFormatters: [decimalFormatter],
            decoration: const InputDecoration(labelText: 'Кол-во тонн', suffixText: 'т'),
            onSubmitted: (_) => _go(fComment),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('comment'),
            controller: comment,
            focusNode: fComment,
            decoration: const InputDecoration(labelText: 'Примечание', helperText: 'Enter — сохранить, Esc — очистить'),
            onSubmitted: (_) => _save(),
          ),
          if (e != null && e.returned)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: markReturned,
              onChanged: (v) => setState(() => markReturned = v ?? false),
              title: const Text('Обновить время сдачи на текущее'),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(onPressed: _save, child: const Text('Сохранить')),
              ),
              const SizedBox(width: 10),
              OutlinedButton(onPressed: _clear, child: const Text('Очистить')),
            ],
          ),
          if (e != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => showRegistryCard(context, e),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Карточка ПЛ, правка, печать'),
            ),
          ],
          if (message != null) ...[
            const SizedBox(height: 8),
            Text(
              message!,
              style: const TextStyle(color: C.muted, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
      ),
    );
  }
}

/// Отправка в город пачкой: сколько ПЛ уйдёт, комментарий (с кем, номер пачки), кто отправил.
/// true — отправлено (выделение можно снять).
Future<bool> showSendToCityDialog(BuildContext context, List<RegistryEntry> picked) async {
  final app = context.read<AppController>();
  final ready = [for (final e in picked) if (e.returned && !e.sent) e];
  final notReturned = picked.where((e) => !e.returned).length;
  final already = picked.where((e) => e.sent).length;
  if (ready.isEmpty) {
    toast(context, 'Среди выделенных нет сданных и не отправленных ПЛ.', error: true);
    return false;
  }
  var who = app.dispatcher;
  if (who.isEmpty) {
    who = await showDispatcherDialog(context, title: 'Кто отправляет путевые листы?') ?? '';
    if (who.isEmpty || !context.mounted) return false;
  }
  final comment = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Отправить в город: ${ready.length} ${plural(ready.length, 'ПЛ', 'ПЛ', 'ПЛ')}'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(ready.map((e) => e.numberPL).join(', '), maxLines: 4, overflow: TextOverflow.ellipsis),
            if (notReturned + already > 0) ...[
              const SizedBox(height: 8),
              Text(
                'Пропустим: ${[
                  if (notReturned > 0) 'не сданы — $notReturned',
                  if (already > 0) 'уже отправлены — $already',
                ].join(', ')}.',
                style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: comment,
              autofocus: true,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Комментарий',
                hintText: 'С кем отправили, номер пачки',
              ),
              onSubmitted: (_) => Navigator.pop(c, true),
            ),
            Text('Отправляет: $who\nВ «Отправке» каждого ПЛ появится строка: дата, кто, комментарий.',
                style: const TextStyle(color: C.muted, fontSize: 12.5)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: C.sent),
          onPressed: () => Navigator.pop(c, true),
          icon: const Icon(Icons.local_shipping_outlined, size: 18),
          label: const Text('Отправить'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final n = app.sendToCity(ready, comment: comment.text);
  if (context.mounted) toast(context, 'Отправлены в город: $n ${plural(n, 'ПЛ', 'ПЛ', 'ПЛ')}.');
  return true;
}

/// Карточка ПЛ: все данные, исправление водителя/ТС/подрядчика/номера, повторная печать бланка.
Future<void> showRegistryCard(BuildContext context, RegistryEntry e) =>
    showDialog<void>(context: context, builder: (_) => _RegistryCard(e));

class _RegistryCard extends StatelessWidget {
  const _RegistryCard(this.initial);
  final RegistryEntry initial;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final e = app.entryByUuid(initial.uuid) ?? initial;
    Future<void> edit(String field, Object? value) async {
      app.editRegistry(e, {field: value});
    }

    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Путевой лист ${e.numberPL}')),
          StatusPill(e),
        ],
      ),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (e.error != null) ...[
                Banner2('Сайт не принял: ${e.error}', color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
                const SizedBox(height: 10),
              ],
              InfoRow('Номер ПЛ', e.numberPL, bold: true),
              InfoRow('Выдан', dateTime(e.issuedAt)),
              InfoRow('Диспетчер', e.dispatcher),
              InfoRow('Водитель', titleCase(app.driverName(e.driverId))),
              InfoRow('Второй водитель', titleCase(app.driverName(e.driver2Id))),
              InfoRow('ТС', '${app.carMarka(e.carId)} ${app.carNumber(e.carId)}'.trim()),
              InfoRow('Подрядчик', app.contractorName(e.contractorId)),
              InfoRow('Маршрут', e.marsh),
              InfoRow(
                'Погрузка → разгрузка',
                [
                  app.loadingPoints[e.loadingPointId]?.name ?? '',
                  app.unloadingPoints[e.unloadingPointId]?.name ?? '',
                ].where((s) => s.isNotEmpty).join(' → '),
              ),
              InfoRow('Груз', app.cargo[e.cargoId]?.name ?? ''),
              InfoRow('Расстояние', e.distance == null ? '' : '${num2text(e.distance)} км'),
              InfoRow('Сдан', dateTime(e.returnedAt)),
              InfoRow('Отправлен в город', dateTime(e.sentAt)),
              InfoRow('Отправка (история)', e.dispatchInfo),
              InfoRow('Номер ТТН', e.numberTN),
              InfoRow('Погрузка / выгрузка', [date(e.loadingTime), date(e.unloadingTime)].where((s) => s.isNotEmpty).join(' / ')),
              InfoRow('Тонн', num2text(e.tonn)),
              InfoRow('ГСМ (программа ГСМ)', e.fuel == null ? '' : '${num2text(e.fuel)} л'),
              InfoRow('Примечание', e.comment),
              InfoRow('На сайте', e.id == null ? 'ещё не отправлен' : 'запись №${e.id}'),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.badge_outlined, size: 18),
                    label: const Text('Сменить водителя'),
                    onPressed: () async {
                      final d = await showSearchPicker<Driver>(
                        context,
                        title: 'Водитель',
                        search: (q) => app.searchDrivers(q),
                        titleOf: (d) => titleCase(d.fullName),
                        subtitleOf: (d) => d.carIds.map(app.carNumber).join(', '),
                      );
                      if (d != null) await edit('driver', d.id);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.person_add_alt, size: 18),
                    label: Text(e.driver2Id == null ? 'Второй водитель' : 'Сменить второго'),
                    onPressed: () async {
                      final d = await showSearchPicker<Driver>(
                        context,
                        title: 'Второй водитель',
                        search: (q) => app.searchDrivers(q),
                        titleOf: (d) => titleCase(d.fullName),
                      );
                      if (d != null) await edit('driver2', d.id);
                    },
                  ),
                  if (e.driver2Id != null)
                    OutlinedButton(onPressed: () => edit('driver2', null), child: const Text('Убрать второго')),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.local_shipping_outlined, size: 18),
                    label: const Text('Сменить ТС'),
                    onPressed: () async {
                      final c = await showSearchPicker<Car>(
                        context,
                        title: 'ТС',
                        search: app.searchCars,
                        titleOf: (c) => c.number,
                        subtitleOf: (c) => app.carMarka(c.id),
                      );
                      if (c != null) await edit('number', c.id);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.business_outlined, size: 18),
                    label: const Text('Сменить подрядчика'),
                    onPressed: () async {
                      final c = await showSearchPicker<Contractor>(
                        context,
                        title: 'Подрядчик',
                        search: (q) => [
                          for (final c in app.contractors)
                            if (norm(c.title + c.inn).contains(norm(q))) c,
                        ].take(50).toList(),
                        titleOf: (c) => c.title,
                      );
                      if (c != null) await edit('pod', c.id);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.headset_mic_outlined, size: 18),
                    label: const Text('Диспетчер'),
                    onPressed: () async {
                      final n = await showDispatcherDialog(context, title: 'Диспетчер ПЛ ${e.numberPL}', setCurrent: false);
                      if (n != null && n != e.dispatcher) await edit('dispatcher', n);
                    },
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('edit-distance'),
                    icon: const Icon(Icons.straighten, size: 18),
                    label: const Text('Расстояние'),
                    onPressed: () async {
                      final v = await askValue(context, 'Расстояние, км', e.distance == null ? '' : num2text(e.distance));
                      if (v == null) return;
                      final d = v.isEmpty ? null : decimalForApi(v, maxDecimals: 2);
                      if (v.isNotEmpty && d == null) {
                        if (context.mounted) toast(context, 'Расстояние — число, например 120 или 120,5.', error: true);
                        return;
                      }
                      await edit('distance', d);
                    },
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('edit-tonn'),
                    icon: const Icon(Icons.scale_outlined, size: 18),
                    label: const Text('Тонны'),
                    onPressed: () async {
                      final v = await askValue(context, 'Кол-во тонн', num2text(e.tonn));
                      if (v == null) return;
                      final t = v.isEmpty ? null : decimalForApi(v);
                      if (v.isNotEmpty && t == null) {
                        if (context.mounted) toast(context, 'Тонны — число, например 40,5.', error: true);
                        return;
                      }
                      await edit('tonn', t);
                    },
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('edit-ttn'),
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: const Text('Номер ТТН'),
                    onPressed: () async {
                      final prefix = app.routeOf(e).ttnPrefix;
                      final day = e.loadingTime ?? e.issuedAt;
                      final v = await askValue(context, 'Номер ТТН', e.numberTN,
                          helper: prefix.isEmpty ? null : 'Число → ${ttnStart(prefix, day)}1234 (приставка маршрута и месяц)');
                      if (v == null) return;
                      await edit('numberTN', v.isEmpty ? null : formatTtn(v, prefix, day));
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.tag, size: 18),
                    label: const Text('Номер ПЛ'),
                    onPressed: () async {
                      final ctl = TextEditingController(text: e.numberPL);
                      final v = await showDialog<String>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Text('Номер ПЛ'),
                          content: SizedBox(
                            width: 360,
                            child: TextField(controller: ctl, autofocus: true, onSubmitted: (v) => Navigator.pop(c, v.trim())),
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
                            FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Сохранить')),
                          ],
                        ),
                      );
                      if (v == null || v.isEmpty || v == e.numberPL) return;
                      final dup = app.findByNumber(v, seasonId: e.seasonId);
                      if (dup != null && dup.uuid != e.uuid) {
                        if (context.mounted) toast(context, 'ПЛ $v уже есть в реестре этого сезона.', error: true);
                        return;
                      }
                      await edit('numberPL', v);
                    },
                  ),
                  if (e.sent)
                    OutlinedButton(
                      onPressed: () async {
                        if (await confirm(context, 'Снять отправку в город?', 'ПЛ ${e.numberPL} снова будет «сдан, не отправлен». В истории останется запись об отмене.')) {
                          app.sendToCity([e], cancel: true);
                        }
                      },
                      child: const Text('Снять отправку'),
                    ),
                  if (e.returned && !e.sent)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.local_shipping_outlined, size: 18),
                      label: const Text('Отправить в город'),
                      onPressed: () => showSendToCityDialog(context, [e]),
                    ),
                  if (e.returned)
                    OutlinedButton(
                      onPressed: () async {
                        if (await confirm(context, 'Снять отметку сдачи?', 'ПЛ ${e.numberPL} снова будет «на линии».')) {
                          await edit('dataSDPL', null);
                        }
                      },
                      child: const Text('Снять сдачу'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: C.bad),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Удалить ПЛ'),
          onPressed: () async {
            final ok = await confirm(
              context,
              'Удалить ПЛ ${e.numberPL}?',
              'ПЛ будет удалён здесь и на сайте${app.online ? '' : ' (без связи — как только она появится)'}. '
                  'Вернуть его можно будет только вводом заново. ПЛ, по которому уже заправлялись в ГСМ, сайт удалить не даст.',
              ok: 'Удалить',
              danger: true,
            );
            if (!ok || !context.mounted) return;
            app.deleteRegistry(e);
            Navigator.pop(context);
            toast(context, 'ПЛ ${e.numberPL} удалён');
          },
        ),
        TextButton.icon(
          icon: const Icon(Icons.print_outlined),
          label: const Text('Бланк ПЛ'),
          onPressed: () async {
            try {
              final path = await app.reprint(e);
              if (context.mounted) toast(context, 'Бланк сохранён: $path');
            } catch (err) {
              if (context.mounted) toast(context, errorText(err), error: true);
            }
          },
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Закрыть')),
      ],
    );
  }
}

/// Выбор маршрутов для фильтра реестра: поиск по коду и названию, несколько галочек сразу.
/// Возвращает выбранные коды (пусто — все маршруты) или null, если окно закрыли.
Future<Set<String>?> showRouteFilterDialog(BuildContext context, AppController app, Set<String> current, {int? season}) {
  // Маршруты из реестра (с числом ПЛ) и из «Настроек» — даже если по ним ещё нет ПЛ.
  final counts = <String, int>{};
  for (final e in app.registry) {
    if (e.marsh.isEmpty || (season != null && e.seasonId != season)) continue;
    counts[e.marsh] = (counts[e.marsh] ?? 0) + 1;
  }
  final names = <String, String>{};
  for (final r in app.routes) {
    if (r.marsh.trim().isEmpty) continue;
    counts.putIfAbsent(r.marsh.trim(), () => 0);
    names[r.marsh.trim()] = r.name;
  }
  return showDialog<Set<String>>(
    context: context,
    builder: (_) => _RouteFilterDialog(counts: counts, names: names, current: current, mine: app.currentRoute.marsh.trim()),
  );
}

class _RouteFilterDialog extends StatefulWidget {
  const _RouteFilterDialog({required this.counts, required this.names, required this.current, required this.mine});
  final Map<String, int> counts;
  final Map<String, String> names;
  final Set<String> current;
  final String mine;

  @override
  State<_RouteFilterDialog> createState() => _RouteFilterDialogState();
}

class _RouteFilterDialogState extends State<_RouteFilterDialog> {
  final search = TextEditingController();
  late final picked = {...widget.current};

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String _title(String code) {
    final n = widget.names[code];
    return n == null || n == code ? code : '$code — $n';
  }

  @override
  Widget build(BuildContext context) {
    final q = norm(search.text);
    final all = widget.counts.keys.toList()
      ..sort((a, b) {
        final c = widget.counts[b]!.compareTo(widget.counts[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
    final shown = [for (final m in all) if (q.isEmpty || norm(_title(m)).contains(q)) m];
    return AlertDialog(
      title: const Text('Маршруты'),
      content: SizedBox(
        width: 460,
        height: 460,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const ValueKey('route-search'),
            controller: search,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Поиск маршрута: код или название', prefixIcon: Icon(Icons.search)),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (widget.mine.isNotEmpty)
              ActionChip(
                label: Text('Только текущий «${_title(widget.mine)}»'),
                onPressed: () => Navigator.pop(context, {widget.mine}),
              ),
            TextButton(
              onPressed: shown.isEmpty ? null : () => setState(() => picked.addAll(shown)),
              child: Text(q.isEmpty ? 'Отметить все' : 'Отметить найденные'),
            ),
            TextButton(onPressed: picked.isEmpty ? null : () => setState(picked.clear), child: const Text('Снять все')),
          ]),
          const Divider(),
          Expanded(
            child: shown.isEmpty
                ? const EmptyNote('Маршрут не найден')
                : ListView(children: [
                    for (final m in shown)
                      CheckboxListTile(
                        dense: true,
                        value: picked.contains(m),
                        title: Text(_title(m)),
                        secondary: Text('${widget.counts[m]} ПЛ', style: const TextStyle(color: C.muted)),
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (v) => setState(() => v == true ? picked.add(m) : picked.remove(m)),
                      ),
                  ]),
          ),
          Text(picked.isEmpty ? 'Не отмечено ни одного — показываются все маршруты.' : 'Отмечено: ${picked.length}',
              style: const TextStyle(color: C.muted, fontSize: 12.5)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(context, picked), child: const Text('Показать')),
      ],
    );
  }
}

/// Окно с одним полем для правки значения ПЛ. null — отмена, '' — поле очистили.
Future<String?> askValue(BuildContext context, String title, String initial, {String? helper}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const ValueKey('ask-value'),
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(helperText: helper),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Сохранить')),
      ],
    ),
  );
}
