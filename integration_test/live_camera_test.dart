import 'dart:io';

import 'package:d_watch_lab/live/live_screen.dart';
import 'package:d_watch_lab/live/live_service.dart';
import 'package:d_watch_lab/main.dart';
import 'package:d_watch_lab/services/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Prova vera su emulatore: fotocamera, riquadri, scatto e ritaglio.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Mercatino live apre la fotocamera e analizza i fotogrammi',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: LiveScreen(storage: Storage(), onSaved: () {})));
    final s = tester.state<LiveScreenState>(find.byType(LiveScreen));
    s.auto = false;
    for (var i = 0; i < 240 && s.framesDone < 10; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      if (s.cameraError != null) break;
    }
    expect(s.cameraError, isNull);
    expect(s.detectorError, isNull);
    expect(s.framesDone, greaterThanOrEqualTo(10));

    // Scatto durante il flusso e ritaglio.
    final shot = await s.cam!.takePicture();
    final crop = await cropPhoto(
        File(shot.path), const Rect.fromLTRB(0.3, 0.3, 0.7, 0.6));
    expect(await crop.length(), greaterThan(500));

    // Dopo lo scatto i fotogrammi continuano.
    final before = s.framesDone;
    for (var i = 0; i < 60 && s.framesDone < before + 5; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(s.framesDone, greaterThanOrEqualTo(before + 5));
    expect(tester.takeException(), isNull);

    // La foto si può passare a Google Lens (o al menu Condividi).
    expect(await openLens(crop), isIn(['lens', 'menu']));
  });
}
