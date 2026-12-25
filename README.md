# D. Watch Lab

App Android che stima il valore di un orologio dalle foto, usando l'IA
Google Gemini (piano gratuito). Ispirata al Watch Scanner di Chrono24, con in più
foto multiple, modelli alternativi e segnali di possibile falso.

## Novità v0.9.2
- Il prezzo tiene conto dei difetti (macchie, umidità, ruggine…), visti nelle
  foto o scritti nelle note: lievi -10%, evidenti -20%, gravi -40% sulla media
  degli annunci. Sono percentuali indicative e si cambiano con un tocco.

## Novità v0.9.1
- Quello che scrivi tu vince: "Calibro 490" o "Ref. 8490-1" nelle note
  correggono sempre la lettura dell'IA e guidano la ricerca dei prezzi.
- Niente più referenze inventate ("o simile") tra le alternative.
- Foto di fondello e movimento inviate con più dettaglio.

## Novità v0.9
- Più dettagli nella stessa risposta: epoca, carica, calibro, materiale e
  difetti visibili.
- **Fondello**: aggiunge la foto di fondello o movimento allo stesso orologio,
  legge codice e calibro e controlla se sono coerenti.
- Valutazione più onesta: se il codice non è letto scrive "Circa" e spiega che
  è il valore di orologi simili.

## Novità v0.8.1
- Riconosce anche i vintage senza nome preciso (es. "Seiko 5 Automatic
  quadrato") e li confronta solo con annunci dello stesso tipo. Il codice
  esatto lo dice solo se lo legge, di solito sul fondello.
- Più veloce: il nome e una prima stima compaiono subito, i prezzi eBay dopo.
  Se un'IA tarda oltre 5 secondi ne parte un'altra.
- La scheda mostra i tempi, per capire dove migliorare.

## Novità v0.8
- Mercatino live rifinito: il valore è la cosa più grande, testi più leggibili,
  pulsanti più comodi, mirino ad angoli visibile anche al sole.
- Mentre valuta un orologio non mostra più il valore di quello precedente.
- Il prezzo chiesto si confronta con il valore (Buon prezzo, Prezzo giusto,
  Caro). Il calcolo per rivendere è facoltativo e spento.

## Novità v0.7.1
- Corretta la certezza mostrata come 1% quando l'IA risponde da 0 a 1.
- Se il modello non è riconosciuto l'app lo dice, invece di dare un prezzo
  basato sulla sola marca, e prima chiede un secondo parere a un'IA più precisa.
- Scheda più compatta, con la foto dell'orologio valutato.

## Novità v0.7
- **Mercatino live**: inquadri un orologio e vedi subito quanto vale, con il
  prezzo attaccato all'orologio che si muove. In automatico parte quando lo
  tieni fermo al centro; altrimenti lo tocchi.
- **Tutto il banco**: una foto, una stima su ogni orologio riconosciuto e il
  consiglio su quale guardare per primo.
- **Prezzo massimo da pagare** per avere il guadagno che vuoi (regole
  modificabili). Il prezzo chiesto dal venditore è facoltativo: se lo scrivi,
  compare Compra / Tratta / Lascia / Controlla meglio.
- **Lens** (gratis): apre Google Lens con la foto già ritagliata. I
  prezzi di Lens si leggono lì, l'app non li può usare nel calcolo.
- Limiti: serve internet per il valore; i riquadri seguono al massimo 5 oggetti
  e non solo orologi; da lontano gli orologi sono troppo piccoli per
  riconoscerli. L'automatico si ferma ogni 25 analisi per risparmiare la quota.

## Novità v0.5
- **Prezzo in pochi secondi**: un primo riconoscimento lampo (solo marca,
  modello, referenza) fa partire subito la ricerca eBay; l'analisi completa
  (condizioni, segnali di falso) corre in parallelo e si aggiunge dopo.
- Se l'analisi completa riconosce un modello diverso, il prezzo eBay viene
  ricalcolato da solo.
- Ricerche eBay tutte in parallelo e memorizzate per 24 ore.
- Modalità veloce (Impostazioni), foto più leggere.
- Icona famiglia D. con orologio stile Tank, firma "un'app Dom Studio".
- **Riserva IA gratuita** (Impostazioni → Riserva IA): se Gemini è al limite
  l'app passa da sola a chiavi Gemini di altri progetti e poi a Groq,
  OpenRouter o Mistral (piani gratuiti).

## Novità v0.3
- **Prezzo da annunci reali**: dopo il riconoscimento l'app legge gli annunci
  eBay di Italia e Germania (API gratuita), scarta cinturini, ricambi, lotti e
  prezzi fuori scala e calcola una mediana ponderata (gli usati pesano più dei
  nuovi). Mostra quanti annunci ha usato e li elenca.
- **Chrono24, Subito, eBay e Catawiki dentro l'app** con la ricerca già pronta
  (Chrono24 ordinato per prezzo crescente).
- **Più veloce**: foto più leggere e ragionamento dell'IA ridotto.
- L'IA non sottostima più: senza annunci usa il prezzo tipico di mercato.

Per i prezzi reali servono App ID e Cert ID gratuiti da
https://developer.ebay.com/my/keys (Impostazioni → Prezzi reali da eBay).

## Novità v0.2
- Un tocco per valutare: fotografi il quadrante e l'analisi parte subito.
- Attivazione della chiave gratuita direttamente dalla schermata principale
  (apre Google AI Studio e incolla la chiave dagli appunti).
- Schermata di analisi animata con errori chiari e tasto "Riprova".
- Se Google è occupato l'app riprova da sola e cambia modello.
- "Migliora la stima" nel risultato: aggiungi foto, scatola, documenti e
  rivaluta.
- Ultime valutazioni in home, animazioni più fluide.

## Funzioni (v0.1)
- **Foto guidate**: quadrante (obbligatoria), fondello, lato e corona, fibbia,
  anse, scatola/garanzia. Più foto = stima più precisa.
- **Identificazione**: marca, modello, referenza, calibro, periodo, con
  percentuale di certezza e fino a 3 modelli alternativi.
- **Prezzo**: valore probabile dell'usato, forbice minimo–massimo, prezzo del
  nuovo, motivazione, prezzi di confronto e fonti web (ricerca Google attivabile).
- **Segnali di falso**: dettagli sospetti con gravità (non è un'autenticazione).
- **Collezione**: storico delle valutazioni, valore totale, "Aggiorna il valore"
  per seguire l'andamento nel tempo.
- **Annuncio**: copia un testo pronto per vendere l'orologio.

## Come si usa
1. Installa l'APK dalla pagina *Releases* (`app-arm64-v8a-release.apk`).
2. Prendi una chiave gratuita su https://aistudio.google.com/apikey
3. Incollala in **Impostazioni → Verifica e salva**.
4. Scatta la foto del quadrante e tocca **Valuta**.

## Limiti
- L'API gratuita di eBay mostra gli annunci attivi (prezzi richiesti), non i
  venduti. Chrono24 non ha un'API pubblica: lo apri dentro l'app ma il suo
  prezzo non entra nel calcolo automatico.
- Le stime sono indicative: l'IA può sbagliare referenza o prezzo, soprattutto
  con foto scure, riflessi o modelli rari.
- Il piano gratuito di Gemini ha limiti di richieste al minuto/giorno e Google
  può usare le foto per migliorare i suoi modelli.
- I segnali di falso non sostituiscono l'esame di un perito.
- Dalla v0.7 l'APK è firmato con una chiave privata fissa (secret del
  repository): gli aggiornamenti si installano sopra. Solo il passaggio da una
  versione precedente richiede di disinstallare, perdendo collezione e chiavi.
