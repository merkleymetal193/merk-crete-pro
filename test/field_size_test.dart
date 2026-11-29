import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/widgets/common.dart';

void main() {
  testWidgets('inputs are 50 tall like the storyboard', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: const Scaffold(body: Column(children: [LabeledField(label: 'A', value: '4000')]))));
    final h = tester.getSize(find.byType(TextField)).height;
    expect(h, inInclusiveRange(49.5, 51.5));
  });
}
