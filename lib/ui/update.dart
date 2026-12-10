import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/controller.dart';
import 'theme.dart';

/// Кнопка «Обновление» в шапке — видна, когда на сервере есть новая версия.
class UpdateButton extends StatelessWidget {
  const UpdateButton({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final u = app.update;
    if (u == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: FilledButton.tonalIcon(
        style: FilledButton.styleFrom(backgroundColor: C.goldSoft, foregroundColor: C.goldText),
        onPressed: () => showUpdateDialog(context),
        icon: const Icon(Icons.system_update_alt),
        label: Text(app.updateInstalling ? 'Обновление…' : 'Обновление ${u.version}'),
      ),
    );
  }
}

Future<void> showUpdateDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const UpdateDialog());

class UpdateDialog extends StatelessWidget {
  const UpdateDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final u = app.update;
    return AlertDialog(
      title: Text(u == null ? 'Обновлений нет' : 'Новая версия ${u.version}'),
      content: SizedBox(width: 520, child: u == null ? Text('Установлена последняя версия $appVersion.') : UpdateBody(app: app)),
      actions: [
        TextButton(
          onPressed: app.updateInstalling ? null : () => Navigator.pop(context),
          child: Text(u == null ? 'Закрыть' : 'Позже'),
        ),
        if (u != null)
          FilledButton.icon(
            onPressed: app.updateInstalling ? null : app.installUpdate,
            icon: const Icon(Icons.download),
            label: const Text('Обновить сейчас'),
          ),
      ],
    );
  }
}

/// Описание версии, ход загрузки и ошибка — общая часть окна и экрана обязательного обновления.
class UpdateBody extends StatelessWidget {
  const UpdateBody({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final u = app.update!;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Сейчас установлена версия $appVersion. Размер обновления ${(u.size / 1024 / 1024).toStringAsFixed(1)} МБ.',
          style: const TextStyle(color: C.muted)),
      if (u.notes.trim().isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text('Что нового', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: SingleChildScrollView(child: Text(u.notes)),
        ),
      ],
      const SizedBox(height: 12),
      const Text(
        'Программа скачает установщик, отправит очередь на сайт, закроется и через несколько секунд '
        'откроется уже новой версией. Реестр, настройки и неотправленная очередь сохранятся.',
        style: TextStyle(color: C.muted, fontSize: 13),
      ),
      if (app.updateInstalling) ...[
        const SizedBox(height: 14),
        LinearProgressIndicator(value: app.updateProgress),
        const SizedBox(height: 6),
        Text(
          (app.updateProgress ?? 0) >= 1 ? 'Запуск установки…' : 'Загрузка ${((app.updateProgress ?? 0) * 100).round()}%',
          style: const TextStyle(color: C.muted),
        ),
      ],
      if (app.updateError != null && !app.updateInstalling) ...[
        const SizedBox(height: 12),
        Text(app.updateError!, style: const TextStyle(color: C.bad, fontWeight: FontWeight.w600)),
      ],
    ]);
  }
}

/// Экран поверх программы, когда текущая версия ниже минимальной (сайт со старой версией работать не будет).
class RequiredUpdateOverlay extends StatelessWidget {
  const RequiredUpdateOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    return Material(
      color: Colors.black54,
      child: Center(
        child: Card(
          child: Container(
            width: 580,
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.system_update_alt, color: C.goldText, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Нужно обновить программу до версии ${app.update!.version}',
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                ),
              ]),
              const SizedBox(height: 8),
              const Text('Эта версия больше не поддерживается сервером. Обновление займёт минуту.'),
              const SizedBox(height: 12),
              UpdateBody(app: app),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: app.updateInstalling ? null : app.installUpdate,
                  icon: const Icon(Icons.download),
                  label: Text(app.updateError != null ? 'Повторить' : 'Обновить сейчас'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
