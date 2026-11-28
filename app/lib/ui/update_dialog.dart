import 'package:material_ui/material_ui.dart';

import '../update/update_service.dart';

/// Вікно оновлення, як у «Рейсі»: щойно з'являється нова збірка, застосунок
/// сам пропонує оновитися. «Оновити» завантажує файл тут же, з поступом,
/// і відкриває системне встановлення Android — лишається натиснути «Встановити».
/// Нічого видаляти чи шукати в браузері не треба. Вікно закривається саме,
/// коли Android показав своє.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.updates});

  final UpdateService updates;

  /// Показує вікно поверх будь-якого екрана застосунку.
  static Future<void> show(BuildContext context, UpdateService updates) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => UpdateDialog(updates: updates),
    );
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.updates.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.updates.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final stage = widget.updates.stage;
    // Відкрито системне встановлення або оновлення вже не потрібне.
    if (stage == UpdateStage.installing || stage == UpdateStage.none) {
      _close();
      return;
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _close() {
    if (_closed || !mounted) {
      return;
    }
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final updates = widget.updates;
    final code = updates.newCode;
    final progress = updates.progress;
    final theme = Theme.of(context);

    final (String title, Widget content, List<Widget> actions) = switch (updates.stage) {
      UpdateStage.downloading => (
        'Завантажую оновлення',
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: progress, key: const Key('update-progress')),
            const SizedBox(height: 12),
            Text(
              progress == null
                  ? 'Ще трохи. Потім оновлення встановиться поверх.'
                  : '${(progress * 100).round()} %. Потім оновлення встановиться поверх.',
            ),
          ],
        ),
        [
          // Завантаження триває й без вікна: поступ видно в смужці на карті.
          TextButton(onPressed: _close, child: const Text('Сховати')),
        ],
      ),
      UpdateStage.permission => (
        'Потрібен дозвіл Android',
        const Text(
          'Android відкрив налаштування. Увімкніть «Дозволити з цього джерела» '
          'для «Відбій» і поверніться сюди: встановлення продовжиться саме. '
          'Це потрібно лише один раз.',
        ),
        [
          TextButton(onPressed: _close, child: const Text('Пізніше')),
          FilledButton(
            key: const Key('update-go'),
            onPressed: updates.update,
            child: const Text('Продовжити'),
          ),
        ],
      ),
      UpdateStage.failed => (
        'Не вдалося оновити',
        const Text('Файл оновлення не завантажився. Перевірте інтернет і спробуйте ще раз.'),
        [
          TextButton(onPressed: _close, child: const Text('Закрити')),
          FilledButton(
            key: const Key('update-go'),
            onPressed: updates.update,
            child: const Text('Повторити'),
          ),
        ],
      ),
      _ => (
        'Є нова версія «Відбій»',
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (updates.newNotes case final notes?) ...[
              Text('Що нового', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(notes, key: const Key('update-notes')),
              const SizedBox(height: 12),
            ],
            Text(
              '${code == null ? 'Вийшла нова збірка' : 'Вийшла збірка $code'}. '
              'Вона завантажиться тут, у застосунку, і встановиться поверх. '
              'На Android 12 і новіших — без зайвих вікон: застосунок закриється на мить, '
              'а повідомлення «Оновлено» відкриє його знову. На старіших Android лишиться '
              'підтвердити встановлення. Видаляти застосунок і завантажувати файл '
              'заново не потрібно.',
            ),
          ],
        ),
        [
          TextButton(
            key: const Key('update-later'),
            onPressed: _close,
            child: const Text('Пізніше'),
          ),
          FilledButton(
            key: const Key('update-go'),
            onPressed: updates.update,
            child: const Text('Оновити'),
          ),
        ],
      ),
    };

    return AlertDialog(
      icon: Icon(Icons.system_update, color: theme.colorScheme.primary),
      title: Text(title),
      content: content,
      actions: actions,
    );
  }
}
