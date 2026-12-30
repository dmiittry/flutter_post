import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'drivers_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Подрядчики: поиск, карточка с водителями, ТС и ПЛ; добавление и правка на сайте.
class ContractorsPage extends StatelessWidget {
  const ContractorsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return MasterDetail<Contractor>(
      kind: RefKind.contractors,
      items: app.contractors,
      idOf: (c) => c.id,
      searchHint: 'Название, ИНН, директор, телефон',
      match: (c, q) => norm('${c.title} ${c.fullOrgName} ${c.inn} ${c.director} ${c.phone}').contains(norm(q)),
      titleOf: (c) => c.title,
      subtitleOf: (c) => [
        if (c.inn.isNotEmpty) 'ИНН ${c.inn}',
        '${c.driverIds.length} вод.',
        '${c.carIds.length} ТС',
      ].join(' · '),
      badgeOf: (c) => c.rejected ? const Pill('Отклонён', color: C.bad, bg: C.badSoft) : null,
      addLabel: 'Новый подрядчик',
      onAdd: () => showContractorDialog(context, null),
      detail: (c) => _ContractorCard(c),
    );
  }
}

class _ContractorCard extends StatelessWidget {
  const _ContractorCard(this.c);
  final Contractor c;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final driverIds = {...c.driverIds, for (final d in app.drivers) if (d.contractorId == c.id) d.id};
    final history = app.contractorHistory(c.id);
    final open = history.where((e) => !e.returned).length;
    final j = c.data;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        title: c.title,
        trailing: OutlinedButton.icon(
          onPressed: () => showContractorDialog(context, c),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Изменить'),
        ),
        child: Column(children: [
          InfoRow('Тип', c.type == 'LLC' ? 'ООО' : 'ИП'),
          InfoRow('Полное наименование', c.fullOrgName),
          InfoRow('Директор', c.director),
          InfoRow('ИНН / ОГРН', [c.inn, c.ogrn].where((s) => s.isNotEmpty).join(' / ')),
          InfoRow('КПП', '${j['kpp'] ?? ''}'),
          InfoRow('Телефон', [j['phone1'], j['phone2'], j['phone3']].where((p) => '${p ?? ''}'.isNotEmpty).join(', ')),
          InfoRow('Почта', '${j['email'] ?? ''}'),
          InfoRow('Юр. адрес', '${j['legal_address'] ?? ''}'),
          InfoRow('ПЛ', '${history.length}, на линии: $open'),
        ]),
      ),
      const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Panel(
            title: 'Водители (${driverIds.length})',
            child: driverIds.isEmpty
                ? const EmptyNote('Нет водителей')
                : Column(children: [
                    for (final id in driverIds)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(titleCase(app.driverName(id)), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(app.driverById[id]?.carIds.map(app.carNumber).join(', ') ?? ''),
                      ),
                  ]),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Panel(
            title: 'ТС (${c.carIds.length})',
            child: c.carIds.isEmpty
                ? const EmptyNote('Нет ТС')
                : Column(children: [
                    for (final id in c.carIds)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(app.carNumber(id), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(app.carMarka(id)),
                      ),
                  ]),
          ),
        ),
      ]),
    ]);
  }
}

Future<void> showContractorDialog(BuildContext context, Contractor? c) =>
    showDialog<void>(context: context, builder: (_) => _ContractorDialog(c));

class _ContractorDialog extends StatefulWidget {
  const _ContractorDialog(this.c);
  final Contractor? c;

  @override
  State<_ContractorDialog> createState() => _ContractorDialogState();
}

class _ContractorDialogState extends State<_ContractorDialog> {
  late final j = widget.c?.data ?? const <String, dynamic>{};
  late String type = '${j['contractor_type'] ?? 'IE'}';
  late final orgName = TextEditingController(text: '${j['org_name'] ?? ''}');
  late final fullOrgName = TextEditingController(text: '${j['full_org_name'] ?? ''}');
  late final director = TextEditingController(text: '${j['full_name'] ?? ''}');
  late final inn = TextEditingController(text: '${j['inn'] ?? ''}');
  late final ogrn = TextEditingController(text: '${j['ogrn'] ?? ''}');
  late final kpp = TextEditingController(text: '${j['kpp'] ?? ''}');
  late final phone = TextEditingController(text: '${j['phone1'] ?? ''}');
  late final email = TextEditingController(text: '${j['email'] ?? ''}');
  late final address = TextEditingController(text: '${j['legal_address'] ?? ''}');
  late List<int> driverIds = [...?widget.c?.driverIds];
  late List<int> carIds = [...?widget.c?.carIds];
  bool busy = false;
  String? error;

