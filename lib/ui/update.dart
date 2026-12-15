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
        icon: Icon(app.updateReady ? Icons.install_desktop : Icons.system_update_alt),
        label: Text(app.updateInstalling
            ? 'Установка…'
            : app.updateReady
                ? 'Установить ${u.version}'
                : app.updateDownloading || (app.updateProgress ?? 0) > 0
                    ? 'Обновление ${u.version}: ${((app.updateProgress ?? 0) * 100).floor()}%'
                    : 'Обновление ${u.version}'),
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
          child: Text(u == null ? 'Закрыть' : app.updateReady ? 'Позже' : 'Свернуть'),
        ),
        if (u != null) _InstallButton(app: app),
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
      Text(
        app.updateReady
            ? 'Обновление скачано. Нажмите «Установить», когда удобно: программа отправит очередь на сайт, '
                'закроется и примерно через минуту откроется новой версией. Реестр, настройки и очередь сохранятся.'
            : 'Обновление качается в фоне — окно можно свернуть и работать как обычно. Если связь оборвётся, '
                'загрузка продолжится с того же места. Когда всё скачается, кнопка вверху сменится на «Установить».',
        style: const TextStyle(color: C.muted, fontSize: 13),
      ),
      if (!app.updateReady && (app.updateDownloading || (app.updateProgress ?? 0) > 0)) ...[
        const SizedBox(height: 14),
        LinearProgressIndicator(value: app.updateProgress),
        const SizedBox(height: 6),
        Text(
          'Скачано ${_mb(app.updateGot)} из ${_mb(u.size)} МБ (${((app.updateProgress ?? 0) * 100).floor()}%)'
          '${app.updateDownloading ? '' : ' — пауза'}',
          style: const TextStyle(color: C.muted),
        ),
      ],
      if (app.updateInstalling) ...[
        const SizedBox(height: 14),
        const LinearProgressIndicator(),
        const SizedBox(height: 6),
        const Text('Запуск установки…', style: TextStyle(color: C.muted)),
      ],
      if (app.updateError != null && !app.updateInstalling && !app.updateReady) ...[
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
              Align(alignment: Alignment.centerRight, child: _InstallButton(app: app)),
            ]),
          ),
        ),
      ),
    );
  }
}

String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',');

/// «Установить» (скачано) / «Продолжить загрузку» (пауза после обрыва) / неактивная «Загрузка…».
class _InstallButton extends StatelessWidget {
  const _InstallButton({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    if (app.updateReady || app.updateInstalling) {
      return FilledButton.icon(
        onPressed: app.updateInstalling ? null : app.installUpdate,
        icon: const Icon(Icons.install_desktop),
        label: const Text('Установить'),
      );
    }
    return FilledButton.icon(
      onPressed: app.updateDownloading ? null : app.installUpdate,
      icon: const Icon(Icons.download),
      label: Text(app.updateDownloading ? 'Загрузка…' : (app.updateProgress ?? 0) > 0 ? 'Продолжить загрузку' : 'Скачать'),
    );
  }
}
