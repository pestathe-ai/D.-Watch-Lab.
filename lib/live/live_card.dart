import 'dart:io';

import 'package:flutter/material.dart';

import '../models/appraisal.dart';
import '../theme_colors.dart';
import 'live_logic.dart';

/// Scheda con il valore dell'orologio inquadrato.
class LiveValueCard extends StatelessWidget {
  final WatchAppraisal appraisal;
  final DealRules rules;

  /// La foto valutata: chiarisce a quale orologio si riferisce la scheda.
  final File? photo;

  /// Sta ancora controllando il prezzo.
  final bool pending;
  final String timing;

  /// Prezzo chiesto dal venditore: facoltativo.
  final double? asking;
  final VoidCallback onAsking;
  final VoidCallback onDetails;
  final VoidCallback onLens;

  /// Aggiunge la foto di fondello o movimento allo stesso orologio.
  final VoidCallback onBack;
  final VoidCallback onClose;

  const LiveValueCard({
    super.key,
    required this.appraisal,
    required this.rules,
    this.photo,
    this.pending = false,
    this.timing = '',
    this.asking,
    required this.onAsking,
    required this.onDetails,
    required this.onLens,
    required this.onBack,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = appraisal;
    final known = modelKnown(a);
    final value = a.displayLikely;
    final name = [a.title, if (a.reference != null) a.reference!].join(' ');
    final hasRange = a.displayLow != null && a.displayHigh != null;
    final range = hasRange
        ? '${formatMoney(a.displayLow, a.currency)} - '
            '${formatMoney(a.displayHigh, a.currency)}'
        : '';
    final body = t.textTheme.bodyLarge;
    final quiet = t.textTheme.bodyMedium
        ?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final source = a.hasMarket
        ? '${a.market!.count} annunci eBay, prezzi richiesti'
        : 'Stima dell\'IA, da verificare';
    final max = maxBuyPrice(a, rules);
    final facts = quickFacts(a);
    final flaw = (a.condition ?? '').trim();
    final coherence = a.authenticityNote.trim();
    return Material(
      color: t.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (photo != null) ...[
                ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.file(photo!,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        cacheWidth: 220)),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (known && value != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                              '${a.confidence < 60 ? 'Forse ' : exactModel(a) ? '' : 'Circa '}'
                              '${formatMoney(value, a.currency)}',
                              maxLines: 1,
                              style: t.textTheme.displaySmall?.copyWith(
                                  height: 1.1,
                                  color: a.confidence < 60
                                      ? AppColors.warn
                                      : t.colorScheme.primary,
                                  fontWeight: a.confidence < 60
                                      ? FontWeight.w500
                                      : FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ])),
                        )
                      else
                        Text(
                            known
                                ? 'Valore non trovato'
                                : 'Modello non riconosciuto',
                            style: t.textTheme.titleLarge
                                ?.copyWith(color: AppColors.warn)),
                      const SizedBox(height: 2),
                      Text(name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
              IconButton(
                  tooltip: 'Chiudi',
                  onPressed: onClose,
                  icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 12),
            if (facts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(facts,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: body),
              ),
            if (known) ...[
              if (hasRange)
                Text(
                    exactModel(a)
                        ? 'Di solito $range'
                        : 'Orologi di questo tipo: $range',
                    style: body),
              if (!exactModel(a) && !pending)
                Text('Per quello esatto tocca Fondello.',
                    style: quiet),
              Text(pending ? 'Prima stima, controllo i prezzi…' : source,
                  style: quiet),
              if (a.confidence < 60 && !pending) ...[
                const SizedBox(height: 8),
                _Note(
                    icon: Icons.help_outline,
                    text: 'Non sono sicuro del modello (${a.confidence}%). '
                        'Avvicinati al quadrante.'),
              ],
              if (rules.resale)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      max == null
                          ? 'Difficile guadagnarci ${formatMoney(rules.minMargin)}'
                          : 'Per guadagnare ${formatMoney(rules.minMargin)} '
                              'paga al massimo ${formatMoney(max)}',
                      style: body),
                ),
            ] else ...[
              Text('Tocca Fondello per leggere il codice, oppure prova con Lens.',
                  style: body),
              if (hasRange)
                Text('Altri ${a.brand}: $range, non è il valore di questo.',
                    style: quiet),
            ],
            if (asking != null) ...[
              const SizedBox(height: 8),
              _Judgement(a: a, asking: asking!, rules: rules),
            ],
            if (flaw.isNotEmpty) ...[
              const SizedBox(height: 8),
              _Note(
                  icon: Icons.info_outline,
                  text: a.defectsNote.isEmpty
                      ? '$flaw.'
                      : '$flaw. Già tolto il ${a.defects.discount}% '
                          'dalla media.'),
            ],
            if (coherence.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(coherence,
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: quiet),
            ],
            if (timing.isNotEmpty)
              Text('Tempi: $timing', style: quiet),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(children: [
                _Action(Icons.flip_camera_android, 'Fondello', onBack),
                _Action(Icons.image_search, 'Lens', onLens),
                _Action(
                    Icons.sell_outlined,
                    asking == null ? 'Prezzo' : formatMoney(asking),
                    onAsking),
                _Action(Icons.manage_search, 'Dettagli', onDetails),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// Azione larga un terzo della scheda, comoda da toccare con il pollice.
class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _Action(this.icon, this.label, this.onTap);

  @override
  Widget build(BuildContext context) => Expanded(
        child: TextButton(
          style: TextButton.styleFrom(
              minimumSize: const Size(48, 56),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12))),
          onPressed: onTap,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            FittedBox(
                fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)),
          ]),
        ),
      );
}

class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Note({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: AppColors.warn),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: AppColors.warn))),
      ]);
}

class _Judgement extends StatelessWidget {
  final WatchAppraisal a;
  final double asking;
  final DealRules rules;
  const _Judgement(
      {required this.a, required this.asking, required this.rules});

  (String, Color, String) _read() {
    if (rules.resale) {
      final m = marginAt(a, asking, rules);
      final (text, color) = switch (judge(a, asking, rules)) {
        Verdict.buy => ('Compra', AppColors.good),
        Verdict.haggle => ('Tratta', AppColors.warn),
        Verdict.leave => ('Lascia', AppColors.bad),
        Verdict.check => ('Controlla meglio', AppColors.warn),
      };
      return (
        text,
        color,
        m == null || !modelKnown(a)
            ? ''
            : m >= 0
                ? 'guadagno stimato ${formatMoney(m)}'
                : 'perdita stimata ${formatMoney(-m)}'
      );
    }
    final (text, color) = switch (viewPrice(a, asking)) {
      PriceView.good => ('Buon prezzo', AppColors.good),
      PriceView.fair => ('Prezzo giusto', AppColors.warn),
      PriceView.high => ('Caro', AppColors.bad),
      PriceView.check => ('Controlla meglio', AppColors.warn),
    };
    final v = modelKnown(a) ? a.displayLikely : null;
    final d = v == null ? 0.0 : v - asking;
    return (
      text,
      color,
      v == null || d.abs() < 1
          ? ''
          : '${formatMoney(d.abs())} ${d > 0 ? 'sotto' : 'sopra'} il valore'
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final (text, color, detail) = _read();
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(text,
            style: t.textTheme.titleMedium
                ?.copyWith(color: color, fontWeight: FontWeight.w700)),
        if (detail.isNotEmpty) Text(detail, style: t.textTheme.bodyLarge),
      ],
    );
  }
}
