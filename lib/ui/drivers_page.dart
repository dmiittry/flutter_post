import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Список слева (поиск) + карточка справа. Общая раскладка для водителей, подрядчиков и ТС.
class MasterDetail<T> extends StatefulWidget {
  const MasterDetail({
    super.key,
    required this.items,
    required this.match,
    required this.titleOf,
    required this.subtitleOf,
    required this.detail,
    required this.idOf,
    required this.searchHint,
    this.onAdd,
    this.addLabel = 'Добавить',
    this.badgeOf,
    this.filters = const [],
    this.kind,
  });

  final List<T> items;
  final bool Function(T item, String q) match;
  final String Function(T item) titleOf;
  final String Function(T item) subtitleOf;
  final Widget Function(T item) detail;
  final int Function(T item) idOf;
  final String searchHint;
  final VoidCallback? onAdd;
  final String addLabel;
  final Widget? Function(T item)? badgeOf;

  /// Быстрые фильтры под поиском (например «С бортовым №»): выбирается один или ни одного.
  final List<(String, bool Function(T item))> filters;

  /// Какой справочник показан: по нему глобальный поиск в шапке открывает здесь запись.
  final RefKind? kind;

  @override
  State<MasterDetail<T>> createState() => _MasterDetailState<T>();
}

class _MasterDetailState<T> extends State<MasterDetail<T>> {
  final query = TextEditingController();
  int? selected;
  int? filter;
  late final AppController app = context.read<AppController>();

  @override
  void initState() {
    super.initState();
    app.openRef.addListener(_open);
  }

  @override
  void dispose() {
    app.openRef.removeListener(_open);
    query.dispose();
    super.dispose();
  }

  /// Глобальный поиск выбрал запись этого справочника — показать её.
  void _open() {
    final v = app.openRef.value;
    if (v == null || v.$1 != widget.kind || !mounted) return;
    setState(() {
      selected = v.$2;
      filter = null;
      query.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = query.text.trim();
    final f = filter == null || filter! >= widget.filters.length ? null : widget.filters[filter!].$2;
    final list = q.isEmpty && f == null
        ? widget.items
        : widget.items.where((x) => (q.isEmpty || widget.match(x, q)) && (f == null || f(x))).toList();
    final shown = list.take(400).toList();
    final current = widget.items.where((x) => widget.idOf(x) == selected).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 420,
          child: Card(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: query,
                      decoration: InputDecoration(hintText: widget.searchHint, prefixIcon: const Icon(Icons.search)),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (widget.onAdd != null) ...[
                    const SizedBox(width: 8),
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: C.gold, foregroundColor: C.ink),
                      tooltip: widget.addLabel,
                      onPressed: widget.onAdd,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ]),
              ),
              if (widget.filters.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  child: Wrap(spacing: 8, children: [
                    for (var i = 0; i < widget.filters.length; i++)
                      FilterChip(
                        label: Text(widget.filters[i].$1),
                        selected: filter == i,
                        onSelected: (v) => setState(() => filter = v ? i : null),
                      ),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      list.length > shown.length ? 'Показано ${shown.length} из ${list.length}' : 'Всего: ${list.length}',
                      style: const TextStyle(color: C.muted, fontSize: 13)),
                ),
              ),
              const Divider(),
              Expanded(
                child: shown.isEmpty
                    ? const EmptyNote('Ничего не найдено', icon: Icons.search_off)
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, i) {
                          final it = shown[i];
                          final id = widget.idOf(it);
                          return ListTile(
                            selected: id == selected,
                            selectedTileColor: C.goldTint,
                            selectedColor: C.ink,
                            dense: true,
                            title: Text(widget.titleOf(it), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(widget.subtitleOf(it), maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: widget.badgeOf?.call(it),
                            onTap: () => setState(() => selected = id),
                          );
                        },
                      ),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: current == null
              ? const Card(child: Center(child: EmptyNote('Выберите запись в списке слева', icon: Icons.touch_app_outlined)))
              : SingleChildScrollView(child: widget.detail(current)),
        ),
      ]),
    );
  }
}

