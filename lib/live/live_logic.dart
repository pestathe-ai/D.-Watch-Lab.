import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import '../models/appraisal.dart';

/// Riquadro trovato dal riconoscimento sul telefono, con coordinate da 0 a 1
/// rispetto all'immagine dritta.
class LiveBox {
  final int? id;
  final Rect rect;
  const LiveBox(this.id, this.rect);
}

double iou(Rect a, Rect b) {
  final i = a.intersect(b);
  if (i.width <= 0 || i.height <= 0) return 0;
  final inter = i.width * i.height;
  return inter / (a.width * a.height + b.width * b.height - inter);
}

/// Posizione dell'anteprima che riempie lo schermo (come BoxFit.cover).
/// [aspect] = larghezza / altezza dell'immagine dritta.
Rect coverRect(Size screen, double aspect) {
  var w = screen.width;
  var h = w / aspect;
  if (h < screen.height) {
    h = screen.height;
    w = h * aspect;
  }
  return Rect.fromLTWH(
      (screen.width - w) / 2, (screen.height - h) / 2, w, h);
}

/// Da coordinate 0-1 dell'immagine a coordinate dello schermo.
Rect toScreen(Rect norm, Rect view) => Rect.fromLTRB(
    view.left + norm.left * view.width,
    view.top + norm.top * view.height,
    view.left + norm.right * view.width,
    view.top + norm.bottom * view.height);

/// Dal punto toccato sullo schermo a coordinate 0-1 dell'immagine.
Offset toNorm(Offset p, Rect view) => Offset(
    ((p.dx - view.left) / view.width).clamp(0.0, 1.0),
    ((p.dy - view.top) / view.height).clamp(0.0, 1.0));

/// Area attorno al punto toccato quando non c'è un riquadro.
Rect rectAround(Offset norm, double aspect, {double width = 0.5}) =>
    Rect.fromCenter(center: norm, width: width, height: width * aspect);

/// Ritaglio in pixel con un margine attorno all'orologio, dentro la foto.
Rect cropPixels(Rect norm, Size image, {double margin = 0.25}) {
  final r = Rect.fromLTRB(norm.left * image.width, norm.top * image.height,
      norm.right * image.width, norm.bottom * image.height);
  final m = math.max(r.width, r.height) * margin;
  final out = Rect.fromLTRB(
    (r.left - m).clamp(0.0, image.width),
    (r.top - m).clamp(0.0, image.height),
    (r.right + m).clamp(0.0, image.width),
    (r.bottom + m).clamp(0.0, image.height),
  );
  // Riquadro troppo piccolo o fuori foto: meglio tutta l'immagine.
  if (out.width < 32 || out.height < 32) return Offset.zero & image;
  return out;
}

/// Decide quando un orologio inquadrato è fermo abbastanza da valutarlo da
/// solo, senza ripetere quelli già visti (ogni analisi consuma la quota IA).
class AutoPicker {
  final Duration hold;
  AutoPicker({this.hold = const Duration(milliseconds: 900)});

  final Set<int> _done = {};
  final Map<int, (Rect, DateTime)> _lastSeen = {};
  int? _id;
  Rect? _start;
  DateTime? _since;

  /// L'orologio puntato, in attesa che resti fermo.
  int? get holding => _id;

  void markDone(int id) => _done.add(id);

  /// Se il riquadro ha cambiato numero ma è lo stesso orologio di poco fa,
  /// restituisce il numero vecchio.
  int? inheritedFrom(LiveBox b, DateTime now) {
    if (b.id == null || _done.contains(b.id)) return null;
    for (final id in _done) {
      final s = _lastSeen[id];
      if (s == null) continue;
      if (now.difference(s.$2) < const Duration(milliseconds: 1500) &&
          iou(s.$1, b.rect) > 0.4) {
        return id;
      }
    }
    return null;
  }

