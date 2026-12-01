import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'theme.dart';

/// The four lyric lanes: the previous line faded, the current line and the next
/// two lines (requirement 12.4). Lines are plain text; a lane with no line keeps
/// its height so the layout does not jump when the lines change.
///
/// [currentLine] is the index of the line being typed. Word states and the
/// typing area are added by task 5.7.
class LyricsView extends StatelessWidget {
  const LyricsView({
    required this.timeline,
    required this.currentLine,
    super.key,
  });

  final Timeline timeline;
  final int currentLine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final styles = <TextStyle?>[
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurfaceVariant),
      theme.textTheme.headlineSmall?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w500,
      ),
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurface),
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurfaceVariant),
    ];
    return Semantics(
      container: true,
      label: l10n.lyricsLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(AppSpacing.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var lane = 0; lane < styles.length; lane++)
                _Lane(
                  text: _lineAt(currentLine - 1 + lane),
                  style: styles[lane],
                ),
            ],
          ),
        ),
      ),
    );
  }

  String? _lineAt(int index) => index >= 0 && index < timeline.lines.length
      ? timeline.lines[index].text
      : null;
}

class _Lane extends StatelessWidget {
  const _Lane({required this.text, required this.style});

  final String? text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final lineHeight = (style?.fontSize ?? 16) * (style?.height ?? 1.5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: lineHeight),
        child: text == null
            ? const SizedBox(width: double.infinity)
            : Text(text!, style: style),
      ),
    );
  }
}
