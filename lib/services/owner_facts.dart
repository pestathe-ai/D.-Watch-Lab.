import '../models/appraisal.dart';

/// Dati scritti dal proprietario, che ha l'orologio in mano: valgono più di
/// quello che l'IA crede di leggere nelle foto.
class OwnerFacts {
  final String? caliber;
  final String? reference;

  /// Difetti nominati nelle note (null se non ne parla).
  final Defects? defects;
  const OwnerFacts({this.caliber, this.reference, this.defects});

  static const _link = r"(?:\s*(?:è|e'|:|=|n\.?|numero|del|esatt[oa])\s*|\s+)";

  factory OwnerFacts.parse(String text) {
    String? find(String words, String value) {
      final m = RegExp('(?:^|[^a-zà-ù])(?:$words)$_link($value)',
              caseSensitive: false)
          .firstMatch(text);
      return m?.group(1)?.replaceAll(RegExp(r'[.\-/]+$'), '').trim();
    }

    return OwnerFacts(
      defects: _defects(text),
      caliber: find(r'calibro|caliber|calibre|cal\.?',
          r'[a-z]{0,3}\d[\da-z.\-/]*'),
      reference: find(r'referenza|reference|riferimento|ref\.?|rif\.?',
          r'[a-z]{0,4}\d[\da-z.\-/]*(?:\s\d{1,3}(?![\da-z]))?'),
    );
  }

  static Defects? _defects(String text) {
    var t = text.toLowerCase();
    bool has(String r) => RegExp(r).hasMatch(t);
    final denied = RegExp(
        r'(senza|nessun[ao]?|non ha|no)\s+(\w+\s+)?(macchi\w*|difett\w*|ruggine|graffi\w*|ossidazion\w*|umidit\w*)');
    final clean = denied.hasMatch(t);
    t = t.replaceAll(denied, ' ');
    if (has(r'non funziona|non parte|\bferm[oa]\b|rott[oa]|ridipint|ristampat|'
        r'crepat|grav[ei]|molto rovinat')) {
      return Defects.severe;
    }
    if (has(r'macchi|ruggin|ossid|umidit|corros|rovinat|scrost')) {
      return Defects.visible;
    }
    if (has(r'virat|patina|graffi|usura|segni')) return Defects.light;
    return clean ? Defects.none : null;
  }

  bool get isEmpty =>
      caliber == null && reference == null && defects == null;

  /// Corregge la risposta dell'IA e indirizza la ricerca degli annunci.
  WatchAppraisal apply(WatchAppraisal a) {
    if (isEmpty) return a;
    final j = a.toJson();
    final wrong = <String>[];
    void put(String key, String? value, String? old) {
      if (value == null) return;
      if (old != null && old.toLowerCase() != value.toLowerCase()) {
        wrong.add(old);
      }
      j[key] = value;
    }

    final d = defects;
    if (d != null) {
      // Fra quello che vede l'IA e quello che scrive lui vale il peggiore,
      // salvo che dica chiaramente che non ci sono difetti.
      j['defects'] =
          (d == Defects.none || d.index > a.defects.index ? d : a.defects).name;
    }
    put('caliber', caliber, a.caliber);
    put('reference', reference, a.reference);
    if (caliber != null) {
      // Ultimo gruppo: è il primo a cadere se gli annunci sono pochi.
      j['must_groups'] = [
        ...a.mustGroups,
        ['cal $caliber', 'cal$caliber', 'kal $caliber', caliber],
      ];
      final q = a.searchQuery.trim();
      if (q.isNotEmpty && !q.contains(caliber!)) {
        j['search_query'] = '$q $caliber';
      }
    }
    if (wrong.isNotEmpty) {
      // Quello che l'IA ha dedotto dal dato sbagliato non vale più.
      if (wrong.any(a.authenticityNote.contains)) j['authenticity_note'] = '';
      if (wrong.any(a.priceRationale.contains)) j['price_rationale'] = '';
      j['alternatives'] = const [];
    }
    return WatchAppraisal.fromJson(j);
  }
}
