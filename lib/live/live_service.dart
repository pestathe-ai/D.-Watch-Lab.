import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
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

/// Connessione riusata: evita di riaprirla a ogni orologio.
final _net = http.Client();
final Map<String, String> _models = {};

/// Prepara chiavi e modelli mentre la fotocamera si apre.
Future<void> warmUp(Storage storage) async {
  try {
    final s = await storage.loadSettings();
    if (s.apiKey.trim().isEmpty) return;
    final c = GeminiClient(s.apiKey.trim(), client: _net);
    if ((await storage.loadFastModel()).isEmpty) {
      await storage.saveFastModel(await c.resolveFastModel());
    }
    await _mainModel(c, s);
  } catch (_) {
    // Si riproverà al primo orologio.
  }
}

/// Valore rapido di un orologio. Chiama [onUpdate] appena sa qualcosa: prima
/// il riconoscimento con la stima dell'IA, poi i prezzi di eBay.
Future<WatchAppraisal> quickValue(Storage storage, List<File> photos,
    {void Function(String)? onStatus,
    void Function(WatchAppraisal)? onUpdate}) async {
  final settings = await storage.loadSettings();
  if (settings.apiKey.trim().isEmpty) throw MissingKeyException();
  final inputs = await loadPhotos(
      photos, [for (final _ in photos) _label]);
  final main = GeminiClient(settings.apiKey.trim(), client: _net);
  final backups = await storage.loadBackupKeys();
  final alt = await storage.loadAlt();

  Future<WatchAppraisal> fast(GeminiClient c) async {
    var model = await storage.loadFastModel();
    if (model.isEmpty) {
      model = await c.resolveFastModel();
      await storage.saveFastModel(model);
    }
    try {
      return await c.identify(model: model, photos: inputs, maxPhotos: 3);
    } on GeminiException catch (e) {
      if (e.status != 404) rethrow;
      // Modello ritirato: ne cerco uno nuovo.
      model = await c.resolveFastModel();
      await storage.saveFastModel(model);
      return c.identify(model: model, photos: inputs, maxPhotos: 3);
    }
  }

  // Una sola richiesta al modello preciso, anche se serve due volte.
  Future<WatchAppraisal>? preciseRun;
  Future<WatchAppraisal> precise() => preciseRun ??= () async {
        return main.identify(
            model: await _mainModel(main, settings),
            photos: inputs,
            maxPhotos: 3);
      }();

  var a = await hedge<WatchAppraisal>([
    () => fast(main),
    precise,
    for (final k in backups) () => fast(GeminiClient(k, client: _net)),
    if (alt != null) () => AltClient(alt).appraise(photos: inputs),
  ]);
  if (!a.isWatch) return a;
  onUpdate?.call(a);

  // Prezzi e secondo parere partono insieme.
  final market = addMarketPrice(storage, a, onStatus: onStatus)
      .timeout(const Duration(seconds: 12), onTimeout: () => (a, null))
      .then((r) => r.$1);
  if (!needsSecondLook(a)) return market;
  final second = precise().then<WatchAppraisal?>((v) => v)
      .timeout(const Duration(seconds: 10), onTimeout: () => null)
      .catchError((_) => null);
  final first = await market;
  onUpdate?.call(first);
  final b = await second;
  if (b == null || !identical(better(a, b), b)) return first;
  onUpdate?.call(b);
  final (r, _) = await addMarketPrice(storage, b, onStatus: onStatus)
      .timeout(const Duration(seconds: 12), onTimeout: () => (b, null));
  return r;
}

Future<String> _mainModel(GeminiClient c, Settings s) async =>
    s.model.trim().isNotEmpty
        ? s.model.trim()
        : _models[c.apiKey] ??= await c.resolveModel();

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
