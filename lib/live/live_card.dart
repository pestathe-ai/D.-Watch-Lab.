import 'package:flutter/material.dart';

import '../models/appraisal.dart';
import 'live_logic.dart';

/// Scheda con il valore dell'orologio inquadrato.
class LiveValueCard extends StatelessWidget {
  final WatchAppraisal appraisal;
  final DealRules rules;

  /// Prezzo chiesto dal venditore: facoltativo.
  final double? asking;
  final VoidCallback onAsking;
  final VoidCallback onRules;
  final VoidCallback onDetails;
  final VoidCallback onLens;
  final VoidCallback onClose;

  const LiveValueCard({
    super.key,
    required this.appraisal,
    required this.rules,
    this.asking,
    required this.onAsking,
    required this.onRules,
    required this.onDetails,
    required this.onLens,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = appraisal;
    final dim = TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 13);
    final max = maxBuyPrice(a, rules);
    final value = a.displayLikely;
    final source = a.hasMarket
        ? 'da ${a.market!.count} annunci eBay (prezzi richiesti)'
        : 'stima dell\'IA, da verificare';
    return Material(
      color: t.colorScheme.surface.withValues(alpha: 0.95),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                    [a.title, if (a.reference != null) a.reference!].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
              ),
              IconButton(
                  tooltip: 'Chiudi',
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 20)),
            ]),
            Text(value == null ? 'Valore non trovato' : formatMoney(value, a.currency),
                style: t.textTheme.headlineMedium?.copyWith(
                    color: t.colorScheme.primary, fontWeight: FontWeight.w700)),
            if (a.displayLow != null && a.displayHigh != null)
              Text(
                  'tra ${formatMoney(a.displayLow, a.currency)} e '
                  '${formatMoney(a.displayHigh, a.currency)}, $source',
                  style: dim),
            if (a.confidence < 60)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    'Riconoscimento incerto (${a.confidence}%): avvicinati al '
                    'quadrante e riprova.',
                    style: const TextStyle(
                        color: Color(0xFFFFB86B), fontSize: 13)),
              ),
            const SizedBox(height: 6),
            InkWell(
              onTap: onRules,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                    max == null
                        ? 'Difficile guadagnarci ${formatMoney(rules.minMargin)}. Cambia regole'
                        : 'Per guadagnare ${formatMoney(rules.minMargin)} paga al '
                            'massimo ${formatMoney(max)}. Cambia regole',
                    style: const TextStyle(fontSize: 14)),
              ),
            ),
            if (asking != null) _Judgement(a: a, asking: asking!, rules: rules),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                    onPressed: onLens,
                    icon: const Icon(Icons.image_search, size: 18),
                    label: const Text('Cerca con Lens')),
                TextButton.icon(
                    onPressed: onAsking,
                    icon: const Icon(Icons.sell_outlined, size: 18),
                    label: Text(asking == null
                        ? 'Prezzo chiesto'
                        : 'Chiede ${formatMoney(asking)}')),
                TextButton.icon(
                    onPressed: onDetails,
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Analisi completa')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Judgement extends StatelessWidget {
  final WatchAppraisal a;
  final double asking;
  final DealRules rules;
  const _Judgement(
      {required this.a, required this.asking, required this.rules});

  @override
  Widget build(BuildContext context) {
    final m = marginAt(a, asking, rules);
    final (text, color) = switch (judge(a, asking, rules)) {
      Verdict.buy => ('COMPRA', const Color(0xFF7BD88F)),
      Verdict.haggle => ('TRATTA', const Color(0xFFFFD166)),
      Verdict.leave => ('LASCIA', const Color(0xFFFF8A80)),
      Verdict.check => ('CONTROLLA MEGLIO', const Color(0xFFFFB86B)),
    };
    final detail = m == null
        ? ''
        : m >= 0
            ? 'guadagno stimato ${formatMoney(m)}'
            : 'perdita stimata ${formatMoney(-m)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(text,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w800, fontSize: 16)),
          Text(detail),
        ],
      ),
    );
  }
}
