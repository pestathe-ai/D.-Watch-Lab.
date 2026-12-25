import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';

import '../models/appraisal.dart';
import '../screens/analyze_screen.dart';
import '../screens/result_screen.dart';
import '../services/appraisal_runner.dart';
import '../services/gemini_client.dart';
import '../services/storage.dart';
import 'live_card.dart';
import 'live_logic.dart';
import 'live_service.dart';
import 'table_screen.dart';

/// Un orologio già valutato in questa sessione.
class LiveFind {
  WatchAppraisal appraisal;
  /// La prima è il quadrante, poi fondello o movimento.
  List<File> photos;
  File get photo => photos.first;
  double? asking;

  /// Il prezzo è ancora provvisorio: eBay o il secondo parere sono in corso.
  bool pending = false;

  /// Tempi in secondi, per capire dove si perde tempo.
  String timing = '';
  LiveFind(this.appraisal, this.photos);
}

/// Mercatino live: inquadri un orologio e compare quanto vale.
class LiveScreen extends StatefulWidget {
  final Storage storage;
  final VoidCallback onSaved;
  const LiveScreen({super.key, required this.storage, required this.onSaved});

  @override
  State<LiveScreen> createState() => LiveScreenState();
}

class LiveScreenState extends State<LiveScreen> with WidgetsBindingObserver {
  /// Dopo tante analisi automatiche si ferma, per non finire la quota IA.
  static const autoLimit = 25;

  CameraController? cam;
  ObjectDetector? _detector;
  int _session = 0;
  bool _suspended = false;
  bool _detecting = false;

  /// Fotogrammi analizzati (usato anche dal test sull'emulatore).
  int framesDone = 0;
  String? detectorError;
  String? cameraError;

  AutoPicker _picker = AutoPicker();
  List<LiveBox> boxes = const [];
  final Map<int, LiveFind> _byId = {};
  final List<LiveFind> finds = [];
  LiveFind? current;

  bool auto = true;

