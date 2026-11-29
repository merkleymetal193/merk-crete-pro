import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../decimal_input.dart';
import '../theme.dart';

/// Page frame: light background, safe area, scrolls, taps outside a field
/// close the keyboard.
class FieldPage extends StatelessWidget {
  const FieldPage({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 28), this.controller, this.header});
  final List<Widget> children;

  /// Stays at the top while the page scrolls (Sample and Test Info pages).
  final Widget? header;
  final EdgeInsets padding;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MerkColors.scaffold,
      body: SafeArea(
        child: header == null
            ? ListView(
                controller: controller,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: padding,
                children: children,
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: EdgeInsets.only(left: padding.left, right: padding.right), child: header),
                Expanded(
                  child: ListView(
                    controller: controller,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: padding.copyWith(top: 0),
                    children: children,
                  ),
                ),
              ]),
      ),
    );
  }
}

/// "← Title" + optional subtitle, same as the storyboard top bar.
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.title, this.subtitle, this.trailing, this.back = true});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool back;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (back)
            Semantics(
              button: true,
              label: 'Back',
              child: InkWell(
                key: const ValueKey('back'),
                borderRadius: BorderRadius.circular(20),
                onTap: () => Navigator.of(context).maybePop(),
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(0, 6, 10, 6),
                  child: Icon(Icons.arrow_back, color: MerkColors.accent, size: 28),
                ),
              ),
            ),
          Expanded(child: Text(title, style: merkTitleStyle, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ?trailing,
        ]),
        if (subtitle != null && subtitle!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 10),
            child: Text(subtitle!, style: const TextStyle(color: MerkColors.muted, fontSize: 15, fontWeight: FontWeight.w500)),
          ),
      ]),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(text, style: merkSectionStyle),
      );
}

enum BtnStyle { primary, mint, outline, outlineInk, slate, outlineMuted }

class BigButton extends StatelessWidget {
  const BigButton(this.label, {super.key, this.onPressed, this.style = BtnStyle.primary, this.icon, this.height = 56, this.fontSize = 18, this.top = 10, this.busy = false, this.maxLines = 1});
  final String label;
  final int maxLines;
  final VoidCallback? onPressed;
  final BtnStyle style;
  final IconData? icon;
  final double height;
  final double fontSize;
  final double top;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, BorderSide side) = switch (style) {
      BtnStyle.primary => (MerkColors.accent, Colors.white, BorderSide.none),
      BtnStyle.mint => (MerkColors.mintButton, MerkColors.ink, BorderSide.none),
      BtnStyle.outline => (Colors.white, MerkColors.accent, const BorderSide(color: MerkColors.accent, width: 2)),
      BtnStyle.outlineInk => (Colors.white, MerkColors.ink, const BorderSide(color: MerkColors.ink, width: 2)),
      BtnStyle.outlineMuted => (Colors.white, MerkColors.muted, const BorderSide(color: MerkColors.outline, width: 2)),
      BtnStyle.slate => (MerkColors.slate, Colors.white, BorderSide.none),
    };
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: SizedBox(
        height: height,
        child: Material(
          color: onPressed == null ? bg.withValues(alpha: 0.55) : bg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: side),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: busy ? null : onPressed,
            child: Center(
              child: busy
                  ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      if (icon != null) ...[Icon(icon, color: fg, size: fontSize + 2), const SizedBox(width: 8)],
                      Flexible(
                        child: Text(label,
                            maxLines: maxLines,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w700)),
                      ),
                    ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// White rounded list row with a chevron (projects, days, mixes, measures).
class ListRow extends StatelessWidget {
  const ListRow({super.key, required this.title, this.lines = const [], this.badge, this.onTap, this.onLongPress, this.bottom = 10});
  final String title;
  final List<String> lines;
  final Widget? badge;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: MerkColors.outline, width: 1.5)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: MerkColors.ink)),
                  for (final l in lines)
                    if (l.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(l, style: const TextStyle(fontSize: 15, color: MerkColors.muted, fontWeight: FontWeight.w500)),
                      ),
                ]),
              ),
              ?badge,
              const Icon(Icons.chevron_right, color: MerkColors.muted, size: 26),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Label above a 50-high white field (storyboard `.lbl` + `.inp`).
