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
  final WatchAppraisal appraisal;
  final File photo;
  double? asking;
  LiveFind(this.appraisal, this.photo);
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
      if (pick != null && auto && !busy) {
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
    try {
      final shot = File((await c.takePicture()).path);
      final photo = await cropPhoto(shot, rect);
      unawaited(shot.delete().then((_) {}, onError: (_) {}));
      final a = await quickValue(widget.storage, photo, onStatus: (s) {
        if (mounted) setState(() => status = s);
      });
      if (!mounted) return;
      if (!a.isWatch) {
        setState(() => message =
            'Qui non vedo un orologio. Avvicinati e tocca il quadrante.');
        return;
      }
      HapticFeedback.mediumImpact();
      final find = LiveFind(a, photo);
      setState(() {
        finds.insert(0, find);
        // I numeri dei riquadri valgono solo finché la fotocamera è la stessa.
        if (id != null && mine == _session) _byId[id] = find;
        current = find;
      });
    } catch (e) {
      if (!mounted || mine != _session) return;
      setState(() {
        // Con un errore l'automatico insisterebbe a vuoto.
        auto = false;
        message = e is MissingKeyException
            ? 'Manca la chiave di Google: collegala nelle Impostazioni.'
            : e is GeminiException
                ? e.message
                : 'Valutazione non riuscita: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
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
      const labels = ['Quadrante'];
      final r = await analyze(context,
          storage: widget.storage, photos: [f.photo], labels: labels);
      if (r == null || !mounted) return;
      final saved = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) => ResultScreen(
                    storage: widget.storage,
                    appraisal: r.appraisal,
                    detailed: r.detailed,
                    photos: [f.photo],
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
            initial: f.asking?.round().toString() ?? ''));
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
                trailing: Text(formatMoney(
                    f.appraisal.displayLikely, f.appraisal.currency)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => current = f);
                },
              ),
          ],
        ),
      );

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
    return Stack(children: [
      for (final b in boxes)
        if (b.id != _busyId || _busyId == null)
          _Frame(
              rect: toScreen(b.rect, view),
              color: _byId[b.id] != null ? gold : Colors.white54,
              label: _byId[b.id] == null
                  ? null
                  : formatMoney(_byId[b.id]!.appraisal.displayLikely,
                      _byId[b.id]!.appraisal.currency)),
      if (busyRect != null)
        _Frame(rect: toScreen(busyRect, view), color: gold, label: '…'),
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
    final text = busy
        ? status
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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
                color: t.colorScheme.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(14)),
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
                      maxLines: 5, overflow: TextOverflow.ellipsis)),
            ]),
          ),
        if (f != null)
          LiveValueCard(
            appraisal: f.appraisal,
            rules: rules,
            photo: f.photo,
            asking: f.asking,
            onAsking: () => _askPrice(f),
            onRules: _editRules,
            onDetails: () => _details(f),
            onLens: () => _lens(f),
            onClose: () => setState(() => current = null),
          ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
                onPressed: cam == null || busy ? null : _scanTable,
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
        child: Container(
          alignment: Alignment.topCenter,
          decoration: BoxDecoration(
              border: Border.all(color: color, width: 2),
              borderRadius: BorderRadius.circular(16)),
          child: label == null ? null : PriceTag(label!),
        ),
      );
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
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: star
                  ? Theme.of(context).colorScheme.primary
                  : Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(8)),
          child: Text(text,
              maxLines: 1,
              style: TextStyle(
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
  const _NumberDialog({required this.title, required this.initial});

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
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(suffixText: '€'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Togli')),
          TextButton(
              onPressed: () => Navigator.pop(context, ctrl.text),
              child: const Text('OK')),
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
        title: const Text('Regole per l\'affare'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _field(margin, 'Guadagno minimo', '€'),
            _field(fee, 'Commissioni di vendita', '%'),
            _field(costs, 'Spedizione e altre spese', '€'),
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
