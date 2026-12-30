import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/local_waybills.dart';
import '../core/models.dart';
import '../core/platform.dart';
import 'contractors_page.dart';
import 'dispatcher_dialog.dart';
import 'people_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// «Легковые и спецтехника»: путевые листы на целый месяц. Бланк — Excel в папке, запись — в отдельном
/// реестре этого ПК; на сайт ничего не уходит. Машины — из ТС портала, люди — из «Водителей и машинистов».
class MonthlyPage extends StatefulWidget {
  const MonthlyPage({super.key});

  @override
  State<MonthlyPage> createState() => _MonthlyPageState();
}

class _MonthlyPageState extends State<MonthlyPage> {
  late final AppController app = context.read<AppController>();
  LocalKind kind = LocalKind.car;
  DateTime month = monthStart(DateTime.now());
  Car? car;
  LocalPerson? person1, person2;
  int? organizationId;
  final number = TextEditingController();
  final brand = TextEditingController();
  final carText = TextEditingController();
  late final mechanic = TextEditingController(text: app.localMechanic);
  final query = TextEditingController();

  /// Номер вписали руками — не заменять следующим по порядку.
  bool numberEdited = false;
  bool busy = false;

  @override
  void dispose() {
    for (final c in [number, brand, carText, mechanic, query]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _organization(AppController app) {
    if (app.organizations.containsKey(organizationId)) return organizationId;
    final own = app.organizations.values.where((o) => norm(o.name).contains('а-групп')).firstOrNull;
    return own?.id ?? app.currentRoute.organizationId ?? app.organizations.keys.firstOrNull;
  }

  void _setKind(LocalKind k) => setState(() {
        kind = k;
        car = null;
        person1 = person2 = null;
        brand.clear();
        carText.clear();
        numberEdited = false;
        month = monthStart(DateTime.now());
      });

  void _setCar(Car c) => setState(() {
        car = c;
        brand.text = app.carMarka(c.id);
        carText.text = app.localCarText(c);
        // На этот месяц ПЛ уже есть — сразу предложить следующий свободный.
        month = app.freeLocalMonth(kind, c.number, month);
      });

  Future<void> _pickCar() async {
    final c = await showSearchPicker<Car>(context,
        title: kind == LocalKind.car ? 'Легковой автомобиль' : 'Спецтехника',
        hint: 'Номер, бортовой № или марка',
        search: (q) => app.localCars(kind, q),
        titleOf: (c) => c.title,
        subtitleOf: (c) => [app.carMarka(c.id), app.models[c.modelId]?.name ?? ''].where((s) => s.isNotEmpty).join(' · '));
    if (c != null && mounted) _setCar(c);
  }

  Future<LocalPerson?> _pickPerson() => showSearchPicker<LocalPerson>(context,
      title: kind.person,
      hint: 'ФИО',
      search: (q) => [
            for (final p in app.localPeople)
              if (p.kind == kind && norm(p.name).contains(norm(q))) p,
          ],
      titleOf: (p) => p.name,
      subtitleOf: (p) => p.license.isEmpty ? '' : 'права ${p.license}');

  Future<void> _create() async {
    final c = car, p = person1;
    if (c == null) return toast(context, 'Выберите машину.', error: true);
    if (p == null) return toast(context, 'Выберите: ${kind.person.toLowerCase()}.', error: true);
    if (person2 != null && person2!.id == p.id) return toast(context, 'Машинист 1 и машинист 2 — один человек.', error: true);
    var who = app.dispatcher;
    if (who.isEmpty) {
      who = await showDispatcherDialog(context, title: 'Кто выдаёт путевой лист?') ?? '';
      if (who.isEmpty || !mounted) return;
    }
    final w = LocalWaybill(
      kind: kind,
      number: int.tryParse(number.text.trim()) ?? 0,
      month: month,
      brand: brand.text.trim(),
      regNumber: c.number,
      carText: carText.text.trim(),
      driver1: p,
      driver2: kind == LocalKind.spec ? person2 : null,
      organization: app.organizations[_organization(app)]?.fullText ?? '',
      mechanic: mechanic.text.trim(),
      dispatcher: who,
      createdAt: DateTime.now(),
    );
    final taken = [for (final m in w.months) if (app.localWaybillFor(kind, c.number, m) != null) m];
    if (taken.isNotEmpty) {
      final old = app.localWaybillFor(kind, c.number, taken.first)!;
      if (!await confirm(context, 'ПЛ на ${monthTitle(taken.first)} уже есть',
          '${c.number}: ${old.numberText}, ${old.people}. Создать ещё один?', ok: 'Создать')) {
        return;
      }
    }
    setState(() => busy = true);
    try {
      final saved = await app.createLocalWaybill(w);
      if (!mounted) return;
      toast(context, 'ПЛ ${saved.numberText} создан: ${saved.file}');
      setState(() {
        car = null;
        person1 = person2 = null;
        brand.clear();
        carText.clear();
        numberEdited = false;
        month = monthStart(DateTime.now());
      });
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    if (!numberEdited) number.text = '${app.nextLocalNumber(kind)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 520, child: SingleChildScrollView(child: _form(app))),
        const SizedBox(width: 18),
        Expanded(child: _registry(app)),
      ]),
    );
  }

