import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import '../core/format.dart';
import '../core/local_waybills.dart';
import 'theme.dart';
import 'widgets.dart';

/// «Водители и машинисты»: водители легковых и машинисты спецтехники для месячных ПЛ. Вносит диспетчер;
/// список хранится только на этом ПК (на сайте такого раздела пока нет).
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final query = TextEditingController();
  LocalKind? kind;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final q = norm(query.text);
    final list = [
      for (final p in app.localPeople)
        if ((kind == null || p.kind == kind) && (q.isEmpty || norm('${p.name} ${p.license} ${p.snils}').contains(q))) p,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Card(
        child: Column(children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 320,
                child: TextField(
                  controller: query,
                  decoration: const InputDecoration(hintText: 'ФИО, номер прав или СНИЛС', prefixIcon: Icon(Icons.search)),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SegmentedButton<LocalKind?>(
                segments: const [
                  ButtonSegment(value: null, label: Text('Все')),
                  ButtonSegment(value: LocalKind.car, label: Text('Водители легковых')),
                  ButtonSegment(value: LocalKind.spec, label: Text('Машинисты')),
                ],
                selected: {kind},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => kind = s.first),
              ),
              FilledButton.icon(
                key: const ValueKey('add-person'),
                onPressed: () => showPersonDialog(context, kind: kind ?? LocalKind.car),
                icon: const Icon(Icons.add),
                label: const Text('Добавить'),
              ),
              Text('Всего: ${list.length}', style: const TextStyle(color: C.muted)),
            ]),
          ),
          const Divider(),
          Expanded(
            child: list.isEmpty
                ? EmptyNote(app.localPeople.isEmpty ? 'Добавьте водителей и машинистов — они появятся в путевом листе' : 'Никого не найдено')
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) {
                      final p = list[i];
                      return ListTile(
                        title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text([
                          p.kind == LocalKind.car ? 'Водитель легкового' : 'Машинист',
                          if (p.license.isNotEmpty) 'права ${p.license}',
                          if (p.snils.isNotEmpty) 'СНИЛС ${p.snils}',
                        ].join(' · ')),
                        trailing: Wrap(children: [
                          IconButton(
                              tooltip: 'Изменить',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => showPersonDialog(context, kind: p.kind, person: p)),
                          IconButton(
                            tooltip: 'Удалить',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              if (await confirm(context, 'Удалить ${p.name}?', 'В уже созданных путевых листах фамилия останется.',
                                  ok: 'Удалить', danger: true)) {
                                app.deleteLocalPerson(p);
                              }
                            },
                          ),
                        ]),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}

/// Добавить или изменить водителя/машиниста. Возвращает сохранённую запись.
Future<LocalPerson?> showPersonDialog(BuildContext context, {required LocalKind kind, LocalPerson? person}) =>
    showDialog<LocalPerson>(context: context, builder: (_) => _PersonDialog(kind, person));

class _PersonDialog extends StatefulWidget {
  const _PersonDialog(this.kind, this.person);
  final LocalKind kind;
  final LocalPerson? person;

  @override
  State<_PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends State<_PersonDialog> {
  late LocalKind kind = widget.kind;
  late final name = TextEditingController(text: widget.person?.name ?? '');
  late final license = TextEditingController(text: widget.person?.license ?? '');
  late final snils = TextEditingController(text: widget.person?.snils ?? '');
  String? error;

  @override
  void dispose() {
    name.dispose();
    license.dispose();
    snils.dispose();
    super.dispose();
  }

  void _save() {
    final full = name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (full.split(' ').length < 2) {
      setState(() => error = 'Напишите фамилию, имя и отчество полностью.');
      return;
    }
    try {
      Navigator.pop(
          context,
          context.read<AppController>().saveLocalPerson(LocalPerson(
              id: widget.person?.id, kind: kind, name: titleCase(full), license: license.text.trim(), snils: snils.text.trim())));
    } catch (e) {
      setState(() => error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.person == null ? 'Новый водитель или машинист' : 'Изменить'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<LocalKind>(
              segments: const [
                ButtonSegment(value: LocalKind.car, label: Text('Водитель легкового')),
                ButtonSegment(value: LocalKind.spec, label: Text('Машинист')),
              ],
              selected: {kind},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => kind = s.first),
            ),
            const SizedBox(height: 14),
            TextField(
                key: const ValueKey('person-name'),
                controller: name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Фамилия, имя, отчество полностью'),
                onSubmitted: (_) => _save()),
            const SizedBox(height: 12),
            TextField(controller: license, decoration: const InputDecoration(labelText: 'Номер прав (необязательно)')),
            const SizedBox(height: 12),
            TextField(controller: snils, decoration: const InputDecoration(labelText: 'СНИЛС (необязательно)')),
            if (error != null) ...[
              const SizedBox(height: 12),
              Banner2(error!, color: C.bad, bg: C.badSoft, icon: Icons.error_outline),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
          FilledButton(key: const ValueKey('save-person'), onPressed: _save, child: const Text('Сохранить')),
        ],
      );
}
