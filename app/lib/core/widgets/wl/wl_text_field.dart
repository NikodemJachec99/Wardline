import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/wl_tokens.dart';

/// Labelled text input (sign-in artboard field): label above, 1px border,
/// teal focus ring, danger border + ring on error. Used by sign-in and the
/// Add patient form.
class WlTextField extends StatefulWidget {
  const WlTextField({
    super.key,
    required this.label,
    required this.controller,
    required this.enabled,
    required this.hint,
    this.autofillHints = const [],
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    required this.textInputAction,
    this.focusNode,
    this.keyboardType,
    this.obscure = false,
    this.error = false,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool enabled;
  final String hint;
  final List<String> autofillHints;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction textInputAction;
  final TextInputType? keyboardType;
  final bool obscure;
  final bool error;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<WlTextField> createState() => _WlTextFieldState();
}

class _WlTextFieldState extends State<WlTextField> {
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() => _focused = _focus.hasFocus);

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = WlTokens.of(context);
    final c = t.colors;
    final borderColor = widget.error
        ? c.danger
        : _focused
        ? c.primary
        : c.borderStrong;
    final ring = widget.error
        ? c.dangerBg
        : _focused
        ? c.primarySoft
        : null;
    final border = OutlineInputBorder(
      borderRadius: t.radius.inputBr,
      borderSide: BorderSide(color: borderColor),
    );
    return Opacity(
      opacity: widget.enabled ? 1 : 0.6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.label,
            style: t.typography.subhead.copyWith(
              color: c.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: t.space.xs - 2),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: t.radius.inputBr,
              boxShadow: ring == null
                  ? null
                  : [BoxShadow(color: ring, spreadRadius: 3)],
            ),
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              enabled: widget.enabled,
              obscureText: widget.obscure,
              autocorrect: false,
              enableSuggestions: !widget.obscure,
              keyboardType: widget.keyboardType,
              textCapitalization: widget.textCapitalization,
              inputFormatters: widget.inputFormatters,
              textInputAction: widget.textInputAction,
              autofillHints: widget.autofillHints,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              style: t.typography.body.copyWith(color: c.text),
              cursorColor: c.primaryInk,
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: t.typography.body.copyWith(color: c.textDisabled),
                filled: true,
                fillColor: widget.enabled ? c.surface : c.subtle,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: t.space.sm + 2,
                  vertical: t.space.sm + 2,
                ),
                suffixIcon: widget.suffix,
                border: border,
                enabledBorder: border,
                disabledBorder: border,
                focusedBorder: border,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
