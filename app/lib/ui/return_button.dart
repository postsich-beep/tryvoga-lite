import 'package:material_ui/material_ui.dart';

/// Кнопка «Повернутись» унизу екрана, як у «Рейсі»: велика, під великим пальцем,
/// на всю ширину. Закриває екран так само, як системне «назад».
class ReturnButton extends StatelessWidget {
  const ReturnButton({super.key, this.label = 'Повернутись', this.onPressed});

  final String label;

  /// Що робити замість звичайного закриття екрана.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton.tonalIcon(
        key: const Key('return-button'),
        style: FilledButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHighest,
          foregroundColor: scheme.onSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back, size: 22),
        label: Text(label),
      ),
    );
  }
}