class LabeledField extends StatefulWidget {
  const LabeledField({
    super.key,
    required this.label,
    this.value = '',
    this.onChanged,
    this.number = false,
    this.integer = false,
    this.tall = false,
    this.minLines = 2,
    this.hint,
    this.readOnly = false,
    this.onTap,
    this.trailing,
    this.fieldKey,
    this.autocorrect = true,
    this.capitalization = TextCapitalization.sentences,
    this.keyboard,
    this.formatters,
    this.obscure = false,
  });

  final String label;
  final String value;
  final ValueChanged<String>? onChanged;
  final bool number;
  final bool integer;
  final bool tall;
  final int minLines;
  final String? hint;
  final bool readOnly;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Key? fieldKey;
  final bool autocorrect;
  final TextCapitalization capitalization;
  final TextInputType? keyboard;
  final List<TextInputFormatter>? formatters;
  final bool obscure;

  @override
  State<LabeledField> createState() => _LabeledFieldState();
}

class _LabeledFieldState extends State<LabeledField> {
  late final TextEditingController _c = TextEditingController(text: widget.value);
  final FocusNode _focus = FocusNode();

  /// Keep the typed text while focused; take outside changes (voice, ticket,
  /// mix) only when not focused, so "144." is never reformatted mid-typing
  /// and an edited value stays exactly as typed.
  @override
  void didUpdateWidget(covariant LabeledField old) {
    super.didUpdateWidget(old);
    if (widget.value == _c.text) return;
    if (!_focus.hasFocus || widget.readOnly || widget.onTap != null) {
      _c.value = TextEditingValue(text: widget.value, selection: TextSelection.collapsed(offset: widget.value.length));
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final numeric = widget.number || widget.integer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 5),
        child: Text(widget.label, style: const TextStyle(fontSize: 13, color: MerkColors.muted, fontWeight: FontWeight.w500)),
      ),
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.tall ? 74 : 50),
        child: TextField(
          key: widget.fieldKey,
          controller: _c,
          focusNode: _focus,
          readOnly: widget.readOnly || widget.onTap != null,
          onTap: widget.onTap,
          obscureText: widget.obscure,
          onChanged: widget.onChanged,
          minLines: widget.tall ? widget.minLines : 1,
          // Long text wraps like the storyboard; numbers stay one line.
          maxLines: widget.tall ? 12 : (numeric || widget.obscure ? 1 : 3),
          autocorrect: numeric ? false : widget.autocorrect,
          enableSuggestions: numeric ? false : widget.autocorrect,
          enableInteractiveSelection: !numeric,
          textCapitalization: numeric ? TextCapitalization.none : widget.capitalization,
          keyboardType: widget.keyboard ??
              (widget.integer
                  ? TextInputType.number
                  : widget.number
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : (widget.tall ? TextInputType.multiline : TextInputType.text)),
          textInputAction: widget.tall ? TextInputAction.newline : TextInputAction.done,
          onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          inputFormatters: widget.formatters ??
              (widget.integer
                  ? [FilteringTextInputFormatter.digitsOnly]
                  : widget.number
                      ? const [SingleDecimalFormatter()]
                      : null),
          style: TextStyle(fontSize: widget.tall ? 16 : 17, color: MerkColors.ink, fontWeight: FontWeight.w500, letterSpacing: 0, height: widget.tall ? 1.35 : 1.2),
          decoration: merkInputDecoration(hint: widget.hint).copyWith(
            fillColor: widget.readOnly && widget.onTap == null ? MerkColors.readOnly : Colors.white,
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: widget.tall ? 12 : 12),
            suffixIcon: widget.trailing,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: MerkColors.outline, width: 1.5),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Two fields side by side.
class Pair extends StatelessWidget {
  const Pair(this.a, this.b, {super.key});
  final Widget a;
  final Widget b;
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: a),
        const SizedBox(width: 10),
        Expanded(child: b),
      ]);
}

/// Light blue card used for groups of fields.
class FieldCard extends StatelessWidget {
  const FieldCard({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(16, 6, 16, 16)});
  final List<Widget> children;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: MerkColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: MerkColors.cardBorder),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