  /// Orologio a cui aggiungere la foto del fondello.
  LiveFind? _addTo;
  int _autoCount = 0;
  bool torch = false;
  bool busy = false;
  Rect? _busyRect;
  int? _busyId;
  String status = '';
  String? message;
  DealRules rules = const DealRules();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    widget.storage.loadRules().then((r) {
      if (mounted) setState(() => rules = r);
    });
    unawaited(warmUp(widget.storage));
    _open();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(const []);
    _session++;
    unawaited(_release(cam, _detector));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _close();
    } else if (state == AppLifecycleState.resumed && !_suspended) {
      // Anche dopo aver dato il permesso dalle impostazioni del telefono.
      if (cam == null && (_closed || cameraError != null)) _open();
    }
  }

  bool _closed = false;

  Future<void> _open() async {
    final mine = ++_session;
    _closed = false;
    if (mounted) setState(() => cameraError = null);
    CameraController? c;
    try {
      final all = await availableCameras();
      if (all.isEmpty) throw CameraException('none', 'Nessuna fotocamera');
      final back = all.firstWhere(
          (d) => d.lensDirection == CameraLensDirection.back,
          orElse: () => all.first);
      c = CameraController(back, ResolutionPreset.veryHigh,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await c.initialize();
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await c.setFlashMode(FlashMode.off);
      if (!mounted || mine != _session) {
        await c.dispose();
        return;
      }
      _detector = ObjectDetector(
          options: ObjectDetectorOptions(
              mode: DetectionMode.stream,
              classifyObjects: false,
              multipleObjects: true));
      _picker = AutoPicker();
      _byId.clear();
      setState(() {
        cam = c;
        torch = false;
      });
      final rotation = InputImageRotationValue.fromRawValue(
              back.sensorOrientation) ??
          InputImageRotation.rotation90deg;
      await c.startImageStream((f) => _onFrame(f, rotation, mine));
    } catch (e) {
      if (cam == null) unawaited(_release(c, null));
      if (!mounted || mine != _session) return;
      setState(() => cameraError = e is CameraException &&
              e.code.contains('AccessDenied')
          ? 'Per il Mercatino live serve il permesso della fotocamera. '
              'Attivalo nelle impostazioni del telefono (App → D. Watch Lab → '
              'Autorizzazioni) e torna qui.'
          : 'Fotocamera non disponibile: '
              '${e is CameraException ? e.description : e}');
    }
  }

  void _close() {
    _session++;
    _closed = true;
    final c = cam;
    final d = _detector;
    _detector = null;
    if (mounted) {
      setState(() {
        cam = null;
        boxes = const [];
      });
    }
    unawaited(_release(c, d));
  }

  static Future<void> _release(CameraController? c, ObjectDetector? d) async {
    try {
      await c?.dispose();
    } catch (_) {}
    try {
      await d?.close();
    } catch (_) {}
  }

  /// Rapporto larghezza/altezza dell'immagine in verticale.
  double get _aspect => 1 / (cam?.value.aspectRatio ?? 16 / 9);

  Future<void> _onFrame(
      CameraImage f, InputImageRotation rotation, int mine) async {
    final d = _detector;
    if (_detecting || d == null || mine != _session) return;
    _detecting = true;
    try {
      final found = await d.processImage(InputImage.fromBytes(
        bytes: f.planes.first.bytes,
        metadata: InputImageMetadata(
          size: Size(f.width.toDouble(), f.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: f.planes.first.bytesPerRow,
        ),
      ));
      if (!mounted || mine != _session) return;
      final turned = rotation == InputImageRotation.rotation90deg ||
          rotation == InputImageRotation.rotation270deg;
      final w = (turned ? f.height : f.width).toDouble();
      final h = (turned ? f.width : f.height).toDouble();
      final now = DateTime.now();
      final list = [
        for (final o in found)
          LiveBox(
              o.trackingId,
              Rect.fromLTRB(o.boundingBox.left / w, o.boundingBox.top / h,
                  o.boundingBox.right / w, o.boundingBox.bottom / h)),
      ];
      for (final b in list) {
        final old = _picker.inheritedFrom(b, now);
        if (old != null) {
          _picker.markDone(b.id!);
          final known = _byId[old];
          if (known != null) _byId[b.id!] = known;
        }
      }
      final pick = _picker.update(list, now);
      framesDone++;
      detectorError = null;
      setState(() => boxes = list);
      if (pick != null && auto && !busy && _addTo == null) {
        if (_autoCount >= autoLimit) {
          setState(() {
            auto = false;
            message = 'Automatico in pausa dopo $autoLimit orologi, per non '
                'finire la quota dell\'IA. Tocca un orologio o riattivalo.';
          });
        } else {
          _autoCount++;
          unawaited(_evaluate(pick.rect, pick.id));
        }
      }
    } catch (e) {
      // Il tocco funziona comunque anche senza riquadri.
      detectorError = '$e';
    } finally {
      _detecting = false;
    }
  }

  Future<void> _evaluate(Rect rect, int? id) async {
    final c = cam;
    if (busy || c == null) return;
    final mine = _session;
    HapticFeedback.selectionClick();
    if (id != null) _picker.markDone(id);
    setState(() {
      busy = true;
      _busyRect = rect;
      _busyId = id;
      status = 'Riconosco l\'orologio…';
      message = null;
    });
    final clock = Stopwatch()..start();
    String secs() => (clock.elapsedMilliseconds / 1000)
        .toStringAsFixed(1)
        .replaceAll('.', ',');
    final target = _addTo;
    LiveFind? find = target;
    if (target != null) setState(() => status = 'Leggo il fondello…');
    try {
      final shot = File((await c.takePicture()).path);
      final photo = await cropPhoto(shot, rect,
          maxSide: _addTo == null ? 1024 : 1600);
      unawaited(shot.delete().then((_) {}, onError: (_) {}));
      // Due foto dietro al massimo: bastano fondello e movimento.
      final photos = target == null
          ? [photo]
          : [target.photo, ...target.photos.skip(1).take(1), photo];
      final photoTime = secs();
      var firstTime = '';
      final a = await quickValue(widget.storage, photos, onUpdate: (v) {
        if (!mounted) return;
        setState(() {
          final f = find;
          if (f != null) {
            if (firstTime.isEmpty) firstTime = secs();
            f
              ..appraisal = v
              ..photos = photos
              ..pending = true;
            current = f;
            return;
          }
          // Appena sa che orologio è lo mostra, il prezzo si affina dopo.
          firstTime = secs();
          HapticFeedback.mediumImpact();
          final n = find = LiveFind(v, photos)..pending = true;
          finds.insert(0, n);
          // I numeri dei riquadri valgono solo con la stessa fotocamera.
          if (id != null && mine == _session) _byId[id] = n;
          current = n;
        });
      });
      if (!mounted) return;
      if (!a.isWatch) {
        setState(() => message =
            'Qui non vedo un orologio. Avvicinati e tocca il quadrante.');
        return;
      }
      setState(() {
        find?.appraisal = a;
        find?.timing = 'foto $photoTime s, nome $firstTime s, '
            'prezzo ${secs()} s';
      });
    } catch (e) {
      if (!mounted || mine != _session) return;
      setState(() {
        // Con un errore l'automatico insisterebbe a vuoto.
        final paused = auto ? ' Automatico in pausa.' : '';
        auto = false;
        message = (e is MissingKeyException
            ? 'Manca la chiave di Google: collegala nelle Impostazioni.'
            : e is GeminiException
                ? e.message
                : 'Valutazione non riuscita: $e') +
            paused;
      });
    } finally {
      if (mounted) {
        setState(() {
          _addTo = null;
          find?.pending = false;
          busy = false;
          _busyRect = null;
          _busyId = null;
        });
      }
    }
  }

  void _tap(Offset p, Rect view) {
    final n = toNorm(p, view);
    cam?.setFocusPoint(n).catchError((_) {});
    if (_addTo != null) {
      _evaluate(rectAround(n, _aspect, width: 0.8), null);
      return;
    }
    final hit = boxes.where((b) => b.rect.contains(n)).toList()
      ..sort((a, b) => (a.rect.width * a.rect.height)
          .compareTo(b.rect.width * b.rect.height));
    if (hit.isNotEmpty) {
      final known = _byId[hit.first.id];
      if (known != null && known != current) {
        setState(() => current = known);
        return;
      }
      _evaluate(hit.first.rect, hit.first.id);
    } else {
      _evaluate(rectAround(n, _aspect), null);
    }
  }

  /// Apre un'altra schermata liberando la fotocamera, poi la riaccende.
  Future<T?> _away<T>(Future<T?> Function() open) async {
    _suspended = true;
    _close();
    try {
      return await open();
    } finally {
      _suspended = false;
      if (mounted) unawaited(_open());
    }
  }

  Future<void> _details(LiveFind f) async {
    await _away<void>(() async {
      final labels = [
        'Quadrante',
        for (final _ in f.photos.skip(1)) 'Fondello o movimento',
      ];
      final r = await analyze(context,
          storage: widget.storage, photos: f.photos, labels: labels);
      if (r == null || !mounted) return;
      final saved = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) => ResultScreen(
                    storage: widget.storage,
                    appraisal: r.appraisal,
                    detailed: r.detailed,
                    photos: f.photos,
                    labels: labels,
                  )));
      if (saved == true) widget.onSaved();
    });
  }

  Future<void> _lens(LiveFind f) async {
    try {
      await openLens(f.photo);
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Google Lens non si apre su questo telefono.');
      }
    }
  }

  Future<void> _scanTable() async {
    final c = cam;
    if (c == null || busy) return;
    setState(() {
      busy = true;
      status = 'Scatto la foto del banco…';
      message = null;
    });
    File? photo;
    try {
      photo = await cropPhoto(File((await c.takePicture()).path), null,
          maxSide: 1920);
    } catch (e) {
      if (mounted) setState(() => message = 'Foto non riuscita: $e');
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (photo == null) return;
    final file = photo;
    final picked = await _away<LiveFind>(() => Navigator.push<LiveFind>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                TableScreen(storage: widget.storage, photo: file))));
    if (picked != null && mounted) {
      setState(() {
        finds.insert(0, picked);
        current = picked;
      });
    }
  }

  Future<void> _askPrice(LiveFind f) async {
    final v = await showDialog<String>(
        context: context,
        builder: (_) => _NumberDialog(
            title: 'Quanto chiede il venditore?',
            initial: f.asking?.round().toString() ?? '',
            onRules: _editRules));
    if (v == null || !mounted) return;
    setState(() => f.asking = parseNumber(v));
  }

  Future<void> _editRules() async {
    final r = await showDialog<DealRules>(
        context: context, builder: (_) => _RulesDialog(rules: rules));
    if (r == null) return;
    await widget.storage.saveRules(r);
    if (mounted) setState(() => rules = r);
  }

  void _showFinds() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            for (final f in finds)
              ListTile(
                leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(f.photo,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        cacheWidth: 150)),
                title: Text(f.appraisal.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Text(
                    modelKnown(f.appraisal)
                        ? formatMoney(
                            f.appraisal.displayLikely, f.appraisal.currency)
                        : 'Da capire',
                    style: Theme.of(ctx).textTheme.titleMedium),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => current = f);
                },
              ),
          ],
        ),
      );

  /// Mostra uno stato preciso nelle prove e nelle anteprime.
  @visibleForTesting
  void preview({LiveFind? find, String? working}) => setState(() {
        current = find;
        busy = working != null;
        status = working ?? '';
        message = null;
      });

  Future<void> _toggleTorch() async {
    try {
      await cam?.setFlashMode(torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => torch = !torch);
    } catch (_) {
      if (mounted) setState(() => message = 'Torcia non disponibile.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(builder: (_, box) {
        final view = coverRect(box.biggest, _aspect);
        final c = cam;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (c != null)
              Positioned.fromRect(
                rect: view,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _tap(d.localPosition + view.topLeft, view),
                  child: CameraPreview(c),
                ),
              )
            else if (cameraError == null)
              const Center(child: CircularProgressIndicator()),
            if (c != null) IgnorePointer(child: _overlay(view)),
            if (cameraError != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(cameraError!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: _open, child: const Text('Riprova')),
                  ]),
                ),
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_topBar(), const Spacer(), _bottom()],
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _overlay(Rect view) {
    final gold = Theme.of(context).colorScheme.primary;
    // Durante l'analisi il riquadro segue l'orologio, se è ancora visibile.
    final live = boxes.where((b) => b.id != null && b.id == _busyId);
    final busyRect = live.isNotEmpty ? live.first.rect : _busyRect;
    final valued =
        boxes.where((b) => _byId[b.id] != null && b.id != _busyId).toList();
    // Solo l'orologio puntato, non ogni oggetto sul tavolo.
    final aimed = busy || !auto
        ? const <LiveBox>[]
        : boxes.where((b) => b.id != null && b.id == _picker.holding).toList();
    final aiming = !busy && current == null && valued.isEmpty && aimed.isEmpty;
    return Stack(children: [
      if (aiming)
        Align(
          alignment: const Alignment(0, -0.2),
          child: SizedBox.square(
              dimension: view.width.clamp(0, 420) * 0.55,
              child: const CustomPaint(painter: _FramePainter(Colors.white))),
        ),
      for (final b in aimed)
        _Frame(rect: toScreen(b.rect, view), color: Colors.white),
      for (final b in valued)
        _Frame(
            rect: toScreen(b.rect, view),
            color: gold,
            label: modelKnown(_byId[b.id]!.appraisal)
                ? formatMoney(_byId[b.id]!.appraisal.displayLikely,
                    _byId[b.id]!.appraisal.currency)
                : '?'),
      if (busyRect != null)
        _Frame(rect: toScreen(busyRect, view), color: gold),
    ]);
  }

  Widget _topBar() => Row(children: [
        IconButton.filledTonal(
            tooltip: 'Indietro',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back)),
        const Spacer(),
        FilterChip(
          label: const Text('Automatico'),
          selected: auto,
          onSelected: (v) => setState(() {
            auto = v;
            if (v) _autoCount = 0;
            message = null;
          }),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
            tooltip: 'Torcia',
            onPressed: cam == null ? null : _toggleTorch,
            icon: Icon(torch ? Icons.flash_on : Icons.flash_off)),
      ]);

  Widget _bottom() {
    final t = Theme.of(context);
    final f = current;
    final refining = busy && f != null && f.pending;
    final text = busy
        ? (refining ? null : status)
        : _addTo != null
            ? 'Gira l\'orologio e tocca il codice sul fondello o il '
                'movimento.'
            : message ??
            (f != null
                ? null
                : auto
                    ? 'Tieni un orologio fermo al centro, oppure toccalo.'
                    : 'Tocca un orologio per sapere quanto vale.');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text != null)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
                color: t.colorScheme.surface,
                borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              if (busy) ...[
                const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
              ],
              Expanded(
                  child: Text(text,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodyLarge)),
            ]),
          ),
        // Mentre valuta il prossimo, il valore di prima confonderebbe.
        if (_addTo != null && !busy)
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size(96, 48)),
                onPressed: () => setState(() => _addTo = null),
                child: const Text('Annulla')),
          ),
        if (f != null && _addTo == null && (!busy || refining) ||
            f != null && refining)
          LiveValueCard(
            appraisal: f.appraisal,
            rules: rules,
            photo: f.photo,
            pending: f.pending,
            timing: f.timing,
            asking: f.asking,
            onAsking: () => _askPrice(f),
            onDetails: () => _details(f),
            onLens: () => _lens(f),
            onBack: () => setState(() {
              _addTo = f;
              message = null;
            }),
            onClose: () => setState(() => current = null),
          ),
        if (!busy && _addTo == null) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
                onPressed: cam == null ? null : _scanTable,
                icon: const Icon(Icons.grid_view),
                label: const Text('Tutto il banco',
                    maxLines: 1, overflow: TextOverflow.ellipsis)),
          ),
          if (finds.isNotEmpty) ...[
            const SizedBox(width: 8),
            IconButton.filledTonal(
                tooltip: 'Orologi visti',
                onPressed: _showFinds,
                icon: Badge(
                    label: Text('${finds.length}'),
                    child: const Icon(Icons.history))),
          ],
        ]),
        ],
      ],
    );
  }
}

