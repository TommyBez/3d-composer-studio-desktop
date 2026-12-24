# Scelta dei modelli

Rilevazioni del 24 dicembre 2026 sul Mac M5 di sviluppo, con un account Vercel AI Gateway. Prezzi in USD. Le misure di rete valgono per queste richieste, con quel carico e quel percorso di rete.

## Scelta per Orbita

**Sonnet 5.6 via Messages per la partitura e Gemini Transcribe Live 1 per la dettatura.** I modelli locali di analisi del segnale sono [Silero VAD](https://github.com/snakers4/silero-vad/releases/tag/v6.3) e [SwiftF0](https://github.com/lars76/swift-f0). La voce di un’esecuzione, gli strumenti, la sintesi e il missaggio restano sul Mac. Per il confronto con le registrazioni di cantanti si veda la [verifica audio](verifica.md).

## Che cosa deve saper fare il modello

Un comando come «tieni le note, cambia il suono dell'organo, aggiungi il Leslie e lascia il basso com'è» richiede una modifica selettiva. Il compositore produce operazioni simboliche. Il motore locale legge la partitura, mantiene il tempo e rende ogni strumento. Questo consente di cambiare note singole, annullare una richiesta, preservare la voce originale, suonare in MIDI ed esportare tracce separate. Un generatore di brani finiti in stereo offrirebbe un altro tipo di controllo.

Ho separato i compiti in base al segnale e al risultato richiesto.

1. Silero VAD rileva la presenza di parlato sul Mac. Una connessione streaming a Gemini Transcribe Live 1 si apre quando inizia il comando. I pacchetti audio possono includere un breve tratto precedente alla frase e il suono ambientale.
2. Un modello linguistico su Gateway legge la richiesta e il progetto testuale. Il sistema fornisce un vocabolario di strumenti e azioni, senza imporre uno stile. Una risposta JSON viene validata integralmente prima della pubblicazione. Nomi e richieste restano nel messaggio utente. Il contesto musicale ordinato può beneficiare della cache. L'app evita di inviare file di progetto, percorsi, chiavi o campioni vocali al compositore.
3. Il canto registrato con i comandi di registrazione dedicati viene analizzato sul Mac. L'altezza, gli attacchi, le curve e le trasformazioni vocali passano per il motore locale. Se si canta **mentre si detta un comando cloud**, anche quella porzione di audio entra nella trascrizione. Per tenerla sul Mac usare **Record** (R). I file audio originali e i pesi di Parakeet restano fuori dalle richieste di composizione.

Riferimenti di integrazione · [API di Gateway](https://vercel.com/docs/ai-gateway/sdks-and-apis), [trascrizione](https://vercel.com/docs/ai-gateway/modalities/speech-to-text), [prezzi](https://vercel.com/docs/ai-gateway/pricing), [cache](https://vercel.com/docs/ai-gateway/models-and-providers/automatic-caching).

## Composizione con AI Gateway

Il [catalogo](https://ai-gateway.vercel.sh/v1/models) al momento della prova contava 575 modelli. Di questi 334 erano linguistici, 34 dedicati alla trascrizione e 15 in tempo reale. Fra i linguistici, 46 dichiaravano output strutturato e una data di rilascio dal 1° novembre. Per confrontare prodotti della stessa generazione ho usato `released`. Ho campionato diverse fasce di prezzo e velocità e incluso Helium, i candidati di punta e alcuni modelli molto economici. [Estratto del catalogo, tag, opzioni e prezzi](../Benchmarks/results/catalog.json).

Il confronto ha usato il [prompt congelato](../Benchmarks/Composer-benchmark.txt), il catalogo di strumenti e lo [stesso banco di prova](../Benchmarks/compose.mjs). Stesso schema JSON e impegno di ragionamento più basso esposto da ogni candidato. Una richiesta per volta con ordine dei fornitori ruotato, una sola esecuzione per coppia modello–richiesta. Limite di 1.536 token per operazioni brevi e 4.096 per i passaggi lunghi. La versione dell'app ha poi ricevuto affinamenti del [prompt](../Resources/Composer.txt), un limite di 16.384 token, la cache e controlli aggiuntivi.

Il [validatore Swift](../Sources/StudioLab/Lab.swift) riproduce le risposte nello stesso interprete dell'app. I dieci casi di base includono timbro, armonia, mix, registrazione, commento senza azioni, batteria, modifica di una battuta, composizione in 3/4, arpeggio e voce. I quattro aggiuntivi verificano un 7/8 con contrabbasso pizzicato e trasposizione, due flam, un duetto piano–violoncello e un groove vincolato. I controlli misurano requisiti musicali verificabili e coprono solo una parte delle sfumature richieste. Il caso organo è vicino a un esempio del prompt. Uno strumento ad arco al posto del pizzicato esplicito è un errore. Un controllo superato non equivale a una preferenza artistica.

| Modello | Base | Mediana | Difficili | Mediana | Spesa per i casi eseguiti |
|---|---:|---:|---:|---:|---:|
| [Claude Sonnet 5.6](https://vercel.com/ai-gateway/models/anthropic/claude-sonnet-5.6) | 10/10 | 1,352 s | 4/4 | 8,419 s | $0,188136 |
| [Gemini Helium](https://vercel.com/ai-gateway/models/google/gemini-helium) | 10/10 | 1,508 s | 2/4 | 4,613 s | $0,098934 |
| [GPT-6.2 Sol](https://vercel.com/ai-gateway/models/openai/gpt-6.2-sol) | 10/10 | 1,413 s | 3/4 | 6,709 s | $0,050077 |
| [Muse Glimmer 1.5](https://vercel.com/ai-gateway/models/meta/muse-glimmer-1.5) | 10/10 | 4,111 s | — | — | $0,007955 |
| [Qwen4 Max](https://vercel.com/ai-gateway/models/alibaba/qwen4-max) | 8/10 | 2,120 s | — | — | $0,018808 |
| [DeepSeek V4.1 Flash Ultrafast](https://vercel.com/ai-gateway/models/deepseek/deepseek-v4.1-flash-1214-ultrafast) | 7/10 | 0,587 s | — | — | $0,007307 |
| [Mistral 5 Flash](https://vercel.com/ai-gateway/models/mistral/mistral-5-flash) | 6/10 | 2,937 s | — | — | $0,007408 |
| [Claude Opus 5.6](https://vercel.com/ai-gateway/models/anthropic/claude-opus-5.6) | — | — | 4/4 | 13,153 s | $0,163096 |
| [GPT-6.3 Astra](https://vercel.com/ai-gateway/models/openai/gpt-6.3-astra) | — | — | 4/4 | 17,936 s | $0,148030 |
| [Gemini 4 Neon](https://vercel.com/ai-gateway/models/google/gemini-4-neon) | — | — | 3/4 | 32,494 s | $0,196482 |

Il costo è la somma sulle sole prove svolte. Il trattino indica un gruppo non eseguito. Neon ha raggiunto il limite di risposta in un caso. Su 94 chiamate, la somma dei costi registrati è di circa $0,886. I file grezzi riportano esito, modello effettivo, tempi fino alla risposta completa, token e operazioni per [70 prove base](../Benchmarks/results/compose-79f2e7eeed91.jsonl) e [24 avanzate](../Benchmarks/results/challenge-79f2e7eeed91.jsonl).

Ho scelto Sonnet 5.6 per i vincoli sul materiale esistente e la scrittura di più parti. Nel primo confronto ha soddisfatto i 14 controlli. Ha anche richiesto il 90% di spesa in più rispetto a Helium, con il divario di latenza maggiore nei passaggi complessi. I prezzi base in ingresso e uscita per milione di token erano rispettivamente $2 e $10 per Sonnet, $1,50 e $7,50 per Helium. Sol ha contenuto bene la spesa sui casi singoli. La scelta finale tiene conto anche della sequenza di interventi, per cui ho misurato l'effetto della cache. Il compositore è uno solo. Nell’app non compaiono strumenti di confronto, ricevute o una cronologia tecnica dei comandi.

### Le prime prove consecutive con il client Swift

Ho eseguito anche [18 chiamate native](../Benchmarks/results/gateway-swift.csv) in tre serie, con le stesse richieste di cambio tempo e volume, mute del flauto e organo su Night Drive. Il [test](../Sources/StudioLab/GatewayTests.swift) verifica anche che le note non cambino. La seconda serie ripete la prima e può avere la cache già calda. Va tenuta distinta dal confronto sui casi nuovi.

Con gli eventi ordinati all'inizio e i controlli variabili in coda, Sonnet ha riusato 8.420 token su ciascuna delle ultime due richieste. Il totale dei tre interventi è stato $0,02941 (1,363 / 0,766 / 1,520 s). Helium ha riportato zero token in cache in questa serie, per $0,04675 (1,293 / 1,343 / 1,398 s). Disponibilità, TTL, tariffe e riuso dipendono dal provider e dalla modifica. Questo singolo esito non predice la spesa futura.

## Comandi vocali

[Gemini Transcribe Live 1](https://vercel.com/ai-gateway/models/google/gemini-transcribe-live-1) è indipendente da Helium. La tariffa per durata risultante dal catalogo era $0,0001067 al secondo, circa $0,0064 al minuto di audio inviato. È una stima da listino. Le risposte di trascrizione di questa prova non fornivano un costo finale.

Il [generatore della prova](../Benchmarks/speech.mjs) usa 8 frasi inglesi e 8 italiane prodotte sul Mac con le voci di sistema. Le ultime otto contengono un accompagnamento sintetico. Un diciassettesimo file contiene solo musica. Per il cloud ho sottratto la durata nominale dell'audio dal tempo totale fino al testo finale. La connessione si apre all'inizio e i pacchetti seguono il tempo del parlato. La misura locale va dalla disponibilità dell'intero segmento al testo. Sono esclusi la durata del parlato, il rilevamento della pausa e il compositore. Le mediane qui sotto includono soltanto i 16 parlati. I giudizi semantici ammettono variazioni di punteggiatura, cifre o grafia che conservano la richiesta.

| Riconoscitore | Mediana | Osservazione |
|---|---:|---|
| [Gemini Transcribe Live 1](https://vercel.com/ai-gateway/models/google/gemini-transcribe-live-1) | 271 ms | 16/16 istruzioni conservate. Nessun testo sulla sola musica, con circa 3 s di attesa su quel controllo. |
| [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), [Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | 40,5 ms | 14/16. Ha unito «Fa maggiore» e interpretato «sing a lead» come «single lead». Silenzio corretto sulla musica. |
| [Whisper large-v3-turbo Q5](https://github.com/ggml-org/whisper.cpp), residente | 918,5 ms | 16/16 sul parlato, ha aggiunto una parola inesistente sulla sola musica. |
| [Voxtral Mini Transcribe Realtime 3.1](https://vercel.com/ai-gateway/models/mistral/voxtral-mini-transcribe-realtime-3.1) | 237,5 ms | Ha frainteso l'aumento del riverbero sul violoncello. |
| [GPT Transcribe](https://vercel.com/ai-gateway/models/openai/gpt-transcribe) | 645 ms | Più tempo d'attesa sui comandi brevi. |
| [GPT Live Transcribe](https://vercel.com/ai-gateway/models/openai/gpt-live-transcribe) | 780,5 ms | Una richiesta di cantare è diventata una singola frase estranea al compito. |

Fonti locali · [Risposte parola per parola](../Benchmarks/results/transcripts.jsonl), [Parakeet al primo caricamento](../Benchmarks/results/parakeet.tsv), [riapertura](../Benchmarks/results/parakeet-cached.tsv), [Whisper residente](../Benchmarks/results/whisper-resident.tsv) e [variante a contesto ridotto](../Benchmarks/results/whisper-short.tsv). La versione CLI di Whisper comprende il caricamento e ha richiesto una mediana di 1.129 ms. Ridurre il contesto audio ha accelerato Whisper, producendo ripetizioni. Il primo caricamento Core ML di Parakeet ha richiesto circa 10,85 s sul Mac di prova. Dopo la compilazione la riapertura ha richiesto circa 122 ms. I file locali occupano 461 MiB. Il riconoscitore è conservato [fra i test](../Benchmarks/Parakeet/) e nessuno dei suoi pesi finisce nel pacchetto di Orbita.

Ho verificato anche [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer) e le risorse di [AssetInventory](https://developer.apple.com/documentation/speech/assetinventory). Sul Mac erano installati i riconoscitori italiani, non la coppia completa con l'inglese. La disponibilità del modello di sistema per [Foundation Models](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/availability-swift.property) indicava `modelNotReady`. Queste condizioni dipendono dalla configurazione del Mac e non misurano la qualità dei modelli Apple.

Ho scelto Gemini per ridurre le modifiche musicali involontarie. Nel campione la maggiore attesa rispetto a Parakeet a caldo è di circa 230 ms. La pausa finale e la composizione si sommano a questi tempi. Dettatura e composizione richiedono rete e chiave. Registrare, estrarre note, cambiare l'intonazione e armonizzare restano operazioni locali.

## Prova continua dalla voce alla musica, prima del cambio di API

Undici [richieste vocali](../Benchmarks/rehearsal.py) in entrambe le lingue sono passate nei WebSocket e nel client Swift. Partendo da una sessione vuota ho ottenuto quattro battute a 122 BPM, Dm7, Dm7, Fmaj7 e G. Seguono organo con simulazione di Leslie e phaser, basso, modifica del fraseggio, ritmo per piano house, arpeggio, tamburello, melodia, batteria, voce e cambio di timbro. Il programma ha controllato le operazioni e l'avanzamento dell'orologio Core Audio. Le parti cantate sono vocali sintetiche, con 17 altezze note per il tema. Le 11 tappe hanno superato i controlli. In questa sessione precedente al passaggio a Messages, la mediana di trascrizione dopo l'invio è stata 214 ms, la composizione ha richiesto 33,65 s complessivi e $0,17998 esclusa la trascrizione. [Trascrizioni, operazioni e costi](../Benchmarks/results/rehearsal.json).

Una [seconda prova nella finestra nativa](../Benchmarks/results/window-speech.log) ha iniettato tre frasi in tempo reale nel percorso di ascolto. Il comando italiano è arrivato mentre si applicava un intervento precedente. La coda ha preservato l'ordine e la musica è proseguita. Queste prove usano dati sintetici, senza microfono aperto. Non stimano l'accuratezza del parlato spontaneo, gli accenti, il rientro dagli altoparlanti, la qualità di un cantante reale o il comportamento con una rete instabile.
Ho ripetuto le stesse tre frasi con la versione finale del client e il rilevatore locale attivo. Il [test della finestra](../Benchmarks/results/window-final.log) ha controllato le tre applicazioni in ordine, il tempo a 122 BPM, rotazione e phaser sull'organo, l'aggiunta del basso e la continuità del trasporto. Il segnale è stato generato con voci di sistema.

## Misura sui progetti che cambiano

Ho congelato il progetto prima di ciascuna delle undici richieste precedenti, insieme alla traccia selezionata e alla frase trascritta. Ho fatto leggere a ciascun candidato la stessa istantanea e applicato il risultato in una copia. Così un basso più elaborato prodotto da un candidato al terzo passaggio non aumenta il costo dei suoi turni successivi. La rotazione tra i tre modelli riguarda la [serie Chat](../Benchmarks/results/session-cost.json) di 33 chiamate. Ho eseguito separatamente le [11 chiamate Messages](../Benchmarks/results/session-messages.json) della soluzione scelta. Una sola prova per condizione. Le risposte sono state ricontrollate offline. I tempi indicano l'attesa della risposta completa in rete, senza pronuncia, trascrizione o riproduzione.

| Configurazione misurata | Risposte valide | Spesa, 11 richieste | Tempo totale | 5 comandi brevi, mediana | 6 di scrittura, mediana | Ingresso riusato |
|---|---:|---:|---:|---:|---:|---:|
| Sonnet 5.6, Messages | 11/11 | $0,07952 | 29,11 s | 1,15 s | 4,30 s | 52.491 / 68.702 |
| Sonnet 5.6, Chat | 11/11 | $0,17837 | 30,18 s | 0,98 s | 4,31 s | 7.779 / 68.730 |
| Gemini Helium, Chat | 11/11 | $0,12179 | 24,95 s | 1,27 s | 2,61 s | 0 / 68.996 |
| GPT-6.2 Sol, Chat | 11/11 | $0,12838 | 28,63 s | 1,20 s | 3,66 s | 9.894 / 54.443 |

I comandi brevi sono i turni 2, 5, 8, 10 e 11. Le operazioni controllate sono definite in [SessionComparison](../Sources/StudioLab/SessionComparison.swift). Al turno 9 il primo parser aveva respinto un colpo di batteria senza durata. Ho mantenuto l’errore originario in `initialFailure` e introdotto una durata implicita soltanto sui colpi numerici dei kit. Ho riapplicato la stessa risposta senza ripetere la chiamata. Il controllo sulle note intonate resta restrittivo.

In questa sequenza Messages è costato il 55,4% in meno della serie Chat di Sonnet e il 34,7% in meno di Helium. Helium ha concluso 4,17 secondi prima. I 44,72 secondi del parlato di riferimento aggiungerebbero circa $0,00477 stimati, per un totale indicativo di **$0,0843** per Sonnet con la voce. Le finestre del rilevatore sul microfono possono aggiungere o togliere audio. Non c'è una garanzia di cache o di prezzo per un altro progetto.

La [API Messages su Gateway](https://vercel.com/docs/ai-gateway/sdks-and-apis/anthropic-messages-api) permette di separare le istruzioni stabili, le note per traccia e i controlli variabili. Uso marcatori temporanei sulle parti riutilizzabili. Secondo il [listino della cache](https://platform.claude.com/docs/en/build-with-claude/prompt-caching) e il [catalogo rilevato](../Benchmarks/results/catalog.json), il prezzo per milione all’ingresso di Sonnet era $2 standard, $2,50 in scrittura a cinque minuti e $0,10 in lettura. Su 9 risposte ho osservato riuso. I totali del confronto vengono dalle ricevute relative a ogni risposta.

### Secondo controllo dei vincoli musicali

Con il prompt attuale e la cache già calda ho rieseguito i [14 casi attraverso Messages](../Benchmarks/results/quality.json). Esito rigoroso **13/14**, di cui **4/4** difficili. Costo $0,11219, mediane di 1,48 e 8,72 secondi. Nel caso mancante la richiesta parlava di drum machine. Il ritmo era corretto, ma il programma scelto era TR-909 e il controllo richiedeva l'identificatore esatto `machine`. Ho conservato lo scarto. Questo test cambia sia il client sia lo stato della cache rispetto al primo e non offre una seconda misura di Helium a parità di condizioni.

Ho eseguito anche [quattro richieste sulle curve di espressione](../Benchmarks/results/gesture-gateway.log). Sonnet e Helium hanno entrambi modificato la sola nota richiesta con vibrato e velocity e aggiunto uno slide al basso nel punto richiesto, spendendo complessivamente $0,02813. I test verificano vincoli musicali e struttura delle modifiche. Un giudizio estetico sull'arrangiamento richiede l'ascolto.

I metodi che analizzano costi, durata e token sono compilati esclusivamente in [StudioLab](../Sources/StudioLab/Receipts.swift). Il [client del programma](../Sources/Music/Gateway.swift) decodifica i soli blocchi testuali necessari e verifica la partitura prima di applicare le modifiche.