  Future<void> _save() async {
    if (orgName.text.trim().isEmpty) {
      setState(() => error = 'Укажите название.');
      return;
    }
    // На сайте ИНН и почта уникальны: у нового подрядчика пустые значения совпадут с чужими.
    if (widget.c == null && (inn.text.trim().isEmpty || email.text.trim().isEmpty)) {
      setState(() => error = 'Для нового подрядчика нужны ИНН и электронная почта.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await context.read<AppController>().saveContractor(widget.c?.id, {
        'contractor_type': type,
        'org_name': orgName.text.trim(),
        'full_org_name': fullOrgName.text.trim(),
        'full_name': director.text.trim(),
        'inn': inn.text.trim(),
        'ogrn': ogrn.text.trim(),
        'kpp': kpp.text.trim().isEmpty ? null : kpp.text.trim(),
        'phone1': phone.text.trim(),
        'email': email.text.trim(),
        'legal_address': address.text.trim().isEmpty ? null : address.text.trim(),
        'drivers': driverIds,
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
      title: Text(widget.c == null ? 'Новый подрядчик' : 'Подрядчик'),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'IE', label: Text('ИП')), ButtonSegment(value: 'LLC', label: Text('ООО'))],
                selected: {type},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => type = s.first),
              ),
            ),
            row([
              TextField(controller: orgName, autofocus: true, decoration: const InputDecoration(labelText: 'Краткое название')),
              TextField(controller: director, decoration: const InputDecoration(labelText: 'ФИО директора')),
            ]),
            row([TextField(controller: fullOrgName, decoration: const InputDecoration(labelText: 'Полное наименование'))]),
            row([
              TextField(controller: inn, decoration: const InputDecoration(labelText: 'ИНН')),
              TextField(controller: ogrn, decoration: const InputDecoration(labelText: 'ОГРН / ОГРНИП')),
              TextField(controller: kpp, decoration: const InputDecoration(labelText: 'КПП')),
            ]),
            row([
              TextField(controller: phone, decoration: const InputDecoration(labelText: 'Телефон')),
              TextField(controller: email, decoration: const InputDecoration(labelText: 'Электронная почта')),
            ]),
            row([TextField(controller: address, decoration: const InputDecoration(labelText: 'Юридический адрес'))]),
            const Text('Водители', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final id in driverIds)
                InputChip(label: Text(titleCase(app.driverName(id))), onDeleted: () => setState(() => driverIds.remove(id))),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('Водитель'),
                onPressed: () async {
                  final d = await showSearchPicker<Driver>(context,
                      title: 'Водитель', search: (q) => app.searchDrivers(q, includeRejected: true), titleOf: (d) => titleCase(d.fullName));
                  if (d != null && !driverIds.contains(d.id)) setState(() => driverIds.add(d.id));
                },
              ),
            ]),
            const SizedBox(height: 12),
            const Text('ТС', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final id in carIds) InputChip(label: Text(app.carNumber(id)), onDeleted: () => setState(() => carIds.remove(id))),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('ТС'),
                onPressed: () async {
                  final c = await showSearchPicker<Car>(context,
                      title: 'ТС', search: app.searchCars, titleOf: (c) => c.title, subtitleOf: (c) => app.carMarka(c.id));
                  if (c != null && !carIds.contains(c.id)) setState(() => carIds.add(c.id));
                },
              ),
            ]),
            const SizedBox(height: 12),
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

/// ТС: поиск по номеру, водители и ПЛ машины; добавление и правка на сайте.
class CarsPage extends StatelessWidget {
  const CarsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return MasterDetail<Car>(
      items: app.cars,
      idOf: (c) => c.id,
      searchHint: 'Номер ТС, прицепа или бортовой №',
      match: (c, q) =>
          normCar('${c.number} ${c.trailer}').contains(normCar(q)) ||
          (c.board.isNotEmpty && normCar(c.board).startsWith(normCar(q))) ||
          norm(app.carMarka(c.id)).contains(norm(q)),
      titleOf: (c) => c.title,
      filters: [
        ('С бортовым №', (c) => c.board.isNotEmpty),
        ('Без бортового №', (c) => c.board.isEmpty),
      ],
      kind: RefKind.cars,
      subtitleOf: (c) => [app.carMarka(c.id), app.contractorOfCar(c)?.title ?? ''].where((s) => s.isNotEmpty).join(' · '),
      addLabel: 'Новое ТС',
      onAdd: () => showCarDialog(context, null),
      detail: (c) => _CarCard(c),
    );
  }
}

