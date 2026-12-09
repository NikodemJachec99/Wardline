// QR scanner screen (#24, artboard ScanQr; design/handoff/screens.md → Scan,
// copy.md → scan.qr.*, motion.md → reduced motion): viewfinder with corners
// and a moving scan line, the "never moves the patient" rule, torch.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/app/theme.dart';
import 'package:wardline/features/scan/presentation/scan_copy.dart';
import 'package:wardline/features/scan/presentation/widgets/qr_camera_view.dart';

Widget _host(
  Widget child, {
  bool reduceMotion = false,
  double textScale = 1,
  Size size = const Size(390, 844),
}) => MaterialApp(
  theme: buildTheme(),
  home: MediaQuery(
    data: MediaQueryData(
      size: size,
      disableAnimations: reduceMotion,
      textScaler: TextScaler.linear(textScale),
    ),
    child: child,
  ),
);

QrCameraView _view({
  bool torchOn = false,
  VoidCallback? onClose,
  VoidCallback? onToggleTorch,
  VoidCallback? onSwitchToNfc,
}) => QrCameraView(
  preview: const SizedBox.expand(),
  torchOn: torchOn,
  onClose: onClose ?? () {},
  onToggleTorch: onToggleTorch ?? () {},
  onSwitchToNfc: onSwitchToNfc,
);

void main() {
  testWidgets('title, hint and the "never moves the patient" rule', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_view(), reduceMotion: true));

    expect(find.text(ScanCopy.titleQr), findsOneWidget); // scan.qr.title
    expect(find.text(ScanCopy.qrHint), findsOneWidget); // scan.qr.hint
    expect(find.text(ScanCopy.qrSubHint), findsOneWidget); // scan.qr.rule
    expect(ScanCopy.qrSubHint, contains('never moves the patient'));
  });

  testWidgets('viewfinder is described for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(_view(), reduceMotion: true));
    expect(find.bySemanticsLabel(ScanCopy.viewfinder), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('scan line moves while the camera is open', (tester) async {
    await tester.pumpWidget(_host(_view()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pumpWidget(const SizedBox()); // stop the loop
  });

  testWidgets('reduced motion: scan line stays still, nothing animates', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_view(), reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('torch is a labelled toggle and reports its state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var toggles = 0;
    await tester.pumpWidget(
      _host(_view(onToggleTorch: () => toggles++), reduceMotion: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(ScanCopy.torch)),
      isSemantics(
        label: ScanCopy.torch,
        isButton: true,
        hasToggledState: true,
        isToggled: false,
      ),
    );

    await tester.tap(find.bySemanticsLabel(ScanCopy.torch));
    expect(toggles, 1);

    await tester.pumpWidget(_host(_view(torchOn: true), reduceMotion: true));
    expect(
      tester.getSemantics(find.bySemanticsLabel(ScanCopy.torch)),
      isSemantics(isToggled: true),
    );
    semantics.dispose();
  });

  testWidgets('close and torch are at least 48 x 48', (tester) async {
    await tester.pumpWidget(_host(_view(), reduceMotion: true));
    for (final label in [ScanCopy.close, ScanCopy.torch]) {
      final size = tester.getSize(find.bySemanticsLabel(label));
      expect(size.width, greaterThanOrEqualTo(48), reason: label);
      expect(size.height, greaterThanOrEqualTo(48), reason: label);
    }
  });

  testWidgets('close calls back', (tester) async {
    var closed = 0;
    await tester.pumpWidget(
      _host(_view(onClose: () => closed++), reduceMotion: true),
    );
    await tester.tap(find.bySemanticsLabel(ScanCopy.close));
    expect(closed, 1);
  });

  testWidgets('"Switch to NFC" only when NFC is there to switch to', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_view(), reduceMotion: true));
    expect(find.text(ScanCopy.switchToNfc), findsNothing);

    var switched = 0;
    await tester.pumpWidget(
      _host(_view(onSwitchToNfc: () => switched++), reduceMotion: true),
    );
    await tester.tap(find.text(ScanCopy.switchToNfc));
    expect(switched, 1);
  });

  testWidgets('text scale 2.0 on a small phone: no overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        _view(onSwitchToNfc: () {}),
        reduceMotion: true,
        textScale: 2,
        size: const Size(360, 640),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
