import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/platform.dart';
import 'dispatcher_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

const routeColors = [C.info, C.ok, C.bad, C.goldText, Color(0xFF7A5AA6), C.graphite];

/// Создание путевого листа: поиск водителя по ФИО или номеру ТС, второй водитель, маршрут,
/// номер ПЛ по порядку, бланк Excel и запись в реестр.
class WaybillPage extends StatefulWidget {
  const WaybillPage({super.key});

  /// Поле поиска водителя: в него встаёт курсор при открытии вкладки.
  static final searchFocus = FocusNode();

  @override
  State<WaybillPage> createState() => _WaybillPageState();
}

class _WaybillPageState extends State<WaybillPage> {
  late final AppController app = context.read<AppController>();

  final search1 = TextEditingController();
  final search2 = TextEditingController();
  final focus1 = WaybillPage.searchFocus;
  final focus2 = FocusNode();
  final number = TextEditingController();
  final dateFrom = TextEditingController();
  final dateTo = TextEditingController();
  final marsh = TextEditingController();
  final organization = TextEditingController();
  final customer = TextEditingController();
  final loading = TextEditingController();
  final unloading = TextEditingController();
  final cargo = TextEditingController();
  final distance = TextEditingController();

  Driver? driver;
  Driver? driver2;
  Car? car;
  Contractor? contractor;
  bool numberEdited = false;

  /// Пункты и груз этого ПЛ: из маршрута, но в «Данных рейса» можно выбрать другие на один раз —
  /// код маршрута и номер ПЛ тогда считаются по ним (маршрут в «Настройках» не меняется).
  int? lpId, upId, cargoId;

  /// Дата начала, которую поставила сама программа (не диспетчер): её можно обновить на сегодня.
  String? autoDate;
  bool busy = false;
  String status = '';
  String? routeKey;
  List<Driver> hits1 = [];
  List<Driver> hits2 = [];

  @override
  void initState() {
    super.initState();
    _applyRoute(app.currentRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => focus1.requestFocus());
  }

  @override
  void dispose() {
    for (final c in [search1, search2, number, dateFrom, dateTo, marsh, organization, customer, loading, unloading, cargo, distance]) {
      c.dispose();
    }
    focus2.dispose();
    super.dispose();
  }

  /// Маршрут → данные рейса и номер (как переключение кнопки маршрута в старой программе).
  /// Данные маршрута, с которыми заполнена форма: маршрут поправили в «Настройках» — форма обновится сразу,
  /// без переключения маршрута туда и обратно.
  String? routeSig;
  String _sig(RoutePreset r) => '${jsonEncode(r.toJson())}|${app.refsRevision}';

  void _applyRoute(RoutePreset r) {
    routeKey = r.key;
    final today = DateTime.now();
    dateFrom.text = autoDate = date(today);
    _applyRouteData(r);
    numberEdited = false;
    _refreshNumber(_eff(r));
  }

  /// Маршрут этого ПЛ: выбранный, с пунктами и грузом из «Данных рейса».
  RoutePreset _eff(RoutePreset r) {
    if (lpId == r.loadingPointId && upId == r.unloadingPointId && cargoId == r.cargoId) return r;
    final e = r.copy()
      ..loadingPointId = lpId
      ..unloadingPointId = upId
      ..cargoId = cargoId;
    app.applyRouteCode(e);
    return e;
  }

  bool _custom(RoutePreset r) => lpId != r.loadingPointId || upId != r.unloadingPointId || cargoId != r.cargoId;

  /// Пункт или груз выбрали в «Данных рейса»: тексты для бланка, код маршрута и номер — по ним.
  void _setPlaces(void Function() change) {
    final route = app.currentRoute;
    setState(() {
      change();
      loading.text = app.loadingPoints[lpId]?.name ?? '';
      unloading.text = app.unloadingPoints[upId]?.name ?? '';
      cargo.text = app.cargo[cargoId]?.name ?? '';
      final e = _eff(route);
      marsh.text = e.marsh;
      numberEdited = false;
      _refreshNumber(e);
    });
  }

