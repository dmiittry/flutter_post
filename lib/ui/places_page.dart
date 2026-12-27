import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/controller.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'drivers_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// «Пункты и грузы»: места погрузки, разгрузки и виды груза — как на сайте. Добавить и изменить
/// (буква пункта или груза входит в код маршрута и номер ПЛ: ПТ-Р-1). Без связи — в очередь.
class PlacesPage extends StatefulWidget {
  const PlacesPage({super.key});

  @override
  State<PlacesPage> createState() => _PlacesPageState();
}

const _kinds = [RefKind.loadingPoints, RefKind.unloadingPoints, RefKind.cargo];

String placeKindTitle(RefKind k) => switch (k) {
      RefKind.loadingPoints => 'Пункты погрузки',
      RefKind.unloadingPoints => 'Пункты разгрузки',
      _ => 'Виды груза',
    };

String _one(RefKind k) => switch (k) {
      RefKind.loadingPoints => 'Пункт погрузки',
      RefKind.unloadingPoints => 'Пункт разгрузки',
      _ => 'Вид груза',
    };

class _PlacesPageState extends State<PlacesPage> {
  RefKind kind = RefKind.loadingPoints;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final items = (switch (kind) {
      RefKind.loadingPoints => app.loadingPoints,
      RefKind.unloadingPoints => app.unloadingPoints,
      _ => app.cargo,
    })
        .values
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
        child: SegmentedButton<RefKind>(
          segments: [for (final k in _kinds) ButtonSegment(value: k, label: Text(placeKindTitle(k)))],
          selected: {kind},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => kind = s.first),
        ),
      ),
      Expanded(
        child: MasterDetail<Ref>(
          key: ValueKey(kind),
          kind: kind,
          items: items,
          idOf: (r) => r.id,
          searchHint: 'Название или буква',
          match: (r, q) => norm('${r.name} ${r.shortName}').contains(norm(q)),
          titleOf: (r) => r.shortName.isEmpty ? r.name : '${r.name} (${r.shortName})',
          subtitleOf: (r) => r.shortName.isEmpty ? 'Буква не задана — код маршрута по первой заглавной' : 'Буква ${r.shortName}',
          badgeOf: (r) => r.data['_pending'] == true ? const Pill('Ждёт связи', color: C.info, bg: C.infoSoft) : null,
          addLabel: 'Добавить: ${_one(kind).toLowerCase()}',
          onAdd: () => showPlaceDialog(context, kind, null),
          detail: (r) => _PlaceCard(kind, r),
        ),
      ),
    ]);
  }
}

class _PlaceCard extends StatelessWidget {
  const _PlaceCard(this.kind, this.r);
  final RefKind kind;
  final Ref r;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final routes = [
      for (final x in app.routes)
        if (switch (kind) {
          RefKind.loadingPoints => x.loadingPointId == r.id,
          RefKind.unloadingPoints => x.unloadingPointId == r.id,
          _ => x.cargoId == r.id,
        })
          x.name,
    ];
    return Panel(
      title: r.name,
      trailing: OutlinedButton.icon(
        onPressed: () => showPlaceDialog(context, kind, r),
        icon: const Icon(Icons.edit_outlined, size: 18),
        label: const Text('Изменить'),
      ),
      child: Column(children: [
        InfoRow(_one(kind), r.name, bold: true),
        InfoRow('Буква', r.shortName),
        if (kind == RefKind.cargo) InfoRow('Учитывать километраж', r.data['account_for_distance'] == false ? 'нет' : 'да'),
        InfoRow('В маршрутах', routes.join(', ')),
        InfoRow('ПЛ в реестре', '${app.registryUsing(kind, r.id)}'),
        InfoRow('На сайте', r.id > 0 ? 'запись №${r.id}' : 'ещё не отправлено — уйдёт при связи'),
      ]),
    );
  }
}

Future<void> showPlaceDialog(BuildContext context, RefKind kind, Ref? r) =>
    showDialog<void>(context: context, builder: (_) => _PlaceDialog(kind, r));

class _PlaceDialog extends StatefulWidget {
  const _PlaceDialog(this.kind, this.r);
  final RefKind kind;
  final Ref? r;

  @override
  State<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends State<_PlaceDialog> {
  late final name = TextEditingController(text: widget.r?.name ?? '');
  late final letter = TextEditingController(text: widget.r?.shortName ?? '');
  late bool distance = widget.r?.data['account_for_distance'] != false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    letter.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Укажите название.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await context.read<AppController>().saveRef(widget.kind, widget.r?.id, {
        'name': name.text.trim(),
        'short_name': letter.text.trim().toUpperCase(),
        if (widget.kind == RefKind.cargo) 'account_for_distance': distance,
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = e is ApiError ? e.message : errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.r == null ? 'Новый: ${_one(widget.kind).toLowerCase()}' : _one(widget.kind)),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const ValueKey('place-name'),
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Название'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('place-letter'),
            controller: letter,
            maxLength: 3,
            decoration: const InputDecoration(
              labelText: 'Буква',
              helperText: 'Входит в код маршрута и номер ПЛ: Прогноз (П) + Тополиная (Т) + Руда (Р) → ПТ-Р-1',
              helperMaxLines: 2,
            ),
          ),
          if (widget.kind == RefKind.cargo)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Учитывать километраж'),
              value: distance,
              onChanged: (v) => setState(() => distance = v),
            ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Banner2(error!, color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: busy ? null : _save, child: Text(busy ? 'Сохранение…' : 'Сохранить')),
      ],
    );
  }
}
