import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/pcvr.dart';

void main() {
  testWidgets('Client controller selects a field, types, submits and scrolls',
      (tester) async {
    final text = TextEditingController();
    final scroll = ScrollController();
    String? submitted;
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => Pcvr(child: child!),
      home: Scaffold(
          body: ListView(controller: scroll, children: [
        TextField(
            controller: text,
            textInputAction: TextInputAction.search,
            onSubmitted: (s) => submitted = s),
        const SizedBox(height: 1800),
      ])),
    ));
    final dynamic state = tester.state(find.byType(Pcvr));
    Future<void> press(Finder target) async {
      final p = tester.getCenter(target);
      state.input(p.dx / 800, p.dy / 600, 0.0, 1);
      await tester.pump(const Duration(milliseconds: 40));
      state.input(p.dx / 800, p.dy / 600, 0.0, 0);
      await tester.pumpAndSettle();
    }

    await press(find.byType(TextField));
    state.input(0.5, 0.5, 0.0, 4);
    state.input(0.5, 0.5, 0.0, 0);
    await tester.pumpAndSettle();
    await press(find.text('q'));
    expect(text.text, 'q');
    await press(find.text('GO'));
    expect(submitted, 'q');
    state.input(0.5, 0.5, 140.0, 0);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
  });
  testWidgets(
      'VR settings respond to controller input and correctly change aspect',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => Pcvr(child: child!),
      home: const Scaffold(body: Text('Reader')),
    ));
    final dynamic state = tester.state(find.byType(Pcvr));
    state.input(0.5, 0.5, 0.0, 64);
    state.input(0.5, 0.5, 0.0, 0);
    await tester.pumpAndSettle();
    expect(find.text('VR 阅读设置'), findsOneWidget);
    Future<void> press(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      final p = tester.getCenter(find.text(text));
      state.input(p.dx / 800, p.dy / 600, 0.0, 1);
      await tester.pump(const Duration(milliseconds: 45));
      state.input(p.dx / 800, p.dy / 600, 0.0, 0);
      await tester.pumpAndSettle();
    }

    await press('4:3');
    expect(state.aspect, closeTo(4 / 3, 0.001));
    await press('4096');
    expect(state.texture, 4096);
    await press('视线居中');
    expect(state.center, 1);
    state.input(.5, .5, 0.0, 2);
    await tester.pumpAndSettle();
    expect(find.text('VR 阅读设置'), findsNothing);
  });
}
