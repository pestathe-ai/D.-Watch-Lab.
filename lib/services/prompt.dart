import 'dart:convert';

/// Tipi di foto guidate: più angolazioni = stima più precisa.
class PhotoSlot {
  final String key;
  final String label;
  final String hint;
  final bool required;
  const PhotoSlot(this.key, this.label, this.hint, {this.required = false});
}

const photoSlots = <PhotoSlot>[
  PhotoSlot('dial', 'Quadrante', 'Frontale, dritto, senza riflessi',
      required: true),
  PhotoSlot('caseback', 'Fondello', 'Incisioni, numeri, eventuale vetro'),
  PhotoSlot('side', 'Lato e corona', 'Corona, pulsanti, spessore cassa'),
  PhotoSlot('clasp', 'Fibbia / bracciale', 'Logo e codici sulla chiusura'),
  PhotoSlot('lugs', 'Tra le anse', 'Numero di referenza e seriale'),
  PhotoSlot('papers', 'Scatola / garanzia', 'Documenti e scatola originali'),
];

String buildPrompt({
  required List<String> slotLabels,
  String extraInfo = '',
  bool box = false,
  bool papers = false,
  bool webSearch = true,
}) {
  final photos = <String>[
    for (var i = 0; i < slotLabels.length; i++)
      'Foto ${i + 1}: ${slotLabels[i]}',
  ].join('\n');
  final extra = extraInfo.trim().isEmpty ? 'nessuna' : extraInfo.trim();
  final search = webSearch
      ? 'Usa la ricerca Google per verificare la referenza e trovare prezzi '
          'REALI recenti di esemplari usati (Chrono24, aste, rivenditori, '
          'annunci venduti). Basa la forbice su quei prezzi.'
      : 'Non hai accesso al web: stima i prezzi dalle tue conoscenze del '
          'mercato e abbassa la confidenza di conseguenza.';

  return '''
Sei un perito orologiaio esperto del mercato dell'usato in Europa.
Analizza le foto di un orologio, identificalo con precisione e stimane il
valore di mercato ATTUALE come usato, cioè il prezzo tipico degli annunci
online (eBay, Chrono24, Subito) per lo stesso modello in condizioni simili.
Non sottostimare: non dare il prezzo di realizzo in svendita.

Foto fornite:
$photos

Dati CERTI del proprietario, che ha l'orologio in mano (se le foto sembrano
dire altro, hai letto male tu): $extra
Scatola originale: ${box ? 'sì' : 'no'} – Garanzia/documenti: ${papers ? 'sì' : 'no'}

Metodo:
1. Leggi con attenzione ogni scritta: marca, nome modello, testi sul
   quadrante, incisioni sul fondello, numeri tra le anse, codici sulla fibbia.
2. Referenza e calibro: SOLO se incisi e leggibili nelle foto o indicati dal
   proprietario. Le incisioni possono essere capovolte: ruotale prima di
   leggere, e distingui bene 4/9, 5/9, 0/6/8. Altrimenti null.
3. Elenca fino a 3 modelli alternativi solo se davvero plausibili, coerenti
   con epoca e calibro. Mai referenze inventate o "o simile"; se non ne hai,
   lascia la lista vuota.
4. $search
5. Considera condizioni visibili, scatola e documenti (full set vale di più).
6. Cerca segnali di possibile falso o parti non originali (font del
   quadrante, allineamento, data, finiture, incisioni, logo della corona).
   NON dichiarare mai l'orologio autentico: puoi solo segnalare dubbi.
7. Se mancano angolazioni utili, indica quali foto aggiungere.
8. Sii onesto: se la foto è scarsa o il modello è incerto, abbassa la
   confidenza e allarga la forbice. Non inventare referenze.
Attenzione ai vintage senza nome di modello: il valore dipende da epoca,
calibro, materiale e condizioni del quadrante, non dai modelli moderni della
stessa marca. Un quadrante rovinato o restaurato abbassa molto il prezzo.
Se la foto non mostra un orologio, metti is_watch a false.

Rispondi SOLO con un oggetto JSON valido, testi in italiano, numeri senza
simboli, prezzi in EUR, con questi campi:
{
  "is_watch": true,
  "brand": "",
  "model": "",
  "reference": "o null",
  "caliber": "o null",
  "era": "anno o periodo stimato",
  "case_material": "",
  "dial": "colore e tipo di quadrante",
  "condition": "giudizio sulle condizioni visibili: cerca macchie, umidità, ruggine, graffi",
  "defects": "nessuno|lieve|evidente|grave: quanto i difetti abbassano il valore",
  "confidence": 0,
  "alternatives": [{"name": "", "probability": 0}],
  "price_low": 0,
  "price_high": 0,
  "price_likely": 0,
  "retail_new": "prezzo di listino del nuovo o null",
  "currency": "EUR",
  "price_rationale": "come hai ricavato la forbice, 2-3 frasi",
  "comparables": ["esempi di prezzi reali trovati, con fonte"],
  "red_flags": [{"severity": "alta|media|bassa", "description": ""}],
  "authenticity_note": "giudizio prudente, 1-2 frasi",
  "more_photos": ["foto da aggiungere per migliorare la stima"],
  "search_query": "come un venditore titolerebbe l'annuncio su eBay",
  "must_words": ["parole tipiche dei titoli di annunci dello stesso tipo"],
  "exclude_words": ["modelli della stessa marca da non confondere"]
}
confidence = quanto sei sicuro dell'identificazione (0-100).
'''
      .trim();
}