class _Frame extends StatelessWidget {
  final Rect rect;
  final Color color;
  final String? label;
  const _Frame({required this.rect, required this.color, this.label});

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
        rect: rect,
        child: CustomPaint(
          painter: _FramePainter(color),
          child: label == null
              ? null
              : Align(
                  alignment: Alignment.topCenter, child: PriceTag(label!)),
        ),
      );
}

/// Quattro angoli con un bordo scuro: si vedono sia al sole che su sfondi
/// chiari, e lasciano libero l'orologio.
class _FramePainter extends CustomPainter {
  final Color color;
  const _FramePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final l = (size.shortestSide * 0.22).clamp(8.0, 36.0);
    final r = l / 2;
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(0, l)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..lineTo(l, 0)
      ..moveTo(w - l, 0)
      ..lineTo(w - r, 0)
      ..quadraticBezierTo(w, 0, w, r)
      ..lineTo(w, l)
      ..moveTo(w, h - l)
      ..lineTo(w, h - r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(w - l, h)
      ..moveTo(l, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h - r)
      ..lineTo(0, h - l);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
        path,
        p
          ..color = Colors.black54
          ..strokeWidth = 6);
    canvas.drawPath(
        path,
        p
          ..color = color
          ..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.color != color;
}

class PriceTag extends StatelessWidget {
  final String text;
  final bool star;
  const PriceTag(this.text, {super.key, this.star = false});

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          margin: const EdgeInsets.all(4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
              color: star
                  ? Theme.of(context).colorScheme.primary
                  : Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(8)),
          child: Text(text,
              maxLines: 1,
              style: TextStyle(
                  fontSize: 18,
                  color: star
                      ? Theme.of(context).colorScheme.onPrimary
                      : Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700)),
        ),
      );
}