class Chip2 extends StatelessWidget {
  const Chip2(this.label, {super.key, this.selected = false, this.onTap, this.onLongPress});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 6, bottom: 6),
        child: Material(
          color: selected ? MerkColors.accent : Colors.white,
          shape: StadiumBorder(side: BorderSide(color: selected ? MerkColors.accent : MerkColors.outline, width: 1.5)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Text(label, style: TextStyle(fontSize: 14, color: selected ? Colors.white : MerkColors.ink, fontWeight: FontWeight.w500)),
            ),
          ),
        ),
      );
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.size = 13, this.center = false, this.top = 6});
  final String text;
  final double size;
  final bool center;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top),
        child: Text(text, textAlign: center ? TextAlign.center : TextAlign.start, style: TextStyle(color: MerkColors.muted, fontSize: size, height: 1.4)),
      );
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Route<T> fieldRoute<T>(Widget page) => MaterialPageRoute<T>(builder: (_) => page);

/// Keyboard "Done" bar above the keyboard, and tap outside to close it.
class KeyboardDismissScope extends StatelessWidget {
  const KeyboardDismissScope({super.key, required this.child});
  final Widget child;
  static const barHeight = 44.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final open = media.viewInsets.bottom > 0;
    return GestureDetector(
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      behavior: HitTestBehavior.translucent,
      child: MediaQuery(
        data: media.copyWith(viewInsets: media.viewInsets.copyWith(bottom: media.viewInsets.bottom + (open ? barHeight : 0))),
        child: Stack(children: [
          child,
          if (open)
            Positioned(
              left: 0,
              right: 0,
              bottom: media.viewInsets.bottom,
              child: Material(
                color: const Color(0xFFE9EEF2),
                child: SizedBox(
                  height: barHeight,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const ValueKey('keyboard-done'),
                      onPressed: () => FocusManager.instance.primaryFocus?.unfocus(),
                      child: const Text('Done', style: TextStyle(color: MerkColors.accent, fontWeight: FontWeight.w700, fontSize: 16)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Bottom sheet frame matching the storyboard (white, rounded, grab bar).
Future<T?> showFieldSheet<T>(BuildContext context, Widget Function(BuildContext) builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    barrierColor: const Color(0x610E0F12),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 26 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 40, height: 5, margin: const EdgeInsets.only(bottom: 12), decoration: BoxDecoration(color: const Color(0xFFCCCCDD), borderRadius: BorderRadius.circular(3)))),
          builder(ctx),
        ]),
      ),
    ),
  );
}

Future<T?> showFieldDialog<T>(BuildContext context, Widget Function(BuildContext) builder) {
  return showDialog<T>(
    context: context,
    barrierColor: const Color(0x610E0F12),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(padding: const EdgeInsets.all(20), child: SingleChildScrollView(child: builder(ctx))),
    ),
  );
}

Future<bool> confirm(BuildContext context, {required String title, String body = '', String yes = 'Delete'}) async {
  final r = await showFieldDialog<bool>(
    context,
    (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      if (body.isNotEmpty) Muted(body, size: 14),
      Row(children: [
        Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
        const SizedBox(width: 10),
        Expanded(child: BigButton(yes, onPressed: () => Navigator.pop(ctx, true))),
      ]),
    ]),
  );
  return r == true;
}

enum SampleDeleteChoice { recentlyDeleted, permanent }

/// Delete Sample: Recently Deleted (restorable) or permanent. Same choice
/// as the Pickup app; neither is forced.
Future<SampleDeleteChoice?> askSampleDelete(BuildContext context, {required String title, required bool inMaster}) {
  return showFieldDialog<SampleDeleteChoice>(
    context,
    (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      Muted(
          inMaster
              ? 'Move it to Recently Deleted to restore it later (it stays in Master), or delete it permanently. Permanent delete also removes it from Master and Review and cannot be undone.'
              : 'Move it to Recently Deleted to restore it later, or delete it permanently. Permanent delete cannot be undone.',
          size: 14),
      BigButton('Move to Recently Deleted', key: const ValueKey('del-recent'), onPressed: () => Navigator.pop(ctx, SampleDeleteChoice.recentlyDeleted)),
      BigButton('Delete permanently', key: const ValueKey('del-permanent'), style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, SampleDeleteChoice.permanent)),
      BigButton('Cancel', key: const ValueKey('del-cancel'), style: BtnStyle.outlineMuted, onPressed: () => Navigator.pop(ctx)),
    ]),
  );
}

