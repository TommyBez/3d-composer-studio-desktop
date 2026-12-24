# Orbita

Uno studio musicale per macOS. Ogni oggetto nella scena è legato alla partitura. Selezionalo per ascoltare la parte da sola, aprila con un doppio clic e cambia le note durante la riproduzione.

![Night Drive all'apertura di Orbita](docs/Stage.png)

## Prima sessione

Apri [Orbita.app](dist/Orbita.app) dalla cartella `dist` e premi **Spazio**. Il primo brano è *Night Drive*. Agli avvii successivi ritrovi l'ultima sessione. Tracce, editor e controlli laterali partono chiusi anche quando riapri un progetto.

Per ascoltare una voce reale apri [Backlit](dist/Examples/Backlit.orbita) con **⌘O**. La voce entra nella prima battuta e ritorna armonizzata nella quinta. Seleziona prima *Hook*, poi *Harmony*, e premi **S** su ciascuna per sentirle insieme. La [registrazione originale](Benchmarks/Fixtures/README.md) è inclusa nel progetto. Puoi anche [guardare il video](dist/Examples/Backlit.mp4).

Per costruire un brano da zero premi **⌘N**, poi **⌘K**. Prova queste tre richieste in sequenza.

> Crea quattro battute disco a 122 BPM. Due battute di Dm7, poi Fmaj7 e G. Inizia con accordi sincopati sul levare.

> Keep every note. Switch the chords to a rotary organ with a subtle phaser.

> Aggiungi un basso elettrico con note fantasma. Lascia libero il primo movimento dell'ultima battuta.

**⌘Z** annulla l'intervento. Per salvare una versione usa **⌘S**. [After Hours](dist/Examples/After%20Hours.orbita) è un esempio costruito con undici comandi parlati e parti cantate sintetiche. In [Examples](dist/Examples/Examples.md) trovi sei progetti modificabili con WAV e MIDI, tre video e tre cartelle di tracce separate.

## Suonare e registrare

| Azione | Comando |
| --- | --- |
| Avvia, metti in pausa, ferma e torna all'inizio | Spazio, Spazio, ⇧Spazio |
| Seleziona una parte, apri le note | Clic, doppio clic |
| Mostra tracce, editor, controlli della traccia | T, E, I |
| Apri arrangiamento, piano roll, mixer | 1, 2, 3 |
| Isola o silenzia una parte | S, M |
| Aggiungi uno strumento, modifica accordi e lunghezza | ⌘T, ⌘J |
| Apri gli esempi | ⇧⌘O |
| Scrivi, detta, avvia comandi vocali continui | ⌘K, V, ⇧V |
| Registra audio, canto o MIDI | R |
| Nascondi i controlli, apri la proiezione | F, ⇧⌘P |
| Interrompi l'azione o chiudi i pannelli | Esc |
| Esporta, apri la guida | ⌘E, ⌘/ |

**Per cantare**, usa le cuffie. Premi **R**, scegli *Sing a melody*, *Sing a rhythm* o *Sing a bass line* e aspetta una battuta di conteggio. Le note rimangono modificabili. *Add last take as audio* recupera la registrazione finché rimani nello stesso progetto e non ne fai un'altra. *Record vocals* conserva l'audio originale insieme ai parametri degli effetti. Per usare un file esistente scegli *File → Import Audio* oppure *File → Extract MIDI from Audio*. I risultati migliori si ottengono con una voce isolata e una sola nota per volta.

**Per esportare**, *Keep mix* mantiene i livelli impostati. Per ricostruire il mix in un'altra DAW importa tutti gli stem, incluso *Shared FX*, allineati allo stesso punto, senza ulteriori effetti e con guadagno unitario. Un file MIDI contiene eventi musicali. Per conservare suoni, effetti, registrazioni e curve salva anche il progetto `.orbita`.

![Editor delle note e controlli della traccia](docs/Piano.png)

## Dati e connessione

L'interfaccia è in inglese. I comandi scritti e parlati funzionano in italiano e inglese. **Record**, strumenti, MIDI, editor, riproduzione ed esportazioni funzionano sul Mac. *Voice Command* e *Hands-Free Commands* inviano le frasi rilevate al servizio di trascrizione, compreso l'eventuale suono di fondo. Per comporre, il servizio riceve la richiesta e il contesto musicale, inclusi nomi delle tracce, note e mix. L'audio di *Record* resta locale. Spegni l'ascolto dei comandi prima di parlare in privato. Le richieste ai servizi online consumano credito.

La build in `dist` riconosce `AI_GATEWAY_API_KEY` impostata nell'ambiente o nel file `.env.local` alla radice del progetto. Se sposti l'app, puoi inserire la chiave in *Settings* e salvarla nel Portachiavi. La chiave rimane fuori dal pacchetto. Il ripristino automatico usa `~/Library/Application Support/Orbita Studio/Last Session.orbita`. Per archiviare un brano o una registrazione salva una copia con nome.

## Compilare e verificare

Build per Apple Silicon con destinazione macOS 15 o successivo. Verificata sul Mac M5 con macOS 27.2.1, Xcode 26.2, Swift 6.2.3 e Rust 1.93. Per compilare servono Xcode selezionato, gli strumenti a riga di comando, Cargo e Python 3. Gli strumenti musicali e i modelli locali sono già nel repository.

```sh
make app
open dist/Orbita.app
```

La firma ad hoc è destinata all'uso locale. Per la distribuzione esterna servono firma Developer ID e notarizzazione. `make lint` usa anche Clippy, rustfmt, swift-format, clang-format e ShellCheck. `make test` esegue i test Rust e Swift. `make verify` aggiunge il collaudo grafico e audio offline in una sessione macOS con display e uscita audio. `make showcase` rigenera gli esempi senza rete e conserva le eventuali copie precedenti in `dist`.

- [Decisioni su interazione, audio e grafica](docs/strumenti.md)
- [Misure sul Mac, riproducibilità e limiti](docs/verifica.md)
- [Scelta dei modelli, confronto di costi e latenza](docs/modelli.md)
- [Studio iniziale delle tecnologie desktop](docs/ricerca-desktop.md)
- [Crediti e licenze](Resources/Licenses/Attribution.txt)
