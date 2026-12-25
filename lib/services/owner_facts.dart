import '../models/appraisal.dart';

/// Dati scritti dal proprietario, che ha l'orologio in mano: valgono più di
/// quello che l'IA crede di leggere nelle foto.
class OwnerFacts {
  final String? caliber;
  final String? reference;
  const OwnerFacts({this.caliber, this.reference});

  static const _link = r"(?:\s*(?:è|e'|:|=|n\.?|numero|del|esatt[oa])\s*|\s+)";

  factory OwnerFacts.parse(String text) {
    String? find(String words, String value) {
      final m = RegExp('(?:^|[^a-zà-ù])(?:$words)$_link($value)',
              caseSensitive: false)
          .firstMatch(text);
      return m?.group(1)?.replaceAll(RegExp(r'[.\-/]+$'), '').trim();
    }

    return OwnerFacts(
      caliber: find(r'calibro|caliber|calibre|cal\.?',
          r'[a-z]{0,3}\d[\da-z.\-/]*'),
      reference: find(r'referenza|reference|riferimento|ref\.?|rif\.?',
          r'[a-z]{0,4}\d[\da-z.\-/]*(?:\s\d{1,3}(?![\da-z]))?'),
    );
  }

  bool get isEmpty => caliber == null && reference == null;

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
