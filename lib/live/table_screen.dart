import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/appraisal.dart';
import '../services/storage.dart';
import 'live_logic.dart';
import 'live_screen.dart';
import 'live_service.dart';

/// Foto di tutto il banco con una stima su ogni orologio riconosciuto.
class TableScreen extends StatefulWidget {
  final Storage storage;
  final File photo;
  const TableScreen({super.key, required this.storage, required this.photo});

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  double? aspect;
  List<TableWatch>? items;
  TableWatch? busy;
  String status = 'Cerco gli orologi sul banco…';
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      if (aspect == null) {
        final codec =
            await ui.instantiateImageCodec(await widget.photo.readAsBytes());
        final i = (await codec.getNextFrame()).image;
        if (!mounted) return;
        setState(() => aspect = i.width / i.height);
        i.dispose();
        codec.dispose();
      }
      final r = await scanTable(widget.storage, widget.photo, onStatus: _say);
      if (mounted) setState(() => items = r);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  void _say(String s) {
    if (mounted) setState(() => status = s);
  }

  Future<void> _pick(TableWatch w) async {
    if (busy != null) return;
    setState(() {
      busy = w;
      error = null;
      status = 'Calcolo il valore…';
    });
    try {
      final photo = await cropPhoto(widget.photo, w.rect);
      final a = await quickValue(widget.storage, [photo], onStatus: _say);
      if (!mounted) return;
      if (!a.isWatch) {
        setState(() => error =
            'Troppo piccolo per riconoscerlo: inquadralo da vicino.');
        return;
      }
      Navigator.pop(context, LiveFind(a, [photo]));
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = items;
    final best = list == null ? null : bestOf(list);
    final loading = error == null && (list == null || busy != null);
    final text = error ??
        (loading
            ? status
            : list!.isEmpty
                ? 'Nessun orologio trovato. Riprova più da vicino.'
                : best == null
                    ? '${list.length} orologi trovati, ma sono troppo piccoli '
                        'per dare un prezzo. Toccane uno o avvicinati.'
                    : '${list.length} orologi trovati. Parti da: ${best.name}. '
                        'Tocca un orologio per il valore preciso.');
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: const Text('Tutto il banco')),
      body: Column(children: [
        Expanded(
          child: aspect == null
              ? const SizedBox()
              : InteractiveViewer(
                  maxScale: 6,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: aspect!,
                      child: LayoutBuilder(builder: (_, c) {
                        final view = Offset.zero & c.biggest;
                        return Stack(children: [
                          Positioned.fill(
                              child:
                                  Image.file(widget.photo, fit: BoxFit.fill)),
                          for (final w in list ?? const <TableWatch>[])
                            _mark(w, toScreen(w.rect, view), w == best),
                        ]);
                      }),
                    ),
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              if (loading) ...[
                const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
              ],
              Expanded(
                  child: Text(text,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge)),
              if (error != null && list == null)
                TextButton(onPressed: _load, child: const Text('Riprova')),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _mark(TableWatch w, Rect r, bool star) {
    final gold = Theme.of(context).colorScheme.primary;
    return Positioned.fromRect(
      rect: r,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _pick(w),
        child: Container(
          alignment: Alignment.topCenter,
          decoration: BoxDecoration(
              border: Border.all(
                  color: w.known || w == busy ? gold : Colors.white54,
                  width: star || w == busy ? 3 : 1.5),
              borderRadius: BorderRadius.circular(8)),
          child: w.known
              ? PriceTag('~${formatMoney(w.mid)}', star: star)
              : null,
        ),
      ),
    );
  }
}
