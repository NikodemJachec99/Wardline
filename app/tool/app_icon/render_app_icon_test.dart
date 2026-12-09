// Renders the launcher icons from the same painter as the Login logo, so the
// icon and the in-app mark never drift apart. Not part of `flutter test`
// (it lives outside test/). Run from app/ after changing the logo:
//
//   flutter test tool/app_icon/render_app_icon_test.dart
//
// iOS: full-bleed square (the system rounds the corners).
// Android: legacy ic_launcher.png (rounded square) and the adaptive icon
// foreground (mark only, inside the 66 dp safe zone of 108 dp). The adaptive
// background colour is res/values/ic_launcher_background.xml.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/core/theme/wl_tokens.dart';
import 'package:wardline/features/auth/presentation/wardline_logo.dart';

Future<void> _render(WardlineLogoPainter painter, int px, String path) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, Size.square(px.toDouble()));
  final image = await recorder.endRecording().toImage(px, px);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final colors = WlTokens.light.colors;
  final fill = colors.primary;
  final mark = colors.onPrimary;

  test('iOS app icon', () async {
    const ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    const sizes = {
      '20x20@1x': 20,
      '20x20@2x': 40,
      '20x20@3x': 60,
      '29x29@1x': 29,
      '29x29@2x': 58,
      '29x29@3x': 87,
      '40x40@1x': 40,
      '40x40@2x': 80,
      '40x40@3x': 120,
      '60x60@2x': 120,
      '60x60@3x': 180,
      '76x76@1x': 76,
      '76x76@2x': 152,
      '83.5x83.5@2x': 167,
      '1024x1024@1x': 1024,
    };
    final square = WardlineLogoPainter(fill: fill, mark: mark, cornerRadius: 0);
    for (final e in sizes.entries) {
      await _render(square, e.value, '$ios/Icon-App-${e.key}.png');
    }
  });

  test('Android launcher icons', () async {
    const res = 'android/app/src/main/res';
    const density = {
      'mdpi': 1.0,
      'hdpi': 1.5,
      'xhdpi': 2.0,
      'xxhdpi': 3.0,
      'xxxhdpi': 4.0,
    };
    final legacy = WardlineLogoPainter(fill: fill, mark: mark);
    // The mark reaches 52.6 of 120 units from the centre (the dots); the
    // safe zone is a 33 dp radius of 108 dp, i.e. 36.7 units.
    final foreground = WardlineLogoPainter(
      fill: fill,
      mark: mark,
      background: false,
      markScale: 0.68,
    );
    for (final e in density.entries) {
      await _render(
        legacy,
        (48 * e.value).round(),
        '$res/mipmap-${e.key}/ic_launcher.png',
      );
      await _render(
        foreground,
        (108 * e.value).round(),
        '$res/mipmap-${e.key}/ic_launcher_foreground.png',
      );
    }
  });
}
