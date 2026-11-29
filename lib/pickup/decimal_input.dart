import 'package:flutter/services.dart';

/// Allows digits and at most one decimal point. Does not rewrite the text,
/// so a typed value such as 8.05 stays exactly 8.05.
class SingleDecimalFormatter extends TextInputFormatter {
  const SingleDecimalFormatter({this.allowNegative = false});

  final bool allowNegative;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (text.isEmpty) return newValue;
    final pattern = allowNegative ? RegExp(r'^-?\d*\.?\d*$') : RegExp(r'^\d*\.?\d*$');
    if (pattern.hasMatch(text)) return newValue;
    return oldValue;
  }
}
