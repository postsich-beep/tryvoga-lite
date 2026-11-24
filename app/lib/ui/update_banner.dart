import 'package:material_ui/material_ui.dart';

import '../update/update_service.dart';

/// Смужка з пропозицією оновити застосунок. Коли оновлення немає, її не видно.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updates});

  final UpdateService updates;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final stage = updates.stage;
        if (stage == UpdateStage.none) {
          return const SizedBox.shrink();
        }
        final scheme = Theme.of(context).colorScheme;
        final code = updates.newCode;
        final progress = updates.progress;

        final String text = switch (stage) {
          UpdateStage.available =>
            code == null ? 'Є нова версія застосунку' : 'Є нова версія застосунку: збірка $code',
          UpdateStage.downloading =>
            progress == null
                ? 'Завантажую оновлення…'
                : 'Завантажую оновлення… ${(progress * 100).round()} %',
          UpdateStage.permission =>
            'Дозвольте цьому застосунку встановлювати оновлення й поверніться сюди',
          UpdateStage.installing => 'Підтвердьте встановлення у вікні Android',
          UpdateStage.failed => 'Не вдалося завантажити оновлення',
          UpdateStage.none => '',
        };
        final String? action = switch (stage) {
          UpdateStage.available || UpdateStage.permission => 'Оновити',
          UpdateStage.failed => 'Повторити',
          _ => null,
        };

        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Material(
            color: scheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(text, style: TextStyle(color: scheme.onSecondaryContainer)),
                      ),
                      if (action != null)
                        TextButton(onPressed: updates.update, child: Text(action)),
                    ],
                  ),
                ),
                if (stage == UpdateStage.downloading) LinearProgressIndicator(value: progress),
              ],
            ),
          ),
        );
      },
    );
  }
}
