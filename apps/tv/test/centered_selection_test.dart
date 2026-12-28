import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zorofin_tv/ui/widgets/focusable.dart';

void main() {
  testWidgets('focus centers the last requested card and clamps both ends', (
    tester,
  ) async {
    final nodes = List.generate(12, (_) => FocusNode());
    final scroll = ScrollController();
    addTearDown(() {
      scroll.dispose();
      for (final node in nodes) {
        node.dispose();
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < nodes.length; i++)
                  Focusable(
                    centerInRow: true,
                    focusNode: nodes[i],
                    onPressed: () {},
                    builder: (_, _) => SizedBox(
                      key: ValueKey(i),
                      width: 160,
                      height: 200,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    nodes[5].requestFocus();
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byKey(const ValueKey(5))).dx, closeTo(400, 1));
    nodes.last.requestFocus();
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    nodes[7].requestFocus();
    await tester.pump();
    nodes[4].requestFocus();
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byKey(const ValueKey(4))).dx, closeTo(400, 1));
    nodes.first.requestFocus();
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
  });
}