class _CarCard extends StatelessWidget {
  const _CarCard(this.c);
  final Car c;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final history = app.carHistory(c.id);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        title: c.title,
        trailing: OutlinedButton.icon(
          onPressed: () => showCarDialog(context, c),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Изменить'),
        ),
        child: Column(children: [
          InfoRow('Бортовой номер', c.board),
          InfoRow('Марка', app.carMarka(c.id)),
          InfoRow('Вид ТС', app.models[c.modelId]?.name ?? ''),
          InfoRow('Прицеп', c.trailer),
          InfoRow('VIN', c.vin),
          InfoRow('Подрядчик', app.contractorOfCar(c)?.title ?? ''),
          InfoRow('Водители', app.driversOfCar(c.id).map((d) => titleCase(d.fullName)).join(', ')),
        ]),
      ),
      const SizedBox(height: 14),
      Panel(
        title: 'Путевые листы ТС',
        trailing: Text('${history.length}', style: const TextStyle(color: C.muted)),
        child: history.isEmpty
            ? const EmptyNote('ПЛ нет')
            : Column(children: [
                for (final e in history.take(50))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${e.numberPL} · ${date(e.issuedAt)} · ${titleCase(app.driverName(e.driverId))}',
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

/// [modelId] — вид ТС для новой машины (например «Легковой»).
Future<void> showCarDialog(BuildContext context, Car? c, {int? modelId}) =>
    showDialog<void>(context: context, builder: (_) => _CarDialog(c, modelId));

class _CarDialog extends StatefulWidget {
  const _CarDialog(this.c, [this.modelId]);
  final Car? c;
  final int? modelId;

  @override
  State<_CarDialog> createState() => _CarDialogState();
}

class _CarDialogState extends State<_CarDialog> {
  late final number = TextEditingController(text: widget.c?.number ?? '');
  late final trailer = TextEditingController(text: widget.c?.trailer ?? '');
  late final vin = TextEditingController(text: widget.c?.vin ?? '');
  late final board = TextEditingController(text: widget.c?.board ?? '');
  late int? markaId = widget.c?.markaId;
  late int? modelId = widget.c?.modelId ?? widget.modelId;
  bool busy = false;
  String? error;

  Future<void> _save() async {
    if (number.text.trim().isEmpty || markaId == null || modelId == null) {
      setState(() => error = 'Укажите номер, марку и вид ТС.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await context.read<AppController>().saveCar(widget.c?.id, {
        'number': number.text.trim().toUpperCase().replaceAll(' ', ''),
        'number_pr': trailer.text.trim().isEmpty ? null : trailer.text.trim().toUpperCase(),
        'vin_number': vin.text.trim().isEmpty ? null : vin.text.trim().toUpperCase(),
        'board_number': board.text.trim(),
        'marka': markaId,
        'model': modelId,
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
    return AlertDialog(
      title: Text(widget.c == null ? 'Новое ТС' : 'ТС ${widget.c!.number}'),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: number, autofocus: true, decoration: const InputDecoration(labelText: 'Госномер (Н144НО14)')),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: RefDropdown(label: 'Марка', items: app.markas, value: markaId, onChanged: (v) => setState(() => markaId = v))),
            const SizedBox(width: 10),
            Expanded(child: RefDropdown(label: 'Вид ТС', items: app.models, value: modelId, onChanged: (v) => setState(() => modelId = v))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: trailer, decoration: const InputDecoration(labelText: 'Номер прицепа'))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: vin, decoration: const InputDecoration(labelText: 'VIN'))),
            const SizedBox(width: 10),
            SizedBox(
                width: 140,
                child: TextField(
                    key: const ValueKey('car-board'),
                    controller: board,
                    decoration: const InputDecoration(labelText: 'Бортовой №'))),
          ]),
          if (error != null) ...[
            const SizedBox(height: 12),
            Banner2(error!, color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: busy ? null : _save, child: Text(busy ? 'Сохранение…' : 'Сохранить на сайте')),
      ],
    );
  }
}