  /// Начали искать водителя — дата начала снова «сегодня», если её ставила программа, а день сменился
  /// (программа открыта со вчера). Дату, введённую вручную, не трогаем.
  void _refreshDates() {
    final today = date(DateTime.now());
    if (dateFrom.text == today || dateFrom.text != autoDate) return;
    dateFrom.text = autoDate = today;
    final r = app.currentRoute;
    dateTo.text = date(DateTime.now().add(Duration(days: r.validityDays)));
    _refreshNumber(_eff(r));
  }

  /// Поля из маршрута (кроме даты начала и выбранного водителя).
  void _applyRouteData(RoutePreset r) {
    routeSig = _sig(r);
    final from = parseUserDate(dateFrom.text) ?? DateTime.now();
    dateTo.text = date(from.add(Duration(days: r.validityDays)));
    lpId = r.loadingPointId;
    upId = r.unloadingPointId;
    cargoId = r.cargoId;
    marsh.text = r.marsh;
    organization.text = app.routeOrganization(r);
    customer.text = app.routeCustomer(r);
    loading.text = app.routeLoading(r);
    unloading.text = app.routeUnloading(r);
    cargo.text = app.routeCargo(r);
    distance.text = r.distance;
  }

  void _refreshNumber(RoutePreset r) {
    if (!numberEdited) number.text = '${r.prefix}${app.nextNumber(r)}';
  }

  void _clear() {
    setState(() {
      driver = driver2 = null;
      car = null;
      contractor = null;
      search1.clear();
      search2.clear();
      hits1 = hits2 = [];
      status = '';
      _applyRoute(app.currentRoute);
    });
    focus1.requestFocus();
  }

  /// Водитель выбран: его ТС и подрядчик. Если искали по номеру ТС — берём именно эту машину.
  void _pickDriver(Driver d, String query) {
    final qc = normCar(query);
    Car? byQuery;
    for (final id in d.carIds) {
      final c = app.carById[id];
      if (c != null && qc.isNotEmpty && normCar(c.number).contains(qc)) byQuery = c;
    }
    final cars = [for (final id in d.carIds) ?app.carById[id]];
    setState(() {
      driver = d;
      car = byQuery ?? (cars.length == 1 ? cars.first : (cars.isEmpty ? null : cars.first));
      contractor = app.contractorOfDriver(d) ?? (car == null ? null : app.contractorOfCar(car!));
      search1.text = titleCase(d.fullName);
      hits1 = [];
      status = cars.length > 1 && byQuery == null
          ? 'У водителя ${cars.length} ТС — проверьте номер машины.'
          : 'Совпадение: ${titleCase(d.fullName)}';
    });
  }

  void _pickDriver2(Driver d) => setState(() {
        driver2 = d;
        search2.text = titleCase(d.fullName);
        hits2 = [];
      });