  /// Aggiorna con i riquadri del fotogramma; restituisce quello da valutare.
  LiveBox? update(List<LiveBox> boxes, DateTime now) {
    LiveBox? best;
    var bestDist = double.infinity;
    for (final b in boxes) {
      if (b.id == null) continue;
      final area = b.rect.width * b.rect.height;
      final d = (b.rect.center - const Offset(0.5, 0.5)).distance;
      if (!_done.contains(b.id) &&
          area > 0.03 &&
          area < 0.9 &&
          d < 0.25 &&
          d < bestDist) {
        best = b;
        bestDist = d;
      }
    }
    for (final b in boxes) {
      if (b.id != null) _lastSeen[b.id!] = (b.rect, now);
    }
    if (best == null) {
      _id = null;
      return null;
    }
    if (best.id != _id || iou(best.rect, _start!) < 0.5) {
      _id = best.id;
      _start = best.rect;
      _since = now;
      return null;
    }
    return now.difference(_since!) >= hold ? best : null;
  }
}

/// Regole per capire se conviene comprare (modificabili nell'app).
class DealRules {
  final double minMargin; // guadagno minimo voluto, in euro
  final double feePercent; // commissioni di vendita
  final double fixedCosts; // spedizione, pulizia, revisione…

  /// Il calcolo per la rivendita è facoltativo: di norma conta solo il valore.
  final bool resale;
  const DealRules(
      {this.minMargin = 50,
      this.feePercent = 5,
      this.fixedCosts = 10,
      this.resale = false});

  double netFrom(double salePrice) =>
      salePrice * (1 - feePercent / 100) - fixedCosts;
}

enum Verdict { buy, haggle, leave, check }

/// Con la sola marca il prezzo mescola modelli diversissimi: non è un valore.
bool modelKnown(WatchAppraisal a) =>
    a.model.trim().isNotEmpty || (a.reference ?? '').trim().isNotEmpty;

/// Sa il codice esatto, oppure solo il tipo di orologio ("Seiko 5 Automatic")?
bool exactModel(WatchAppraisal a) => (a.reference ?? '').trim().isNotEmpty;

/// Una riga di dettagli già noti: "anni '60 · carica manuale · acciaio".
String quickFacts(WatchAppraisal a) => [
      a.era,
      a.movement,
      if ((a.caliber ?? '').isNotEmpty)
        a.caliber!.toLowerCase().startsWith('cal')
            ? a.caliber
            : 'calibro ${a.caliber}',
      a.caseMaterial,
    ].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');

/// Riconoscimento debole: vale la pena un secondo parere.
bool needsSecondLook(WatchAppraisal a) => !modelKnown(a) || a.confidence < 60;

/// Il migliore fra due riconoscimenti dello stesso orologio.
WatchAppraisal better(WatchAppraisal a, WatchAppraisal b) {
  if (!b.isWatch) return a;
  if (modelKnown(a) != modelKnown(b)) return modelKnown(b) ? b : a;
  return b.confidence > a.confidence ? b : a;
}

/// Prezzo massimo da pagare per avere il guadagno voluto. Parte dal valore
/// basso della forbice, per prudenza. Null se non conviene a nessun prezzo.
double? maxBuyPrice(WatchAppraisal a, DealRules r) {
  if (!modelKnown(a)) return null;
  final base = a.displayLow ?? a.displayLikely;
  if (base == null) return null;
  final v = r.netFrom(base) - r.minMargin;
  return v >= 1 ? v.floorToDouble() : null;
}

/// Guadagno netto al prezzo più probabile.
double? marginAt(WatchAppraisal a, double asking, DealRules r) {
  final l = a.displayLikely;
  return l == null ? null : r.netFrom(l) - asking;
}

Verdict judge(WatchAppraisal a, double asking, DealRules r) {
  if (!modelKnown(a)) return Verdict.check;
  final likely = marginAt(a, asking, r);
  if (likely == null) return Verdict.check;
  if (likely < r.minMargin) {
    return likely > 0 ? Verdict.haggle : Verdict.leave;
  }
  // Margine buono, ma solo se il riconoscimento e il prezzo sono solidi.
  if (a.confidence < 60 || !a.hasMarket) return Verdict.check;
  final max = maxBuyPrice(a, r);
  return max != null && asking <= max ? Verdict.buy : Verdict.haggle;
}

