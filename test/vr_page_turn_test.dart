import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_page_turn.dart';

void main() {
  testWidgets('Turn only in current reader without a VR panel or modal', (tester) async {
    var page = 5;
    late VrPageTurn binding;
    late BuildContext reader;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      reader = context;
      binding = VrPageTurn(ModalRoute.of(context), () => page++, () => page--);
      VrPageTurn.active = binding;
      return const SizedBox();
    })));
    VrPageTurn.dispatch('next', false);
    expect(page, 6);
    VrPageTurn.dispatch('prev', true);
    expect(page, 6);
    showDialog<void>(context: reader, builder: (_) => const AlertDialog());
    await tester.pumpAndSettle();
    VrPageTurn.dispatch('next', false);
    expect(page, 6);
    Navigator.of(reader).pop();
    await tester.pumpAndSettle();
    VrPageTurn.dispatch('prev', false);
    expect(page, 5);
    binding.detach();
    VrPageTurn.dispatch('next', false);
    expect(page, 5);
  });
}
