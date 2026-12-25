import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../game/game_session.dart';
import '../l10n/app_localizations.dart';
import 'dashed_border.dart';
import 'theme.dart';

/// Key of the editable field of the typing area.
const Key typingFieldKey = ValueKey<String>('typing-field');

/// The typing area (requirements 13.1 to 13.3, 13.8, 13.9, 16.1).
///
/// A one-line field that holds the keyboard during a play and scrolls with the
/// cursor. The field only mirrors the typed text of the session: every change
/// goes through the typing buffer, so a paste (more than one character at once)
/// and a character beyond the limit never reach the text. Space is a letter of
/// the line and Enter sends it; the cursor moves with the arrows, and typing and
/// deleting work where it is. The
/// text an input method is still composing is left alone until it is done. When
/// the field loses the
/// keyboard during a play, a notice tells how to resume and one click on the
/// area restores the focus.
class TypingArea extends StatefulWidget {
  const TypingArea({required this.session, required this.onFailure, super.key});

  final GameSession session;

  /// Called when the game refuses an input (a [StateError] of the session); the
  /// screen then shows the error state.
  final VoidCallback onFailure;

  @override
  State<TypingArea> createState() => _TypingAreaState();
}

class _TypingAreaState extends State<TypingArea> {
  late final FocusNode _focus = FocusNode(
    debugLabel: 'typing',
    onKeyEvent: _onKey,
  );
  final TextEditingController _controller = TextEditingController();
  late SessionPhase _phase;
  bool _paused = false;

  /// True from the moment the focus is requested until the next frame, so the
  /// notice does not flash before the focus arrives.
  bool _focusPending = false;

  /// True while an edit of the field is going to the session: the value of the
  /// field then comes from the formatter, not from [_onSession].
  bool _editing = false;

  GameSession get _session => widget.session;

  bool get _enabled => _session.phase == SessionPhase.playing;

  @override
  void initState() {
    super.initState();
    _phase = _session.phase;
    _paused = _session.paused;
    _focus.addListener(_onFocusChange);
    _session.addListener(_onSession);
  }

  @override
  void didUpdateWidget(TypingArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != _session) {
      oldWidget.session.removeListener(_onSession);
      _session.addListener(_onSession);
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onSession() {
    final typed = _session.typedText;
    if (!_editing && _controller.text != typed && !_composingAfter(typed)) {
      _controller.value = TextEditingValue(
        text: typed,
        selection: TextSelection.collapsed(offset: typed.length),
      );
    }
    final phase = _session.phase;
    final started =
        phase == SessionPhase.playing && _phase != SessionPhase.playing;
    final resumed =
        _phase == SessionPhase.playing && _paused && !_session.paused;
    if (started || resumed) _takeFocus();
    _phase = phase;
    _paused = _session.paused;
  }

  /// True while an input method composes right after [typed].
  bool _composingAfter(String typed) {
    final value = _controller.value;
    return _isComposing(value) &&
        value.text.substring(0, value.composing.start) == typed;
  }

  static bool _isComposing(TextEditingValue value) =>
      value.composing.isValid && !value.composing.isCollapsed;

  void _takeFocus() {
    _focusPending = true;
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _focusPending = false);
    });
  }

  void _onFocusChange() {
    if (_focusPending) setState(() => _focusPending = false);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final sends =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    // Enter first ends what an input method is composing.
    if (!sends ||
        _hasModifier() ||
        !_enabled ||
        _isComposing(_controller.value)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _guard(_session.enter);
    return KeyEventResult.handled;
  }

  bool _hasModifier() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed ||
      HardwareKeyboard.instance.isAltPressed;

  TextEditingValue _format(TextEditingValue before, TextEditingValue after) {
    final typed = _session.typedText;
    final next = after.text;
    if (_enabled && _isComposing(after) && next.startsWith(typed)) {
      return after;
    }
    final cursor = after.selection.isValid ? after.selection.end : next.length;
    _editing = true;
    _guard(() => _apply(typed, next, cursor));
    _editing = false;
    final text = _session.typedText;
    // Where the edit left the cursor; a refused edit leaves it where it was.
    final offset = text == next
        ? cursor
        : text == typed
        ? before.selection.end
        : text.length;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: offset < 0 || offset > text.length ? text.length : offset,
      ),
    );
  }

  /// Sends the session the one insertion or deletion, ending or starting at
  /// [cursor], that turns [typed] into [next]; any other change is dropped.
  void _apply(String typed, String next, int cursor) {
    final delta = next.length - typed.length;
    final start = delta > 0 ? cursor - delta : cursor;
    final end = delta > 0 ? start : start - delta;
    if (delta == 0 || start < 0 || end > typed.length) return;
    final inserted = delta > 0 ? next.substring(start, cursor) : '';
    if (typed.replaceRange(start, end, inserted) != next) return;
    if (delta > 0) {
      _session.type(inserted, start);
    } else {
      _session.backspace(start, end);
    }
  }

  void _guard(void Function() action) {
    try {
      action();
    } on StateError {
      widget.onFailure();
    }
  }

  void _restoreFocus() => _focus.requestFocus();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_session, _focus]),
      builder: (context, _) => _buildArea(context),
    );
  }

  Widget _buildArea(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final playing = _enabled;
    final lost =
        playing && !_session.paused && !_focus.hasFocus && !_focusPending;
    final hint = _session.phase == SessionPhase.ready
        ? l10n.typingHintReady
        : l10n.typingHint;
    final showHint = _session.phase == SessionPhase.ready || playing;
    final radius = BorderRadius.circular(AppSpacing.sm);
    final field = TextField(
      key: typingFieldKey,
      controller: _controller,
      focusNode: _focus,
      readOnly: !playing,
      autocorrect: false,
      enableSuggestions: false,
      enableInteractiveSelection: false,
      contextMenuBuilder: null,
      style: theme.textTheme.titleLarge,
      inputFormatters: [_TypingFormatter(_format)],
      decoration: const InputDecoration(
        border: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
      ),
    );
    return Semantics(
      container: true,
      label: l10n.typingAreaLabel,
      child: MouseRegion(
        cursor: playing ? SystemMouseCursors.text : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _restoreFocus,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CustomPaint(
                foregroundPainter: lost
                    ? DashedBorderPainter(
                        color: colors.onSurfaceVariant,
                        radius: AppSpacing.sm,
                      )
                    : null,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: radius,
                    border: lost
                        ? null
                        : Border.all(
                            color: _focus.hasFocus
                                ? colors.primary
                                : colors.outline,
                            width: _focus.hasFocus ? AppFocus.width : 1,
                          ),
                  ),
                  child: Actions(
                    actions: {
                      PasteTextIntent: CallbackAction<PasteTextIntent>(
                        onInvoke: (_) => null,
                      ),
                    },
                    child: field,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (lost)
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.keyboard_alt_outlined,
                        size: 20,
                        color: colors.onSurface,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          l10n.noticeKeyboardLost,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Visibility(
                  visible: showHint,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Text(
                    hint,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Routes every edit of the field to the session and returns what the session
/// holds, so the field never shows text the typing buffer refused.
class _TypingFormatter extends TextInputFormatter {
  const _TypingFormatter(this._format);

  final TextEditingValue Function(TextEditingValue, TextEditingValue) _format;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => _format(oldValue, newValue);
}
