// WlInitialsAvatar (#23, design/handoff/components.md → WlInitialsAvatar):
// initials only, patient avatar neutral (never status-coloured), staff
// avatar in the role colour with a 2px ring.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/app/theme.dart';
import 'package:wardline/core/theme/wl_tokens.dart';
import 'package:wardline/core/widgets/wl/wl.dart';

Widget _host(Widget child) => MaterialApp(
  theme: buildTheme(),
  home: Scaffold(body: Center(child: child)),
);

BoxDecoration _decoration(WidgetTester tester) {
  final box = tester.widget<Container>(
    find.descendant(
      of: find.byType(WlInitialsAvatar),
      matching: find.byType(Container),
    ),
  );
  return box.decoration! as BoxDecoration;
}

WlColors _colors(WidgetTester tester) =>
    WlTokens.of(tester.element(find.byType(WlInitialsAvatar))).colors;

void main() {
  group('initialsOf', () {
    test('first and last name', () {
      expect(WlInitialsAvatar.initialsOf('Jan Kowalczyk'), 'JK');
      expect(WlInitialsAvatar.initialsOf('Anna Maria Nowak'), 'AN');
    });

    test('drops the "Dr" title', () {
      expect(WlInitialsAvatar.initialsOf('Dr Piotr Zając'), 'PZ');
      expect(WlInitialsAvatar.initialsOf('Dr. Julia Wróbel'), 'JW');
    });

    test('Polish letters, lower case and extra spaces', () {
      expect(WlInitialsAvatar.initialsOf('  łukasz   walczak '), 'ŁW');
      expect(WlInitialsAvatar.initialsOf('Elżbieta Żak'), 'EŻ');
    });

    test('one name or none', () {
      expect(WlInitialsAvatar.initialsOf('Maria'), 'M');
      expect(WlInitialsAvatar.initialsOf('   '), '?');
    });
  });

  testWidgets('patient: neutral circle, hairline, default size 40', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const WlInitialsAvatar.patient('Jan Kowalczyk')),
    );

    expect(find.text('JK'), findsOneWidget);
    expect(tester.getSize(find.byType(WlInitialsAvatar)), const Size(40, 40));
    final d = _decoration(tester);
    final c = _colors(tester);
    expect(d.shape, BoxShape.circle);
    expect(d.color, c.subtle);
    expect((d.border! as Border).top.color, c.border);
    expect((d.border! as Border).top.width, 1);
  });

  testWidgets('patient sizes 56 / 40 / 32', (tester) async {
    for (final size in [56.0, 40.0, 32.0]) {
      await tester.pumpWidget(
        _host(WlInitialsAvatar.patient('Maria Zielińska', size: size)),
      );
      expect(tester.getSize(find.byType(WlInitialsAvatar)), Size(size, size));
    }
  });

  testWidgets('staff: role background and a 2px ring in the role colour', (
    tester,
  ) async {
    for (final role in UserRole.values) {
      await tester.pumpWidget(
        _host(WlInitialsAvatar.staff('Dr Piotr Zając', role: role)),
      );
      final d = _decoration(tester);
      final r = _colors(tester).role(role);
      expect(d.color, r.bg, reason: '$role background');
      expect((d.border! as Border).top.color, r.ring, reason: '$role ring');
      expect((d.border! as Border).top.width, 2);
      final text = tester.widget<Text>(find.text('PZ'));
      expect(text.style!.color, r.fg, reason: '$role initials');
    }
  });

  testWidgets('initials are not read out: the name sits next to it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(const WlInitialsAvatar.patient('Jan Kowalczyk')),
    );
    expect(find.bySemanticsLabel('JK'), findsNothing);
    semantics.dispose();
  });
}
