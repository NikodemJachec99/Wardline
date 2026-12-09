// Loading, empty and error states (#43, design/handoff/components.md →
// WlSkeleton, WlEmptyState · WlErrorState; motion.md → reduced motion).
// Texts from design/handoff/copy.md → Lists, empty and errors.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/app/theme.dart';
import 'package:wardline/core/widgets/wl/wl.dart';

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: buildTheme(),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(390, 844),
      disableAnimations: reduceMotion,
    ),
    child: Scaffold(body: Center(child: child)),
  ),
);

const _blocks = WlSkeletonScope(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      WlSkeleton(height: 40, circle: true),
      WlSkeleton(width: 200),
      WlSkeleton(width: 120, height: 12),
    ],
  ),
);

Finder get _shimmer => find.descendant(
  of: find.byType(WlSkeletonScope),
  matching: find.byType(ShaderMask),
);

void main() {
  group('WlSkeleton', () {
    testWidgets('appears only after 300 ms, so quick loads do not flash', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_blocks));
      expect(find.byType(WlSkeleton), findsNothing);

      await tester.pump(const Duration(milliseconds: 299));
      expect(find.byType(WlSkeleton), findsNothing);

      await tester.pump(const Duration(milliseconds: 2));
      expect(find.byType(WlSkeleton), findsNWidgets(3));

      await tester.pumpWidget(const SizedBox()); // stop the shimmer
    });

    testWidgets('shimmers while visible (1.2 s loop)', (tester) async {
      await tester.pumpWidget(_host(_blocks));
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pump(const Duration(milliseconds: 600));

      expect(_shimmer, findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reduced motion: static blocks, nothing keeps animating', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_blocks, reduceMotion: true));
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(WlSkeleton), findsNWidgets(3));
      expect(_shimmer, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('reads as one "Loading", not as empty boxes', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_host(_blocks, reduceMotion: true));
      await tester.pump(const Duration(milliseconds: 301));

      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('circle takes its height as width', (tester) async {
      await tester.pumpWidget(
        _host(const WlSkeleton(width: 300, height: 40, circle: true)),
      );
      expect(tester.getSize(find.byType(WlSkeleton)), const Size(40, 40));
    });
  });

  group('WlEmptyState', () {
    testWidgets('shows title and body, and both actions react to taps', (
      tester,
    ) async {
      var cleared = 0;
      var filtersCleared = 0;
      await tester.pumpWidget(
        _host(
          WlEmptyState(
            icon: WlIcons.search,
            title: 'No patients match "Nowicki"',
            body: 'Check the spelling, or search by patient ID, e.g. HPT-7K3M9QX2.',
            primary: WlStateAction('Clear search', () => cleared++),
            secondary: WlStateAction('Clear filters', () => filtersCleared++),
          ),
        ),
      );

      expect(find.text('No patients match "Nowicki"'), findsOneWidget);
      expect(find.textContaining('Check the spelling'), findsOneWidget);

      await tester.tap(find.text('Clear search'));
      await tester.tap(find.text('Clear filters'));
      await tester.pump();
      expect(cleared, 1);
      expect(filtersCleared, 1);
    });

    testWidgets('without actions it shows no buttons', (tester) async {
      await tester.pumpWidget(
        _host(
          const WlEmptyState(
            icon: WlIcons.search,
            title: "You're all caught up",
          ),
        ),
      );
      expect(find.byType(WlButton), findsNothing);
    });
  });

  group('WlErrorState', () {
    testWidgets('load failed: title and body, no action needed', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const WlErrorState(
            title: "Couldn't load patients",
            body: "The server didn't respond. Data cached at 10:42 is still available.",
          ),
        ),
      );

      expect(find.text("Couldn't load patients"), findsOneWidget);
      expect(find.textContaining('cached at 10:42'), findsOneWidget);
      expect(find.byType(WlButton), findsNothing);
    });

    testWidgets('conflict: the one action reacts to a tap', (tester) async {
      var refreshed = 0;
      await tester.pumpWidget(
        _host(
          WlErrorState(
            tone: WlErrorTone.warning,
            title: 'Patient was already moved',
            body: "Your change wasn't saved.",
            primary: WlStateAction(
              'Refresh and choose again',
              () => refreshed++,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Refresh and choose again'));
      await tester.pump();
      expect(refreshed, 1);
    });
  });
}