  Widget _form(AppController app) {
    final now = monthStart(DateTime.now());
    final months = {for (var i = -2; i <= 12; i++) nextMonth(now, i), month}.toList()..sort();
    final n = int.tryParse(number.text.trim()) ?? 0;
    final numbers = [for (var i = 0; i < kind.copies; i++) '${kind.prefix}${n + i}'].join(' и ');
    final last = DateTime(month.year, month.month, daysInMonth(month));
    Widget person(String label, LocalPerson? value, ValueChanged<LocalPerson?> set, {bool optional = false}) => Row(children: [
          Expanded(
            child: PickerField(
              label: label,
              value: value?.name ?? '',
              icon: Icons.badge_outlined,
              onTap: () async {
                final p = await _pickPerson();
                if (p != null && mounted) setState(() => set(p));
              },
              onClear: optional && value != null ? () => setState(() => set(null)) : null,
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Новый: ${kind.person.toLowerCase()}',
            icon: const Icon(Icons.person_add_alt),
            onPressed: () async {
              final p = await showPersonDialog(context, kind: kind);
              if (p != null && p.kind == kind && mounted) setState(() => set(p));
            },
          ),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<LocalKind>(
        segments: [for (final k in LocalKind.values) ButtonSegment(value: k, label: Text(k == LocalKind.car ? 'Легковой' : 'Спецтехника'))],
        selected: {kind},
        showSelectedIcon: false,
        onSelectionChanged: (s) => _setKind(s.first),
      ),
      const SizedBox(height: 14),
      Panel(
        title: kind == LocalKind.car ? 'Путевой лист легкового' : 'Путевой лист спецтехники',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: PickerField(label: 'ТС с портала', value: car?.title ?? '', icon: Icons.local_shipping_outlined, onTap: _pickCar)),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Нет в списке — добавить ТС',
              icon: const Icon(Icons.add),
              onPressed: () => showCarDialog(context, null,
                  modelId: app.models.values.where((m) => kind.fits(m.name)).map((m) => m.id).firstOrNull),
            ),
          ]),
          const SizedBox(height: 12),
          if (kind == LocalKind.car)
            TextField(controller: brand, decoration: const InputDecoration(labelText: 'Марка, модель в бланке'))
          else
            TextField(
                controller: carText,
                decoration: const InputDecoration(
                    labelText: 'Марка и гос. номер в бланке', helperText: 'Можно поправить — программа запомнит для этой машины')),
          const SizedBox(height: 12),
          person(kind == LocalKind.car ? 'Водитель' : 'Машинист 1', person1, (p) => person1 = p),
          if (kind == LocalKind.spec) ...[
            const SizedBox(height: 12),
            person('Машинист 2 (если есть)', person2, (p) => person2 = p, optional: true),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<DateTime>(
                key: ValueKey('month-$month'),
                initialValue: month,
                isExpanded: true,
                decoration: InputDecoration(
                    labelText: 'Месяц',
                    helperText: kind == LocalKind.car
                        ? 'Второй экземпляр — ${monthTitle(nextMonth(month))}'
                        : '${date(month)} – ${date(last)}, ${daysInMonth(month)} ${plural(daysInMonth(month), 'день', 'дня', 'дней')}'),
                items: [for (final m in months) DropdownMenuItem(value: m, child: Text(monthTitle(m)))],
                onChanged: (v) => setState(() => month = v ?? month),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 170,
              child: TextField(
                key: const ValueKey('local-number'),
                controller: number,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: 'Номер', prefixText: kind.prefix, helperText: numbers),
                onChanged: (_) => setState(() => numberEdited = true),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          PickerField(
            label: 'Диспетчер (выдаёт ПЛ)',
            value: app.dispatcher,
            icon: Icons.headset_mic_outlined,
            onTap: () => showDispatcherDialog(context),
          ),
          const SizedBox(height: 12),
          TextField(controller: mechanic, decoration: const InputDecoration(labelText: 'Механик')),
          const SizedBox(height: 12),
          RefDropdown(
              key: ValueKey('local-org-${_organization(app)}'),
              label: 'Организация',
              items: app.organizations,
              value: _organization(app),
              onChanged: (v) => setState(() => organizationId = v)),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('create-local'),
            onPressed: busy ? null : _create,
            icon: const Icon(Icons.note_add_outlined),
            label: Text(busy ? 'Создание…' : 'Создать путевой лист'),
          ),
          const SizedBox(height: 8),
          Text('Файл — в папке путевых листов, подпапка «${kind.folder}». На сайт не отправляется.',
              style: const TextStyle(color: C.muted, fontSize: 12.5)),
        ]),
      ),
    ]);
  }

  Widget _registry(AppController app) {
    final q = norm(query.text);
    final list = [
      for (final w in app.localWaybills)
        if (w.kind == kind && (q.isEmpty || norm('${w.numberText} ${w.regNumber} ${w.carText} ${w.brand} ${w.people} ${w.monthText} ${w.dispatcher}').contains(q))) w,
    ];
    return Panel(
      title: 'Реестр: ${kind.folder.toLowerCase()}',
      trailing: Text('${list.length}', style: const TextStyle(color: C.muted)),
      fill: true,
      child: Column(children: [
        TextField(
          controller: query,
          decoration: const InputDecoration(hintText: 'Номер, машина, ФИО или месяц', prefixIcon: Icon(Icons.search)),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: list.isEmpty
              ? const EmptyNote('Путевых листов пока нет')
              : ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(),
                  itemBuilder: (_, i) {
                    final w = list[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${w.numberText} · ${w.monthText}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        w.kind == LocalKind.car ? '${w.brand} ${w.regNumber}'.trim() : w.carText,
                        w.people,
                        'выдал ${w.dispatcher.isEmpty ? '—' : w.dispatcher} ${dateTime(w.createdAt)}',
                      ].join(' · ')),
                      trailing: Wrap(children: [
                        IconButton(
                          tooltip: 'Бланк Excel ещё раз',
                          icon: const Icon(Icons.print_outlined),
                          onPressed: () async {
                            try {
                              final path = await app.reprintLocalWaybill(w);
                              if (mounted) toast(context, 'Бланк сохранён: $path');
                            } catch (e) {
                              if (mounted) toast(context, errorText(e), error: true);
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Открыть папку',
                          icon: const Icon(Icons.folder_open_outlined),
                          onPressed: () async => openFolder((await app.localFolder(w.kind)).path).catchError((_) {}),
                        ),
                        IconButton(
                          tooltip: 'Удалить из реестра',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (await confirm(context, 'Удалить ${w.numberText}?',
                                'Запись исчезнет из этого реестра. Файл Excel останется в папке.', ok: 'Удалить', danger: true)) {
                              app.deleteLocalWaybill(w);
                            }
                          },
                        ),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