/// Com'è il prezzo chiesto rispetto al valore, senza pensare a rivendere.
enum PriceView { good, fair, high, check }

PriceView viewPrice(WatchAppraisal a, double asking) {
  final low = a.displayLow, high = a.displayHigh;
  if (!modelKnown(a) ||
      a.confidence < 60 ||
      !a.hasMarket ||
      low == null ||
      high == null) {
    return PriceView.check;
  }
  return asking <= low
      ? PriceView.good
      : asking <= high
          ? PriceView.fair
          : PriceView.high;
}

/// Un orologio trovato nella foto di tutto il banco.
class TableWatch {
  final Rect rect; // 0-1
  final String name;
  final int confidence;
  final double? low;
  final double? high;
  const TableWatch(
      {required this.rect,
      required this.name,
      required this.confidence,
      this.low,
      this.high});

  double? get mid => low != null && high != null ? (low! + high!) / 2 : null;

  /// Abbastanza riconosciuto da mostrare un prezzo.
  bool get known => name.isNotEmpty && confidence >= 40 && (mid ?? 0) > 0;
}

/// Legge la risposta dell'IA. I riquadri sono [ymin, xmin, ymax, xmax] 0-1000.
List<TableWatch> parseTable(Map<String, dynamic> json) {
  final list = json['watches'];
  if (list is! List) return const [];
  final out = <TableWatch>[];
  for (final e in list.whereType<Map>()) {
    final b = e['box'];
    if (b is! List || b.length != 4) continue;
    final v = b.map(parseNumber).toList();
    if (v.contains(null)) continue;
    double c(int i) => (v[i]! / 1000).clamp(0.0, 1.0);
    final rect = Rect.fromLTRB(c(1), c(0), c(3), c(2));
    if (rect.width < 0.01 || rect.height < 0.01) continue;
    if (out.any((w) => iou(w.rect, rect) > 0.7)) continue;
    var low = parseNumber(e['price_low']);
    var high = parseNumber(e['price_high']);
    if (low != null && high != null && low > high) (low, high) = (high, low);
    out.add(TableWatch(
      rect: rect,
      name: (e['name'] ?? '').toString().trim(),
      confidence: (parseNumber(e['confidence']) ?? 0).round().clamp(0, 100),
      low: low,
      high: high,
    ));
  }
  return out;
}

/// Quello che merita di essere preso in mano per primo.
TableWatch? bestOf(List<TableWatch> items) {
  final k = items.where((w) => w.known).toList()
    ..sort((a, b) => b.mid!.compareTo(a.mid!));
  return k.firstOrNull;
}

/// Prova più strade per la stessa risposta: parte con la prima e, se fallisce
/// o non risponde entro [wait], avvia anche la successiva. Vince la prima che
/// riesce, quindi una strada lenta non blocca tutto.
Future<T> hedge<T>(List<Future<T> Function()> ways,
    {Duration wait = const Duration(seconds: 5)}) {
  final done = Completer<T>();
  Object? firstError;
  StackTrace? firstTrace;
  Timer? timer;
  var next = 0, failed = 0;
  late void Function() start;
  start = () {
    timer?.cancel();
    if (done.isCompleted || next >= ways.length) return;
    final way = ways[next++];
    if (next < ways.length) timer = Timer(wait, start);
    Future<T>.sync(way).then((v) {
      timer?.cancel();
      if (!done.isCompleted) done.complete(v);
    }, onError: (Object e, StackTrace t) {
      firstError ??= e;
      firstTrace ??= t;
      failed++;
      if (done.isCompleted) return;
      if (failed == ways.length) {
        timer?.cancel();
        done.completeError(firstError!, firstTrace);
      } else if (failed == next) {
        start(); // nessun'altra in corso: inutile aspettare
      }
    });
  };
  start();
  return done.future;
}
