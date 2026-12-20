import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

/// Quick Booking's field box: a bordered text field with its label inside (red * when
/// required) and, for a lockable field, a lock icon inside its right edge (one tap).
class QuickField extends StatelessWidget {
  const QuickField({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.required = false,
    this.locked,
    this.onLock,
    this.lockKey,
    this.keyboardType,
    this.inputFormatters,
    this.maxLength,
    this.maxLines = 1,
    this.hint,
    this.helper,
    this.helperColor,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    this.onChanged,
    this.trailing,
    this.background,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool required;

  /// Null for a field without a lock.
  final bool? locked;
  final VoidCallback? onLock;
  final Key? lockKey;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final int maxLines;
  final String? hint;
  final String? helper;
  final Color? helperColor;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  /// Extra icon button inside the right edge (e.g. scan).
  final Widget? trailing;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final locked = this.locked;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        inputFormatters: inputFormatters,
        maxLength: maxLength,
        maxLines: maxLines,
        minLines: 1,
        // A two-line box wraps long text but Enter still moves on (fewer taps).
        keyboardType: keyboardType ?? TextInputType.text,
        textInputAction: textInputAction,
        onSubmitted: onSubmitted,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          filled: true,
          fillColor: background ?? AppColors.surface,
          hintText: hint,
          helperText: helper,
          helperStyle: TextStyle(fontSize: 11, color: helperColor ?? AppColors.textSecondary),
          label: Text.rich(
            TextSpan(
              text: label,
              children: [
                if (required)
                  const TextSpan(
                    text: ' *',
                    style: TextStyle(color: AppColors.primary),
                  ),
              ],
            ),
          ),
          labelStyle: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.fromLTRB(12, 14, 4, 10),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppColors.border, width: 1.5),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          suffixIcon: trailing == null && locked == null
              ? null
              // Out of focus order: the keyboard's Next goes to the next field, never to an icon.
              : ExcludeFocus(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?trailing,
                      if (locked != null) LockButton(key: lockKey, locked: locked, onTap: onLock),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// The small lock inside a field: grey and open, or red and closed.
class LockButton extends StatelessWidget {
  const LockButton({super.key, required this.locked, this.onTap});

  final bool locked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: locked ? 'Unlock field' : 'Keep for next parcel',
      onPressed: onTap,
      icon: Icon(
        locked ? Icons.lock : Icons.lock_open,
        size: 18,
        color: locked ? AppColors.primary : AppColors.textSecondary.withValues(alpha: 0.5),
      ),
    ),
  );
}

/// A two- or three-way choice drawn as one segmented strip.
class QuickSegment<T> extends StatelessWidget {
  const QuickSegment({super.key, required this.options, required this.value, required this.onChanged});

  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 44,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border, width: 1.5),
    ),
    child: Row(
      children: [
        for (final (v, label) in options)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => onChanged(v),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: v == value ? AppColors.primaryLight : null,
                  borderRadius: BorderRadius.circular(9),
                  border: v == value ? Border.all(color: AppColors.primary.withValues(alpha: 0.4)) : null,
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: v == value ? FontWeight.w600 : FontWeight.w400,
                    color: v == value ? AppColors.primary : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Suggestions shown under a field while it has focus and text: debounced search, tap to pick.
class SuggestionList<T> extends StatefulWidget {
  const SuggestionList({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.search,
    required this.label,
    required this.onPick,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Future<List<T>> Function(String query) search;
  final String Function(T item) label;
  final ValueChanged<T> onPick;

  /// False once an item was picked and the text not changed since.
  final bool enabled;

  @override
  State<SuggestionList<T>> createState() => _SuggestionListState<T>();
}

class _SuggestionListState<T> extends State<SuggestionList<T>> {
  Timer? _debounce;
  List<T> _items = const [];
  String _query = '';
  int _round = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.focusNode.addListener(_changed);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_changed);
    widget.focusNode.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final q = widget.controller.text.trim();
    if (!widget.focusNode.hasFocus || q.isEmpty || !widget.enabled) {
      _debounce?.cancel();
      if (_items.isNotEmpty) setState(() => _items = const []);
      return;
    }
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final round = ++_round;
      try {
        final items = await widget.search(q);
        if (mounted && round == _round && widget.focusNode.hasFocus) setState(() => _items = items);
      } catch (_) {
        if (mounted && round == _round) setState(() => _items = const []);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty || !widget.enabled) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          for (final item in _items.take(6))
            InkWell(
              onTap: () {
                setState(() => _items = const []);
                _query = '';
                widget.onPick(item);
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Text(widget.label(item), style: const TextStyle(fontSize: 13)),
              ),
            ),
        ],
      ),
    );
  }
}
