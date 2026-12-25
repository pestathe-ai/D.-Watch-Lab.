import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/appraisal.dart';
import '../services/alt_client.dart';
import '../services/appraisal_runner.dart';
import '../services/gemini_client.dart';
import '../services/storage.dart';
import 'live_logic.dart';

const _label = 'Orologio inquadrato dal vivo';

Uint8List _encode((ByteData, int, int) a) => img.encodeJpg(
    img.Image.fromBytes(
        width: a.$2,
        height: a.$3,
        bytes: a.$1.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba),
    quality: 85);

/// Ritaglia [norm] (coordinate 0-1) dalla foto e salva un JPEG leggero.
/// Con [norm] nullo tiene tutta la foto.
Future<File> cropPhoto(File source, Rect? norm, {double maxSide = 1024}) async {
  final codec = await ui.instantiateImageCodec(await source.readAsBytes());
  final image = (await codec.getNextFrame()).image;
  final size = Size(image.width.toDouble(), image.height.toDouble());
  final src = norm == null ? Offset.zero & size : cropPixels(norm, size);
  final k = (maxSide / src.longestSide).clamp(0.0, 1.0);
  final w = (src.width * k).round().clamp(1, 8192);
  final h = (src.height * k).round().clamp(1, 8192);
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(
      image,
      src,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium);
  final pic = rec.endRecording();
  final small = await pic.toImage(w, h);
  final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
  pic.dispose();
  small.dispose();
  image.dispose();
  codec.dispose();
  final jpg = await compute(_encode, (data!, w, h));
  final dir = await getTemporaryDirectory();
  final out = File(
      p.join(dir.path, 'live_${DateTime.now().microsecondsSinceEpoch}.jpg'));
  await out.writeAsBytes(jpg);
  return out;
}

/// Valore rapido di un orologio: riconoscimento lampo + annunci eBay.
Future<WatchAppraisal> quickValue(Storage storage, File photo,
    {void Function(String)? onStatus}) async {
  final settings = await storage.loadSettings();
  if (settings.apiKey.trim().isEmpty) throw MissingKeyException();
  final inputs = await loadPhotos([photo], [_label]);
  final main = GeminiClient(settings.apiKey.trim());
  final backups = await storage.loadBackupKeys();
  final alt = await storage.loadAlt();

  Future<WatchAppraisal> fast(GeminiClient c) async {
    var model = await storage.loadFastModel();
    if (model.isEmpty) {
      model = await c.resolveFastModel();
      await storage.saveFastModel(model);
    }
    try {
      return await c.identify(model: model, photos: inputs);
    } on GeminiException catch (e) {
      if (e.status != 404) rethrow;
      // Modello ritirato: ne cerco uno nuovo.
      model = await c.resolveFastModel();
      await storage.saveFastModel(model);
      return c.identify(model: model, photos: inputs);
    }
  }

  var a = await tryInOrder<WatchAppraisal>([
    ('', () => fast(main)),
    (
      'Riprovo con un altro modello…',
      () async => main.identify(
          model: await _mainModel(main, settings), photos: inputs)
    ),
    for (final k in backups)
      ('Uso la chiave di riserva…', () => fast(GeminiClient(k))),
    if (alt != null)
      (
        'Uso ${alt.provider.label}…',
        () => AltClient(alt).appraise(photos: inputs)
      ),
  ], onStatus: onStatus);
  if (!a.isWatch) return a;
  if (needsSecondLook(a)) {
    // Il modello veloce non è sicuro: chiedo a quello più preciso.
    onStatus?.call('Guardo meglio il modello…');
    try {
      a = better(
          a,
          await main.identify(
              model: await _mainModel(main, settings), photos: inputs));
    } catch (_) {
      // Quota finita o rete lenta: tengo il primo risultato.
    }
  }
  final (r, _) = await addMarketPrice(storage, a, onStatus: onStatus);
  return r;
}

Future<String> _mainModel(GeminiClient c, Settings s) async =>
    s.model.trim().isNotEmpty ? s.model.trim() : await c.resolveModel();

/// Trova tutti gli orologi nella foto del banco.
Future<List<TableWatch>> scanTable(Storage storage, File photo,
    {void Function(String)? onStatus}) async {
  final settings = await storage.loadSettings();
  if (settings.apiKey.trim().isEmpty) throw MissingKeyException();
  final input = (await loadPhotos([photo], ['Banco del mercatino'])).first;
  final main = GeminiClient(settings.apiKey.trim());
  final backups = await storage.loadBackupKeys();
  return tryInOrder<List<TableWatch>>([
    (
      '',
      () async => main.findWatches(
          model: await _mainModel(main, settings), photo: input)
    ),
    (
      'Riprovo con un altro modello…',
      () async => main.findWatches(
          model: await main.resolveFastModel(), photo: input)
    ),
    for (final k in backups)
      (
        'Uso la chiave di riserva…',
        () async {
          final c = GeminiClient(k);
          return c.findWatches(model: await c.resolveModel(), photo: input);
        }
      ),
  ], onStatus: onStatus);
}

/// Apre Google Lens (gratis) con la foto dell'orologio già ritagliata.
/// Restituisce "lens", oppure "menu" se l'app Google non c'è.
Future<String?> openLens(File photo) =>
    const MethodChannel('dwatchlab/lens')
        .invokeMethod<String>('search', photo.path);