class _NumberDialog extends StatefulWidget {
  final String title;
  final String initial;
  final VoidCallback onRules;
  const _NumberDialog(
      {required this.title, required this.initial, required this.onRules});

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(suffixText: '€'),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
            const SizedBox(height: 8),
            TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onRules();
                },
                child: const Text('Vuoi rivenderlo?')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Togli prezzo')),
          TextButton(
              onPressed: () => Navigator.pop(context, ctrl.text),
              child: const Text('Confronta')),
        ],
      );
}

class _RulesDialog extends StatefulWidget {
  final DealRules rules;
  const _RulesDialog({required this.rules});

  @override
  State<_RulesDialog> createState() => _RulesDialogState();
}

class _RulesDialogState extends State<_RulesDialog> {
  late bool resale = widget.rules.resale;
  late final margin =
      TextEditingController(text: '${widget.rules.minMargin.round()}');
  late final fee =
      TextEditingController(text: '${widget.rules.feePercent.round()}');
  late final costs =
      TextEditingController(text: '${widget.rules.fixedCosts.round()}');

  @override
  void dispose() {
    margin.dispose();
    fee.dispose();
    costs.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label, String unit) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label, suffixText: unit),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Calcolo per rivendere'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostra quanto pagare per guadagnarci'),
              value: resale,
              onChanged: (v) => setState(() => resale = v),
            ),
            if (resale) ...[
              const SizedBox(height: 12),
              _field(margin, 'Guadagno minimo', '€'),
              _field(fee, 'Commissioni di vendita', '%'),
              _field(costs, 'Spedizione e altre spese', '€'),
            ],
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annulla')),
          TextButton(
              onPressed: () => Navigator.pop(
                  context,
                  DealRules(
                    resale: resale,
                    minMargin: (parseNumber(margin.text) ??
                            widget.rules.minMargin)
                        .clamp(0, 100000)
                        .toDouble(),
                    feePercent: (parseNumber(fee.text) ??
                            widget.rules.feePercent)
                        .clamp(0, 90)
                        .toDouble(),
                    fixedCosts: (parseNumber(costs.text) ??
                            widget.rules.fixedCosts)
                        .clamp(0, 100000)
                        .toDouble(),
                  )),
              child: const Text('Salva')),
        ],
      );
}