/// Водители: поиск по ФИО, ВУ, телефону и номеру ТС; карточка с ПЛ водителя; добавление и правка на сайте.
class DriversPage extends StatelessWidget {
  const DriversPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return MasterDetail<Driver>(
      kind: RefKind.drivers,
      items: app.drivers,
      idOf: (d) => d.id,
      searchHint: 'ФИО, ВУ, телефон или номер ТС',
      match: (d, q) {
        final n = norm(q);
        return norm('${d.fullName} ${d.license} ${d.phone} ${d.snils}').contains(n) ||
            d.carIds.any((id) => normCar(app.carNumber(id)).contains(normCar(q)));
      },
      titleOf: (d) => titleCase(d.fullName),
      subtitleOf: (d) =>
          [d.carIds.map(app.carNumber).join(', '), app.contractorOfDriver(d)?.title ?? ''].where((s) => s.isNotEmpty).join(' · '),
      badgeOf: (d) => d.status == 'approved' || d.status.isEmpty
          ? null
          : Pill(d.statusText, color: d.rejected ? C.bad : C.warn, bg: d.rejected ? C.badSoft : C.warnSoft),
      addLabel: 'Новый водитель',
      onAdd: () => showDriverDialog(context, null),
      detail: (d) => _DriverCard(d),
    );
  }
}

class _DriverCard extends StatelessWidget {
  const _DriverCard(this.d);
  final Driver d;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final history = app.driverHistory(d.id);
    final j = d.data;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        title: titleCase(d.fullName),
        trailing: OutlinedButton.icon(
          onPressed: () => showDriverDialog(context, d),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Изменить'),
        ),
        child: Column(children: [
          InfoRow('Статус на сайте', d.statusText),
          InfoRow('Подрядчик', app.contractorOfDriver(d)?.title ?? ''),
          InfoRow('ТС', d.carIds.map((id) => '${app.carMarka(id)} ${app.carNumber(id)}'.trim()).join(', ')),
          InfoRow('Удостоверение', d.license),
          InfoRow('Дата выдачи ВУ', date(parseTime(j['vy_date']))),
          InfoRow('СНИЛС', d.snils),
          InfoRow('Телефон', [j['phone_1'], j['phone_2'], j['phone_3']].where((p) => '${p ?? ''}'.isNotEmpty).join(', ')),
          InfoRow('Дата рождения', date(parseTime(j['birth_date']))),
          InfoRow('Паспорт', '${j['series'] ?? ''} ${j['number'] ?? ''}'.trim()),
          InfoRow('Кем выдан', '${j['issued_by'] ?? ''} ${date(parseTime(j['issue_date']))}'.trim()),
          InfoRow('Прописка', '${j['registration'] ?? ''}'),
        ]),
      ),
      const SizedBox(height: 14),
      Panel(
        title: 'Путевые листы водителя',
        trailing: Text('${history.length}', style: const TextStyle(color: C.muted)),
        child: history.isEmpty
            ? const EmptyNote('ПЛ нет')
            : Column(children: [
                for (final e in history.take(50))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${e.numberPL} · ${date(e.issuedAt)} · ${app.carNumber(e.carId)}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([e.marsh, e.numberTN, e.tonn == null ? '' : '${num2text(e.tonn)} т']
                        .where((s) => s.isNotEmpty)
                        .join(' · ')),
                    trailing: StatusPill(e),
                  ),
              ]),
      ),
    ]);
  }
}

/// Добавить или изменить водителя (без связи — в очередь, уйдёт на сайт сам).
Future<void> showDriverDialog(BuildContext context, Driver? d) =>
    showDialog<void>(context: context, builder: (_) => _DriverDialog(d));

class _DriverDialog extends StatefulWidget {
  const _DriverDialog(this.d);
  final Driver? d;

  @override
  State<_DriverDialog> createState() => _DriverDialogState();
}

