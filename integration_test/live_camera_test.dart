import 'dart:io';

import 'package:d_watch_lab/live/live_screen.dart';
import 'package:d_watch_lab/live/live_service.dart';
import 'package:d_watch_lab/main.dart';
import 'package:d_watch_lab/models/appraisal.dart';
import 'package:d_watch_lab/models/market.dart';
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
        debugShowCheckedModeBanner: false,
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

    // Anteprime: lo script cattura lo schermo quando legge SHOT.
    Future<void> capture(String name) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      debugPrint('SHOT:$name');
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(tester.takeException(), isNull);
    }

    WatchAppraisal watch(String model, {int confidence = 88}) => WatchAppraisal(
          isWatch: true,
          brand: 'Seiko',
          model: model,
          reference: model.isEmpty ? null : 'SKX007',
          confidence: confidence,
          priceLow: 180,
          priceHigh: 320,
          priceLikely: 250,
          market: MarketPrice(
              likely: 245,
              low: 190,
              high: 310,
              count: 42,
              scanned: 90,
              query: 'q',
              listings: const [],
              date: DateTime(2026)),
        );
    s.preview();
    await capture('1-pronto');
    s.preview(working: 'Riconosco l\'orologio…');
    await capture('2-analisi');
    final find1 = LiveFind(watch('Diver 200m'), [crop]);
    s.preview(find: find1);
    await capture('3-valore');
    find1.asking = 170;
    s.preview(find: find1);
    await capture('4-prezzo');
    s.preview(find: LiveFind(watch(''), [crop]));
    await capture('5-sconosciuto');
    s.preview(find: LiveFind(watch('Diver 200m', confidence: 45), [crop]));
    await capture('6-incerto');

    final slow = LiveFind(watch('5 Automatic quadrato'), [crop])..pending = true;
    s.preview(find: slow, working: 'x');
    await capture('7-provvisorio');
    final full = LiveFind(
        WatchAppraisal.fromJson(watch('Diver 200m').toJson()
          ..addAll({
            'era': "anni '60",
            'movement': 'carica manuale',
            'caliber': '490',
            'case_material': 'acciaio',
            'condition': 'Macchie sul bordo del quadrante',
            'authenticity_note':
                'Calibro e codice del fondello sono coerenti tra loro.',
          })),
        [crop])
      ..timing = 'foto 0,9 s, nome 2,8 s, prezzo 4,1 s';
    s.preview(find: full);
    await capture('8-dettagli');
    s.preview();

    // La foto si può passare a Google Lens (o al menu Condividi).
    expect(await openLens(crop), isIn(['lens', 'menu']));
  });
}