/// Estrae il primo oggetto JSON da una risposta (anche se dentro ```json).
Map<String, dynamic>? extractJson(String text) {
  final j = _firstJson(text);
  if (j == null) return null;
  _percent(j, 'confidence');
  for (final e in [
    if (j['watches'] is List) ...j['watches'] as List,
    if (j['alternatives'] is List) ...j['alternatives'] as List,
  ].whereType<Map>()) {
    _percent(e, 'confidence');
    _percent(e, 'probability');
  }
  return j;
}

/// I modelli a volte scrivono la certezza da 0 a 1 (0.95) invece che da 0 a
/// 100: senza questa correzione 0.95 diventava "1%".
void _percent(Map m, String key) {
  final v = m[key];
  final n = v is num ? v : num.tryParse('$v');
  if (n != null && n > 0 && n <= 1) m[key] = (n * 100).round();
}

Map<String, dynamic>? _firstJson(String text) {
  var t = text.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  final start = t.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inStr = false;
  var esc = false;
  for (var i = start; i < t.length; i++) {
    final c = t[i];
    if (inStr) {
      if (esc) {
        esc = false;
      } else if (c == '\\') {
        esc = true;
      } else if (c == '"') {
        inStr = false;
      }
      continue;
    }
    if (c == '"') {
      inStr = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) {
        final candidate = t.substring(start, i + 1);
        try {
          final v = jsonDecode(candidate);
          if (v is Map) return Map<String, dynamic>.from(v);
        } catch (_) {
          // Prova a ripulire virgole finali.
          final cleaned = candidate.replaceAllMapped(
              RegExp(r',\s*([}\]])'), (m) => m.group(1)!);
          try {
            final v = jsonDecode(cleaned);
            if (v is Map) return Map<String, dynamic>.from(v);
          } catch (_) {}
        }
        return null;
      }
    }
  }
  return null;
}

/// Sceglie il miglior modello Gemini "Flash" disponibile per la chiave.
/// [models] è l'elenco restituito da GET /v1beta/models.
String? pickBestModel(List<Map<String, dynamic>> models) {
  final r = rankModels(models);
  return r.isEmpty ? null : r.first;
}