class _DriverDialogState extends State<_DriverDialog> {
  late final j = widget.d?.data ?? const <String, dynamic>{};
  late final name = TextEditingController(text: '${j['full_name'] ?? ''}');
  late final license = TextEditingController(text: '${j['driver_license'] ?? ''}');
  late final vyDate = TextEditingController(text: date(parseTime(j['vy_date'])));
  late final snils = TextEditingController(text: '${j['snils'] ?? ''}');
  late final phone = TextEditingController(text: '${j['phone_1'] ?? ''}');
  late final birth = TextEditingController(text: date(parseTime(j['birth_date'])));
  late final series = TextEditingController(text: '${j['series'] ?? ''}');
  late final number = TextEditingController(text: '${j['number'] ?? ''}');
  late final issuedBy = TextEditingController(text: '${j['issued_by'] ?? ''}');
  late final issueDate = TextEditingController(text: date(parseTime(j['issue_date'])));
  late final registration = TextEditingController(text: '${j['registration'] ?? ''}');
  late int? contractorId = widget.d?.contractorId;
  late List<int> carIds = [...?widget.d?.carIds];
  bool busy = false;
  String? error;

  String? _day(TextEditingController c) {
    final d = parseUserDate(c.text);
    return d == null ? null : apiDate(d);
  }

  String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Укажите ФИО.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await context.read<AppController>().saveDriver(widget.d?.id, {
        'full_name': name.text.trim(),
        'driver_license': _text(license),
        'vy_date': _day(vyDate),
        'snils': _text(snils),
        'phone_1': _text(phone),
        'birth_date': _day(birth),
        'series': _text(series),
        'number': _text(number),
        'issued_by': _text(issuedBy),
        'issue_date': _day(issueDate),
        'registration': _text(registration),
        'contractor': contractorId,
        'cars': carIds,
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    Widget row(List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: children[i])],
          ]),
        );
    return AlertDialog(
      title: Text(widget.d == null ? 'Новый водитель' : 'Водитель'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            row([TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'ФИО полностью'))]),
            row([
              TextField(controller: license, decoration: const InputDecoration(labelText: 'Номер ВУ')),
              DateInput(controller: vyDate, label: 'Дата выдачи ВУ'),
            ]),
            row([
              TextField(controller: snils, decoration: const InputDecoration(labelText: 'СНИЛС')),
              TextField(controller: phone, decoration: const InputDecoration(labelText: 'Телефон')),
            ]),
            row([
              PickerField(
                label: 'Подрядчик',
                value: app.contractorName(contractorId),
                onClear: () => setState(() => contractorId = null),
                onTap: () async {
                  final c = await showSearchPicker<Contractor>(context,
                      title: 'Подрядчик',
                      search: (q) => [for (final c in app.contractors) if (norm(c.title + c.inn).contains(norm(q))) c].take(50).toList(),
                      titleOf: (c) => c.title);
                  if (c != null) setState(() => contractorId = c.id);
                },
              ),
              DateInput(controller: birth, label: 'Дата рождения'),
            ]),
            const Text('Закреплённые ТС', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final id in carIds)
                InputChip(label: Text(app.carNumber(id)), onDeleted: () => setState(() => carIds.remove(id))),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('ТС'),
                onPressed: () async {
                  final c = await showSearchPicker<Car>(context,
                      title: 'ТС', search: app.searchCars, titleOf: (c) => c.number, subtitleOf: (c) => app.carMarka(c.id));
                  if (c != null && !carIds.contains(c.id)) setState(() => carIds.add(c.id));
                },
              ),
            ]),
            const SizedBox(height: 14),
            const Text('Паспорт', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            row([
              TextField(controller: series, decoration: const InputDecoration(labelText: 'Серия')),
              TextField(controller: number, decoration: const InputDecoration(labelText: 'Номер')),
              DateInput(controller: issueDate, label: 'Дата выдачи'),
            ]),
            row([TextField(controller: issuedBy, decoration: const InputDecoration(labelText: 'Кем выдан'))]),
            row([TextField(controller: registration, decoration: const InputDecoration(labelText: 'Прописка'))]),
            if (error != null) Banner2(error!, color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: busy ? null : _save, child: Text(busy ? 'Сохранение…' : 'Сохранить на сайте')),
      ],
    );
  }
}
