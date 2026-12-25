import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:d_watch_lab/live/live_card.dart';
import 'package:d_watch_lab/live/live_logic.dart';
import 'package:d_watch_lab/main.dart' show buildTheme;
import 'package:d_watch_lab/models/appraisal.dart';
import 'package:d_watch_lab/models/market.dart';
import 'package:d_watch_lab/services/gemini_client.dart';
import 'package:d_watch_lab/services/prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

WatchAppraisal watch(
        {int confidence = 85, bool market = true, bool exact = true}) =>
    WatchAppraisal(
      isWatch: true,
      brand: 'Ruhla',
      model: 'Chronograph',
      reference: exact ? 'R-4' : null,
      confidence: confidence,
      priceLow: 180,
      priceHigh: 240,
      priceLikely: 210,
      market: market
          ? MarketPrice(
              likely: 220,
              low: 200,
              high: 240,
              count: 8,
              scanned: 20,
              query: 'q',
              listings: const [],
              date: DateTime(2026))
          : null,
    );

void main() {
  const rules = DealRules(
      minMargin: 50, feePercent: 5, fixedCosts: 10, resale: true);

  test('anteprima a tutto schermo: andata e ritorno delle coordinate', () {
    final v = coverRect(const Size(400, 900), 9 / 16);
    expect(v.height, 900);
    expect(v.width, closeTo(506.25, 0.01));
    expect(v.left, lessThan(0));
    const n = Rect.fromLTRB(0.3, 0.2, 0.6, 0.5);
    final back = toNorm(toScreen(n, v).topLeft, v);
    expect(back.dx, closeTo(0.3, 1e-9));
    expect(back.dy, closeTo(0.2, 1e-9));
  });

  test('ritaglio: margine e bordi della foto', () {
    final r = cropPixels(
        const Rect.fromLTRB(0, 0, 0.5, 0.25), const Size(1000, 2000));
    expect(r, const Rect.fromLTRB(0, 0, 625, 625));
    expect(cropPixels(Rect.zero, const Size(100, 100)).width, 100);
  });

  group('automatico', () {
    final t0 = DateTime(2026);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));
    const box = LiveBox(1, Rect.fromLTRB(0.3, 0.3, 0.7, 0.7));

    test('parte solo se fermo, una volta sola', () {
      final p = AutoPicker();
      expect(p.update([box], at(0)), isNull);
      expect(p.update([box], at(500)), isNull);
      expect(p.update([box], at(950))?.id, 1);
      p.markDone(1);
      expect(p.update([box], at(3000)), isNull);
      expect(p.update([box], at(5000)), isNull);
    });

    test('ignora oggetti ai bordi, minuscoli o in movimento', () {
      final p = AutoPicker();
      const side = LiveBox(2, Rect.fromLTRB(0, 0, 0.3, 0.3));
      const tiny = LiveBox(3, Rect.fromLTRB(0.45, 0.45, 0.55, 0.55));
      p.update([side, tiny], at(0));
      expect(p.update([side, tiny], at(2000)), isNull);
      p.update([box], at(3000));
      const moved = LiveBox(1, Rect.fromLTRB(0.45, 0.45, 0.85, 0.85));
      expect(p.update([moved], at(4500)), isNull);
    });

    test('stesso orologio con numero nuovo: non lo rivaluta', () {
      final p = AutoPicker()..markDone(1);
      p.update([box], at(0));
      const again = LiveBox(9, Rect.fromLTRB(0.31, 0.3, 0.71, 0.7));
      expect(p.inheritedFrom(again, at(300)), 1);
      expect(p.inheritedFrom(again, at(5000)), isNull);
    });
  });

  test('vintage per tipo: linea, epoca e forma, non tutta la marca', () {
    Listing l(String t, double p) => Listing(title: t, price: p, url: t);
    final all = [
      for (var i = 0; i < 4; i++)
        l('Vintage Seiko 5 Automatic square day date n$i', 80.0 + i),
      l('Seiko 5 Sports SRPD55 new', 220),
      l('Seiko Presage Cocktail', 350),
      l('Vintage Seiko 5 round', 60),
    ];
    const groups = [
      ['seiko 5'],
      ['vintage', '21 jewels'],
      ['square', 'quadrato'],
    ];
    final m = matchListings(all,
        brand: 'Seiko',
        model: '5 Automatic quadrato',
        hints: const MarketHints(groups: groups));
    expect(m.length, 4);
    // Senza abbastanza annunci quadrati allarga la forma, non la linea.
    final wide = matchListings(all.skip(1).toList(),
        brand: 'Seiko',
        model: '5 Automatic quadrato',
        hints: const MarketHints(groups: groups));
    expect(wide.length, 4);
    expect(wide.any((e) => e.title.contains('Presage')), isFalse);
    final a = WatchAppraisal.fromJson({'must_groups': groups});
    expect(WatchAppraisal.fromJson(a.toJson()).hints.groups, groups);
  });

  group('strade in parallelo', () {
    const w = Duration(milliseconds: 40);
    test('una lenta non blocca', () async {
      final t = Stopwatch()..start();
      final r = await hedge<int>([
        () => Future.delayed(const Duration(seconds: 2), () => 1),
        () async => 2,
      ], wait: w);
      expect(r, 2);
      expect(t.elapsedMilliseconds, lessThan(1000));
    });
    test('se la prima va bene la seconda non parte', () async {
      var second = false;
      final r = await hedge<int>([
        () async => 1,
        () async {
          second = true;
          return 2;
        },
      ], wait: w);
      await Future<void>.delayed(w * 2);
      expect(r, 1);
      expect(second, isFalse);
    });
    test('se falliscono tutte dice il primo errore', () {
      expect(
          hedge<int>([
            () async => throw StateError('a'),
            () async => throw ArgumentError('b'),
          ], wait: w),
          throwsStateError);
    });
  });

  testWidgets('solo il tipo: valore indicativo, senza inventare il codice',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: LiveValueCard(
          appraisal: watch(exact: false),
          rules: const DealRules(),
          onAsking: () {},
          onDetails: () {},
          onLens: () {},
              onBack: () {},
          onClose: () {},
        ),
      ),
    ));
    expect(find.text('Circa 220 €'), findsOneWidget);
    expect(find.text('Per quello esatto tocca Fondello.'), findsOneWidget);
  });

  test('dettagli rapidi letti dalla risposta', () {
    final a = WatchAppraisal.fromJson({
      'brand': 'Longines',
      'reference': '8490-1',
      'era': "anni '60",
      'movement': 'carica manuale',
      'caliber': '490',
      'case_material': 'acciaio',
    });
    expect(quickFacts(a),
        "anni '60 · carica manuale · calibro 490 · acciaio");
    expect(quickFacts(WatchAppraisal.fromJson(a.toJson())), quickFacts(a));
    expect(quickFacts(WatchAppraisal.fromJson({'brand': 'X'})), '');
    expect(exactModel(a), isTrue);
  });

  test('referenza scritta con spazio o trattino', () {
    final m = matchListings([
      for (final t in ['Longines 8490 1', 'Longines ref. 8490-1', 'Longines 84901'])
        Listing(title: t, price: 400, url: t),
      const Listing(title: 'Longines Flagship', price: 900, url: 'f'),
    ], brand: 'Longines', model: '', reference: '8490-1');
    expect(m.length, 3);
  });

  test('certezza scritta da 0 a 1 o da 0 a 100', () {
    int c(String v) =>
        WatchAppraisal.fromJson(extractJson('{"confidence": $v}')!).confidence;
    expect(c('0.95'), 95);
    expect(c('1'), 100);
    expect(c('85'), 85);
    expect(c('0'), 0);
    expect(
        parseTable(extractJson('{"watches":[{"box":[0,0,500,500],'
                '"confidence":0.8}]}')!)
            .single
            .confidence,
        80);
  });

  test('sola marca: niente prezzo massimo né COMPRA', () {
    final j = watch().toJson()
      ..['model'] = ''
      ..['reference'] = null;
    final a = WatchAppraisal.fromJson(j);
    expect(modelKnown(a), isFalse);
    expect(needsSecondLook(a), isTrue);
    expect(maxBuyPrice(a, rules), isNull);
    expect(judge(a, 5, rules), Verdict.check);
    expect(better(a, watch(confidence: 40)).model, 'Chronograph');
    expect(better(watch(confidence: 40), a).model, 'Chronograph');
  });

  group('affare', () {
    test('prezzo massimo prudente, dal valore basso', () {
      // 200 - 5% - 10 - 50 = 130
      expect(maxBuyPrice(watch(), rules), 130);
      expect(maxBuyPrice(watch(), const DealRules(minMargin: 500)), isNull);
    });
    test('giudizio', () {
      expect(judge(watch(), 5, rules), Verdict.buy);
      expect(judge(watch(), 140, rules), Verdict.haggle);
      expect(judge(watch(), 190, rules), Verdict.haggle);
      expect(judge(watch(), 300, rules), Verdict.leave);
      expect(judge(watch(confidence: 30), 5, rules), Verdict.check);
      expect(judge(watch(market: false), 5, rules), Verdict.check);
    });
  });

  test('prezzo chiesto rispetto al valore, senza rivendita', () {
    expect(viewPrice(watch(), 150), PriceView.good);
    expect(viewPrice(watch(), 220), PriceView.fair);
    expect(viewPrice(watch(), 300), PriceView.high);
    expect(viewPrice(watch(confidence: 30), 5), PriceView.check);
  });

  testWidgets('di norma niente guadagni: solo valore e confronto',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: LiveValueCard(
          appraisal: watch(),
          rules: const DealRules(),
          asking: 150,
          onAsking: () {},
          onDetails: () {},
          onLens: () {},
              onBack: () {},
          onClose: () {},
        ),
      ),
    ));
    expect(find.text('Buon prezzo'), findsOneWidget);
    expect(find.text('70 € sotto il valore'), findsOneWidget);
    expect(find.textContaining('guadagn'), findsNothing);
    for (final e in find.byType(TextButton).evaluate()) {
      expect(e.size!.height, greaterThanOrEqualTo(48));
    }
  });

  test('banco: riquadri letti, doppioni e dati rotti scartati', () {
    final l = parseTable({
      'watches': [
        {
          'box': [100, 200, 300, 400],
          'name': 'Seiko 5',
          'confidence': 80,
          'price_low': 90,
          'price_high': 60
        },
        {'box': [101, 201, 300, 400], 'name': 'doppione'},
        {'box': [1, 2], 'name': 'rotto'},
        {'box': [500, 500, 600, 600], 'name': 'Omega', 'confidence': 20,
          'price_low': 900, 'price_high': 1000},
      ]
    });
    expect(l.length, 2);
    expect(l.first.rect, const Rect.fromLTRB(0.2, 0.1, 0.4, 0.3));
    expect(l.first.mid, 75);
    // L'Omega è incerto: niente prezzo e non viene consigliato.
    expect(bestOf(l)!.name, 'Seiko 5');
  });

  test('findWatches chiede e legge il JSON', () async {
    final c = GeminiClient('k', client: MockClient((req) async {
      expect(req.url.path, contains('m:generateContent'));
      return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '{"watches":[{"box":[0,0,500,500],"name":"X"}]}'}
                  ]
                }
              }
            ]
          }),
          200);
    }));
    final r = await c.findWatches(
        model: 'm', photo: PhotoInput('b', Uint8List.fromList([1])));
    expect(r.single.name, 'X');
  });

  testWidgets('modello incerto: il valore è un forse', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: LiveValueCard(
          appraisal: watch(confidence: 45),
          rules: const DealRules(),
          onAsking: () {},
          onDetails: () {},
          onLens: () {},
              onBack: () {},
          onClose: () {},
        ),
      ),
    ));
    expect(find.text('Forse 220 €'), findsOneWidget);
    expect(find.text('220 €'), findsNothing);
  });

  testWidgets('scheda con la sola marca non mostra un valore', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: LiveValueCard(
          appraisal: WatchAppraisal.fromJson(watch(exact: false).toJson()..['model'] = ''),
          rules: rules,
          onAsking: () {},
          onDetails: () {},
          onLens: () {},
              onBack: () {},
          onClose: () {},
        ),
      ),
    ));
    expect(find.text('Modello non riconosciuto'), findsOneWidget);
    expect(find.text('220 €'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final asking in [null, 5.0]) {
    testWidgets('scheda su schermo piccolo e testo grande ($asking)',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: LiveValueCard(
              appraisal: watch(),
              rules: rules,
              asking: asking,
              onAsking: () {},
                  onDetails: () {},
              onLens: () {},
              onBack: () {},
              onClose: () {},
            ),
          ),
        ),
      ));
      expect(find.text('220 €'), findsOneWidget);
      expect(find.text('Lens'), findsOneWidget);
      expect(find.textContaining('130 €'), findsOneWidget);
      expect(find.text('Compra'),
          asking == null ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