/// Tutti i modelli Flash adatti, dal migliore al peggiore.
List<String> rankModels(List<Map<String, dynamic>> models) {
  final candidates = <String>[];
  for (final m in models) {
    final name = (m['name'] ?? '').toString().replaceFirst('models/', '');
    final methods = (m['supportedGenerationMethods'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const [];
    if (!methods.contains('generateContent')) continue;
    if (!name.startsWith('gemini')) continue;
    if (!name.contains('flash')) continue;
    const bad = ['image', 'tts', 'audio', 'live', 'embedding', 'thinking-exp',
        'robotics', 'omni', 'computer'];
    if (bad.any(name.contains)) continue;
    candidates.add(name);
  }
  if (candidates.isEmpty) return const [];

  int score(String n) {
    var s = 0;
    final v = RegExp(r'gemini-(\d+(?:\.\d+)?)').firstMatch(n);
    if (v != null) s += (double.parse(v.group(1)!) * 100).round();
    if (n.contains('lite')) s -= 30; // meno preciso
    if (n.contains('preview') || n.contains('exp')) s -= 20;
    if (RegExp(r'-\d{3}$').hasMatch(n)) s -= 1; // versioni fissate
    if (n == 'gemini-flash-latest') s += 100000;
    if (n.contains('latest')) s += 5;
    return s;
  }

  candidates.sort((a, b) => score(b).compareTo(score(a)));
  return candidates.toSet().toList();
}

/// Richiesta lampo: solo identificazione, risposta minima.
String buildIdentifyPrompt({String extraInfo = ''}) {
  final extra = extraInfo.trim().isEmpty ? '' : '\nDati CERTI del proprietario, prevalgono sulle foto: ${extraInfo.trim()}';
  return '''
Sei un esperto di orologi usati. Identifica l'orologio leggendo con cura le
scritte e osservando stile, epoca, cassa e quadrante.$extra
Rispondi SOLO con JSON, senza altro testo:
$_identifyFields'''
      .trim();
}

const _identifyFields = '''
{"is_watch": true, "dial_text": [], "brand": "", "model": "",
 "reference": null, "era": "", "confidence": 0,
 "movement": "", "caliber": null, "case_material": "", "condition": "",
 "defects": "nessuno", "authenticity_note": "", "search_query": "", "must_groups": [],
 "must_words": [], "exclude_words": [], "price_low": 0, "price_high": 0}
- dial_text: PRIMA trascrivi scritte e simboli leggibili, anche capovolti.
- model: linea ricavata dalle scritte, senza marca (es. "Submariner Date";
  scudetto 5 di Seiko = "5 Automatic"), più la forma se insolita
  ("5 Automatic quadrato"). "" solo se c'è unicamente la marca.
- reference, caliber: SOLO se incisi e leggibili nelle foto, altrimenti null.
  Mai indovinarli.
- era: es. "anni '60". case_material: es. "acciaio".
- movement: "carica manuale", "automatico" o "quarzo".
- confidence: intero 0-100 su marca e modello.
- condition: difetti che VEDI, massimo 10 parole, altrimenti "".
- defects: nessuno, lieve, evidente o grave (macchie, ruggine, ridipinto).
- authenticity_note: solo con più foto (le altre sono fondello o movimento):
  codice, calibro e quadrante sono coerenti? Massimo 18 parole.
- search_query: titolo di un annuncio eBay per QUESTO tipo.
- must_groups: 1-3 gruppi di sinonimi (it, en, de), dal più importante:
  linea, epoca o movimento, forma. Il titolo giusto ne ha uno per gruppo. Es.
  [["seiko 5"],["vintage","21 jewels","197"],["square","quadrato","eckig"]]
- must_words: 2-5 parole di cui una nel titolo (es. "vintage", "194").
- exclude_words: collezioni della marca di altra epoca o fascia di prezzo.
- price_low/price_high: forbice in EUR da usato in queste condizioni.
Se non è un orologio, is_watch false.''';

/// Il modello più rapido disponibile (Flash-Lite più recente, altrimenti il
/// primo della classifica).
String? pickFastModel(List<Map<String, dynamic>> models) {
  final ranked = rankModels(models);
  final lite = ranked.where((n) => n.contains('lite')).toList();
  if (lite.isNotEmpty) return lite.first;
  return ranked.isEmpty ? null : ranked.first;
}

/// Foto di tutto il banco: posizione e stima grezza di ogni orologio.
const tablePrompt = '''
Sei un esperto di orologi usati. La foto mostra il banco di un mercatino.
Trova gli orologi visibili (massimo 25, prima quelli più interessanti per chi
compra e rivende). Rispondi SOLO con JSON:
{"watches": [{"box": [ymin, xmin, ymax, xmax], "name": "", "confidence": 0,
 "price_low": 0, "price_high": 0}]}
- box: posizione dell'orologio, numeri interi da 0 a 1000.
- name: marca e modello SOLO se li leggi o li riconosci davvero, altrimenti "".
- confidence: 0-100, quanto sei sicuro del nome. Se l'orologio è piccolo o
  sfocato deve essere bassa: non tirare a indovinare.
- price_low/price_high: forbice in EUR come usato; 0 se non lo riconosci.
Se non ci sono orologi: {"watches": []}.''';