  Future<void> _create() async {
    final d = driver;
    if (d == null) {
      toast(context, 'Найдите водителя: ФИО или номер машины и Enter.', error: true);
      focus1.requestFocus();
      return;
    }
    final from = parseUserDate(dateFrom.text);
    final to = parseUserDate(dateTo.text);
    if (from == null || to == null) {
      toast(context, 'Проверьте даты срока действия.', error: true);
      return;
    }
    var who = app.dispatcher;
    if (who.isEmpty) {
      who = await showDispatcherDialog(context, title: 'Кто выдаёт путевой лист?') ?? '';
      if (who.isEmpty || !mounted) return;
    }
    final route = _eff(app.currentRoute);
    if (car != null) {
      final open = app.carHistory(car!.id).where((e) => !e.returned).toList();
      if (open.isNotEmpty &&
          !await confirm(context, 'ТС не сдало путёвку',
              'У ${car!.number} не сдан ПЛ ${open.first.numberPL} от ${date(open.first.issuedAt)}. Всё равно выдать новый?',
              ok: 'Выдать')) {
        return;
      }
    }
    setState(() {
      busy = true;
      status = 'Создание…';
    });
    try {
      final path = await app.createWaybill(WaybillDraft(
        route: route,
        numberPl: number.text,
        dateFrom: from,
        dateTo: to,
        driver: d,
        driver2: driver2,
        car: car,
        contractor: contractor,
        organization: organization.text,
        customer: customer.text,
        loadingPlace: loading.text,
        unloadingPlace: unloading.text,
        cargo: cargo.text,
        distance: distance.text,
        dispatcher: who,
        marsh: marsh.text,
      ));
      if (!mounted) return;
      final n = number.text;
      _clear();
      setState(() => status = 'ПЛ $n создан: $path');
      toast(context, 'ПЛ $n создан и записан в реестр.');
    } catch (e) {
      if (mounted) {
        setState(() => status = 'Ошибка: ${errorText(e)}');
        toast(context, errorText(e), error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final route = app.currentRoute;
    if (routeKey != route.key) {
      _applyRoute(route);
    } else {
      if (routeSig != _sig(route)) _applyRouteData(route);
      _refreshNumber(_eff(route));
    }
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): _create},
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 560, child: SingleChildScrollView(child: _form(app, route))),
          const SizedBox(width: 18),
          Expanded(child: _history(app)),
        ]),
      ),
    );
  }

  Widget _form(AppController app, RoutePreset base) {
    final route = _eff(base);
    final custom = _custom(base);
    final autoCode = app.routeCode(route).isNotEmpty;
    final season = app.seasons[app.routeSeasonId(route)]?.name;
    final openPl = car == null ? null : app.carHistory(car!.id).where((e) => !e.returned).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        title: 'Маршрут',
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in app.routes)
            ChoiceChip(
              label: Text(r.name),
              selected: r.key == base.key,
              selectedColor: routeColors[r.color % routeColors.length],
              labelStyle: TextStyle(
                  color: r.key == base.key ? Colors.white : C.ink, fontWeight: FontWeight.w700),
              onSelected: (_) => app.selectRoute(r.key),
            ),
        ]),
      ),
      const SizedBox(height: 14),
      Panel(
        title: 'Водитель',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: search1,
            focusNode: focus1,
            decoration: const InputDecoration(
                labelText: 'ФИО или номер машины', prefixIcon: Icon(Icons.search), helperText: 'Enter — выбрать первый вариант'),
            onChanged: (v) => setState(() {
              _refreshDates();
              hits1 = app.searchDrivers(v, limit: 8);
            }),
            onSubmitted: (v) {
              _refreshDates();
              final h = app.searchDrivers(v, limit: 8);
              if (h.isEmpty) {
                setState(() => status = 'Нет совпадений');
                focus1.requestFocus();
              } else {
                _pickDriver(h.first, v);
                focus2.requestFocus();
              }
            },
          ),
          _hits(hits1, (d) => _pickDriver(d, search1.text)),
          const SizedBox(height: 12),
          // Ключ: список совпадений над полем исчезает после Enter, и без ключа поле пересоздаётся —
          // курсор в нём, а набранное с клавиатуры не доходит.
          TextField(
            key: const ValueKey('driver2'),
            controller: search2,
            focusNode: focus2,
            decoration: InputDecoration(
              labelText: 'Второй водитель (если есть)',
              helperText: 'Enter — выбрать. Ctrl+Enter — выдать путевой лист',
              prefixIcon: const Icon(Icons.person_add_alt),
              suffixIcon: driver2 == null
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                            driver2 = null;
                            search2.clear();
                          })),
            ),
            onChanged: (v) => setState(() => hits2 = app.searchDrivers(v, limit: 8)),
            onSubmitted: (v) {
              final h = app.searchDrivers(v, limit: 8);
              if (h.isNotEmpty) _pickDriver2(h.first);
              focus2.requestFocus(); // курсор остаётся в форме — сразу Ctrl+Enter
            },
          ),
          _hits(hits2, _pickDriver2),
          if (driver != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: C.goldTint, borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                InfoRow('ФИО водителя', titleCase(driver!.fullName), bold: true),
                InfoRow('Удостоверение', driver!.license),
                InfoRow('СНИЛС', driver!.snils),
                if (driver2 != null) ...[
                  const Divider(),
                  InfoRow('Второй водитель', titleCase(driver2!.fullName), bold: true),
                  InfoRow('Удостоверение', driver2!.license),
                  InfoRow('СНИЛС', driver2!.snils),
                ],
              ]),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: PickerField(
                  label: 'Номер ТС',
                  value: car == null ? '' : '${car!.number}  ${app.carMarka(car!.id)}',
                  icon: Icons.local_shipping_outlined,
                  onTap: () async {
                    final c = await showSearchPicker<Car>(context,
                        title: 'ТС',
                        search: (q) => q.trim().isEmpty
                            ? [for (final id in driver!.carIds) ?app.carById[id]]
                            : app.searchCars(q),
                        titleOf: (c) => c.number,
                        subtitleOf: (c) => [app.carMarka(c.id), app.contractorOfCar(c)?.title ?? ''].where((s) => s.isNotEmpty).join(' · '));
                    if (c != null) setState(() => car = c);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PickerField(
                  label: 'Подрядчик',
                  value: contractor?.title ?? '',
                  icon: Icons.business_outlined,
                  onTap: () async {
                    final c = await showSearchPicker<Contractor>(context,
                        title: 'Подрядчик',
                        search: (q) => [for (final c in app.contractors) if (!c.rejected && norm(c.title + c.inn).contains(norm(q))) c].take(50).toList(),
                        titleOf: (c) => c.title,
                        subtitleOf: (c) => c.inn.isEmpty ? '' : 'ИНН ${c.inn}');
                    if (c != null) setState(() => contractor = c);
                  },
                ),
              ),
            ]),
            if (openPl != null) ...[
              const SizedBox(height: 10),
              Banner2('ТС не сдало ПЛ ${openPl.numberPL} от ${date(openPl.issuedAt)} (${app.driverName(openPl.driverId)})'),
            ],
          ],
        ]),
      ),
      const SizedBox(height: 14),
      Panel(
        title: 'Путевой лист',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: number,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                decoration: InputDecoration(
                  labelText: 'Номер ПЛ',
                  helperText: season == null ? 'Следующий по реестру' : 'Следующий в сезоне «$season»',
                  suffixIcon: numberEdited
                      ? IconButton(
                          tooltip: 'Вернуть номер по порядку',
                          icon: const Icon(Icons.restart_alt, size: 20),
                          onPressed: () => setState(() {
                                numberEdited = false;
                                _refreshNumber(_eff(route));
                              }))
                      : null,
                ),
                onChanged: (_) => numberEdited = true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: marsh,
                readOnly: autoCode,
                decoration: InputDecoration(
                  labelText: 'Маршрут в реестре',
                  helperText: custom
                      ? 'Пункты/груз не как в маршруте'
                      : autoCode
                          ? 'По буквам пунктов и груза'
                          : 'Выберите пункты и груз в «Настройках»',
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: DateInput(controller: dateFrom, label: 'Срок действия с')),
            const SizedBox(width: 10),
            Expanded(child: DateInput(controller: dateTo, label: 'по')),
          ]),
          const SizedBox(height: 12),
          PickerField(
            label: 'Диспетчер (выдаёт ПЛ)',
            value: app.dispatcher,
            icon: Icons.headset_mic_outlined,
            onTap: () => showDispatcherDialog(context),
          ),
          const SizedBox(height: 6),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Данные рейса для бланка', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              [loading.text, unloading.text, cargo.text].where((s) => s.isNotEmpty).join(' → ').ifEmpty('Заполните маршрут в «Настройках»') +
                  (custom ? ' · не как в маршруте' : ''),
              style: TextStyle(color: custom ? C.warn : C.muted, fontWeight: custom ? FontWeight.w700 : null),
            ),
            childrenPadding: const EdgeInsets.only(bottom: 8),
            children: [
              if (custom)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Banner2(
                    'Пункты или груз выбраны на этот ПЛ: маршрут ${route.marsh.ifEmpty('—')}, номер по нему. Маршрут в «Настройках» не изменён.',
                    action: TextButton(onPressed: () => _setPlaces(() {
                          lpId = base.loadingPointId;
                          upId = base.unloadingPointId;
                          cargoId = base.cargoId;
                        }), child: const Text('Как в маршруте')),
                  ),
                ),
              TextField(controller: organization, maxLines: 2, decoration: const InputDecoration(labelText: 'Организация (с реквизитами)')),
              const SizedBox(height: 10),
              TextField(controller: customer, decoration: const InputDecoration(labelText: 'Заказчик')),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: RefDropdown(
                        key: ValueKey('wb-lp-$lpId'),
                        label: 'Пункт погрузки',
                        text: withLetter,
                        items: app.loadingPoints,
                        value: lpId,
                        onChanged: (v) => _setPlaces(() => lpId = v))),
                const SizedBox(width: 10),
                Expanded(
                    child: RefDropdown(
                        key: ValueKey('wb-up-$upId'),
                        label: 'Пункт разгрузки',
                        text: withLetter,
                        items: app.unloadingPoints,
                        value: upId,
                        onChanged: (v) => _setPlaces(() => upId = v))),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: RefDropdown(
                        key: ValueKey('wb-cg-$cargoId'),
                        label: 'Груз',
                        text: withLetter,
                        items: app.cargo,
                        value: cargoId,
                        onChanged: (v) => _setPlaces(() => cargoId = v))),
                const SizedBox(width: 10),
                SizedBox(
                    width: 140,
                    child: TextField(
                        controller: distance,
                        inputFormatters: [decimalFormatter],
                        decoration: const InputDecoration(labelText: 'Расстояние, км'))),
              ]),
            ],
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : _create,
                icon: const Icon(Icons.note_add_outlined),
                label: Text(busy ? 'Создание…' : 'Создать путевой лист'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(onPressed: busy ? null : _clear, child: const Text('Очистить')),
          ]),
          const SizedBox(height: 6),
          const Text('Ctrl+Enter — создать. Бланк сохраняется в папку из «Настроек» и открывается в Excel.',
              style: TextStyle(color: C.muted, fontSize: 12.5)),
          if (status.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(status, style: TextStyle(color: status.startsWith('Ошибка') ? C.bad : C.muted, fontWeight: FontWeight.w600)),
          ],
        ]),
      ),
    ]);
  }

  Widget _hits(List<Driver> hits, void Function(Driver) pick) {
    if (hits.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        for (final d in hits)
          ListTile(
            dense: true,
            title: Text(titleCase(d.fullName), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text([
              d.carIds.map(app.carNumber).join(', '),
              app.contractorOfDriver(d)?.title ?? '',
              if (d.status != 'approved' && d.status.isNotEmpty) d.statusText,
            ].where((s) => s.isNotEmpty).join(' · ')),
            onTap: () => pick(d),
          ),
      ]),
    );
  }

  /// Правая колонка: ПЛ выбранного ТС (все) или последние 20 ПЛ реестра.
  Widget _history(AppController app) {
    final list = car != null ? app.carHistory(car!.id) : app.registry.take(20).toList();
    return Panel(
      title: car != null ? 'История ТС ${car!.number}' : 'Последние ПЛ',
      trailing: Tooltip(
        message: 'Двойной щелчок по ПЛ — открыть в реестре для правки',
        child: Text('${list.length}', style: const TextStyle(color: C.muted)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      fill: true,
      child: list.isEmpty
            ? const EmptyNote('ПЛ пока нет')
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (_, i) {
                  final e = list[i];
                  // Двойной щелчок — ПЛ открывается на вкладке «Реестр ПЛ» в приёме: ТТН, дни, тонны, карточка.
                  return InkWell(
                    onDoubleTap: () => app.openInRegistry.value = e,
                    child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Row(children: [
                      Text(e.numberPL, style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(width: 8),
                      Text(date(e.issuedAt), style: const TextStyle(color: C.muted)),
                      const Spacer(),
                      StatusPill(e),
                    ]),
                    subtitle: Text([
                      titleCase(app.driverName(e.driverId)),
                      if (e.driver2Id != null) titleCase(app.driverName(e.driver2Id)),
                      app.contractorName(e.contractorId),
                      '${app.carMarka(e.carId)} ${app.carNumber(e.carId)}'.trim(),
                      e.marsh,
                    ].where((s) => s.isNotEmpty).join(' · ')),
                    ),
                  );
                },
              ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Открыть папку с путевыми листами.
Future<void> openOutput(BuildContext context) async {
  final app = context.read<AppController>();
  try {
    await openFolder(await app.outputDir());
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}
