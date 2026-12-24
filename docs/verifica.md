# Verifica di Orbita sul Mac

Prove del 24 dicembre 2026 su Mac M5, 32 GiB, macOS 27.2.1, uscita stereo a 48 kHz. Xcode 26.2, Swift 6.2.3 e Rust 1.93.0. I numeri descrivono queste sessioni e i progetti indicati. Un brano diverso, un'interfaccia audio esterna o un altro schermo possono dare risultati diversi.

## Prove di interazione

- Test Rust in release e test Swift su espressione, temporizzazione, recupero, formati ed esportazioni. Il controllo delle allocazioni copre il tratto Rust del rendering in tempo reale. I controlli di lint comprendono Clippy, swift-format, clang-format e ShellCheck.
- [Controlli del trasporto e dell'editor](../Benchmarks/results/check-controls.log) con eventi di puntatore e tastiera nella finestra. Inclusi Play durante il caricamento, annullamento, cambio di progetto, selezione sulla scena, apertura dell'editor con doppio clic, fader, mute, spostamento note, undo, redo e inserimento di testo italiano.
- [Cattura di prova e tracce vocali](../Benchmarks/results/check-audio-check.log) con pacchetti sintetici, variazione della selezione durante il conteggio, pausa, recupero del segnale originale, cambio da 120 a 94 BPM e riapertura. [Disegno delle curve](../Benchmarks/results/check-input-check.log) con verifica della nota adiacente e dell'annullamento del gesto.
- [Finestre](../Benchmarks/results/check-windows.log) a 1440 × 900 e 1100 × 700. Tutti i pannelli sono chiusi all'apertura, anche dopo New, cambio di progetto e ripristino. [Tre comandi vocali](../Benchmarks/results/window-final.log) in due lingue hanno attraversato il rilevatore, la rete, il compositore e la riproduzione della finestra di test.
- I test della finestra usano un eseguibile dedicato e lo stesso codice dell'app. Il pacchetto di consegna è firmato ad hoc e verificato con `codesign` e [check_bundle.py](../Scripts/check_bundle.py). Il controllo confronta il digest del motore e le risorse con la build. Cerca percorsi privati, credenziali configurate e stringhe del codice di prova e del laboratorio.

Ho compilato anche una seconda copia partendo dai soli sorgenti e dalle risorse del repository, in una cartella con spazi nel nome. La copia non includeva la cache `.build`, `dist`, il file `.env.local` o la versione web. Il controllo della firma, dei modelli, delle risorse e del collegamento al motore è riuscito anche su quella build.

## Tempo reale

Nel [test con Core Audio](../Sources/StudioLab/Realtime.swift) il nodo sorgente ha eseguito lo stesso codice di riproduzione del prodotto. Il volume del mixer principale di AVAudioEngine era a zero. Il volume di sistema è rimasto invariato. Il test copre un giro intero di *Night Drive* e l'attacco del successivo. Per ottenere 64 canali ho replicato le otto parti e attenuato le copie. Ogni blocco di 512 campioni dura 10,67 ms.

| Tracce | Blocchi | Mediana | p99 | Massimo | Oltre il periodo | Salti nel tempo dei campioni |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 | 1.645 | 0,72 ms | 0,91 ms | 0,95 ms | 0 | 0 |
| 64 | 1.590 | 3,17 ms | 4,09 ms | 4,47 ms | 0 | 0 |

Anche la prima serie ha completato il giro senza salti. [Prima misura](../Benchmarks/results/realtime-first.log) e [ripetizione](../Benchmarks/results/lab-realtime.log). Si misura il tempo trascorso nella sorgente e la continuità del campo `mSampleTime` di [AudioTimeStamp](https://developer.apple.com/documentation/coreaudiotypes/audiotimestamp). In una [prova separata](../Benchmarks/results/lab-coreaudio.log) il primo timestamp d'uscita era 20,85 ms dopo Play. Il ritardo acustico di andata e ritorno richiede una misura fisica.

Il [test offline](../Benchmarks/results/lab-audio.log) ha decodificato 557 regioni in 0,318 s e generato 16,27 s stereo in 0,284 s, compreso il giro preparatorio. Il [caricamento seriale](../Benchmarks/results/serial-bank.log) richiedeva 1,13 s. Nelle tre prove con letture concorrenti il tempo di caricamento è variato da 0,318 a 0,602 s.

**Sotto carico** il ciclo offline, eseguito su un thread ordinario, ha superato 10,67 ms in 55 blocchi su 1.525 mentre era in corso una [compilazione](../Benchmarks/results/compile-overlap.log). In una [seconda misura](../Benchmarks/results/audio-second.log) ne ha superati 4 e nell'ultima 0. I tempi dipendono anche dalla pianificazione del sistema. Per valutare la riproduzione considero separatamente il test pilotato da Core Audio. Restano da verificare sessioni lunghe con altre applicazioni pesanti aperte e periferiche audio differenti.

## Scena e modifiche durante l'ascolto

Ho misurato quaranta variazioni di volume e mute su una partitura di 64 tracce da 2.048 note ciascuna. Con il riuso delle parti invariate il p95 per validazione, pubblicazione audio e aggiornamento della struttura grafica è passato da 37,63 ms a 0,073 ms. La creazione iniziale richiede 20,73 ms. Sono tempi CPU per preparare lo stato. La presentazione e la generazione sonora hanno misure proprie. [Prima](../Benchmarks/results/edit-before.log) e [dopo](../Benchmarks/results/edit-after.log).

| Render Metal fuori schermo | Fotogrammi | Mediana GPU | p95 GPU |
| --- | ---: | ---: | ---: |
| 2400 × 1180 | 480 | 2,07 ms | 2,93 ms |
| 3024 × 1964 | 300 | 4,62 ms | 5,50 ms |
| 3840 × 2160 | 240 | 6,33 ms | 7,06 ms |
| 1920 × 1080 con 64 tracce | 300 | 2,20 ms | 3,05 ms |

[Tempi Metal](../Benchmarks/results/gpu.log). Le statistiche escludono il primo fotogramma. Il test con 64 tracce replica le parti di *Night Drive*. Quello da 131.072 note misura la pubblicazione sulla CPU.

Sul monitor esterno a 75 Hz la [prima versione](../Benchmarks/results/mtk-profile.log) presentava circa 60 fps con intervalli alternati di 13,33 e 26,67 ms. Con il display link vincolato alla finestra, la scena centrale ha raggiunto 74,99 e 74,79 fps nei due campioni visibili. Ho osservato anche qualche pausa lunga nelle viste di lavoro. In una prova il mixer è sceso a 65,62 fps medi, in un'altra l'arrangiamento a 61,90. Non ho isolato la causa di ogni pausa. [Serie 1](../Benchmarks/results/display-profile.log) e [serie 2](../Benchmarks/results/display-second-profile.log). Quando la finestra è coperta, i [tempi di completamento GPU](../Benchmarks/results/check-profile.log) descrivono il lavoro completato senza attestare la presentazione sul display.

Nel test con la finestra coperta il mixer a 64 tracce ha completato [60,78 fotogrammi/s nella prima prova](../Benchmarks/results/mixer-before.log). Dopo il passaggio a colonne caricate a vista, il raggruppamento dei segmenti dei misuratori e la proiezione su richiesta, ho misurato [74,83 fotogrammi/s](../Benchmarks/results/mixer-after.log), con un intervallo su 376 superiore a un periodo e mezzo. La selezione dell'ultimo canale scorre fino al canale 64. Il carico del sistema variava tra le due prove. La sessione del Mac era bloccata al controllo finale, quindi manca la misura della presentazione effettiva nella configurazione a 64 canali.

La [prova di selezione](../Benchmarks/results/picking.log) confronta la proiezione calcolata in anticipo e quella calcolata solo su richiesta. Ho campionato 53 × 38 punti in 32 fotogrammi di ciascuna delle tre scene, variando rotazione, zoom e spostamento. Su 193.344 punti l'oggetto selezionato coincide sempre. Anche le istanze passate alla GPU coincidono. A 64 tracce la preparazione della geometria è passata da 0,081 a 0,038 ms di mediana. Un controllo del puntatore richiede 0,0068 ms di mediana. Si tratta di una singola fase CPU del rendering. Ho confrontato anche il primo fotogramma a 1920 × 1080 con 64 tracce prima e dopo l'ottimizzazione. I due PNG hanno lo stesso hash SHA-256.

## Canto e voce

Per la valutazione ho usato [vocadito di Bittner e colleghi](https://zenodo.org/records/5578807) con [due annotazioni indipendenti](https://arxiv.org/abs/2110.05580). Quaranta estratti monofonici, 29 cantanti, sette lingue. L'italiano non è presente in questo insieme. Lo script separa le persone tramite l'identificativo del cantante. I 22 estratti di sviluppo servono a regolare l'algoritmo. Ho riservato gli altri 18 alla prova finale. Audio e annotazioni rimangono nella cartella locale di lavoro e sono esclusi dal pacchetto e dai servizi online.

Per ogni estratto ho calcolato i punteggi con entrambe le annotazioni, poi la media per brano e infine la media fra i brani. [mir_eval](https://mir-eval.readthedocs.io/latest/api/transcription.html) usa 50 ms di tolleranza sull'attacco e 50 centesimi di semitono sull'altezza. Per la fine della nota la tolleranza è il maggiore tra 50 ms e il 20% della durata.

| 18 estratti riservati | F1 attacco e altezza | F1 includendo la fine |
| --- | ---: | ---: |
| Note dell'editor con il metodo iniziale | 0,4471 | 0,2959 |
| Segmenti del nuovo rilevatore | 0,7072 | 0,5434 |
| Note dell'editor, griglia disattivata | 0,6748 | 0,5210 |
| Accordo fra le due annotazioni umane | 0,7066 | 0,5968 |

[Risultati per insieme](../Benchmarks/results/vocadito.log). Le note modificabili hanno precisione 0,7054 e richiamo 0,6538. Rimangono errori soprattutto sulle note brevi, ripetute e sui finali. Le annotazioni umane aiutano a interpretare la variabilità della segmentazione. La qualità percepita richiede anche un ascolto.

- [Confronto delle altezze](../Benchmarks/results/pitch.log) su 27.684 finestre di sviluppo. Le decisioni voce/silenzio coincidono tra riferimento ONNX e conversione nativa. Scarto massimo sulle finestre vocali pari a 0,0019 cent.
- [Effetti vocali](../Benchmarks/results/vocal-effects.log) sui 22 estratti di sviluppo. Ho misurato nuovamente l'audio prodotto con [Praat](https://praat.org/manual/Sound__To_Pitch__raw_autocorrelation____.html). La frazione di finestre vocali entro 50 cent dalla frequenza attesa dopo la trasposizione di un'ottava è passata da 0,8838 a 0,9588 verso l'alto e da 0,8915 a 0,9716 verso il basso. Questa prova riguarda l'intonazione. Non misura la naturalezza della voce.
- [Segmentazione delle richieste](../Benchmarks/results/detection.log). Sedici comandi sintetici in italiano e inglese, senza musica e con accompagnamento a +15, +6 e 0 dB di rapporto segnale/rumore. Il rilevatore ha isolato tutte le frasi nelle quattro condizioni, senza aprirsi durante i due controlli musicali. La coda mediana in modalità continua è stata circa 0,58 s. Su 1.780 finestre di confronto con ONNX, nessuna divergenza alla soglia iniziale. Il [confronto delle trascrizioni](modelli.md) è una prova separata.

Le prove non hanno aperto il microfono fisico né collegato una tastiera MIDI esterna. Restano da verificare il rumore della stanza, le distanze dal microfono, la latenza effettiva di un'interfaccia e una dettatura spontanea dal vivo.

## File consegnati

Ho riaperto i sei progetti e i relativi MIDI dalla cartella di consegna. Per ciascun progetto ho rigenerato il MIDI eseguito, le voci e il WAV. Il [controllo](../Benchmarks/results/reopened.log) conferma MIDI identici byte per byte e uno scarto massimo di −144,49 dBFS tra il rendering in memoria e il PCM a 24 bit. I tre studi brevi hanno l'obiettivo di volume a −16 LUFS.

| Brano | Volume integrato | Picco stimato | Stem | Residuo massimo rispetto al WAV |
| --- | ---: | ---: | ---: | ---: |
| Night Drive | −16,80 LUFS | −1,68 dBTP | 9 | −142,40 dBFS |
| After Hours | −17,85 LUFS | −4,17 dBTP | 9 | −142,73 dBFS |
| Backlit | −15,07 LUFS | −2,79 dBTP | 10 | −142,42 dBFS |

[Sei prove di somma degli stem](../Benchmarks/results/lab-stems.log) includono mute, solo, coda, ripetizioni, delay, riverbero, dinamica condivisa e voci. Il [controllo indipendente](../Benchmarks/results/media.log) ha sommato i 28 stem a 32 bit e decodificato gli MP4. I canali AAC risultano allineati al WAV all'inizio e alla fine, con ritardo misurato di zero campioni. La massima differenza di durata tra flusso video e audio è 0,542 ms. I tre video consegnati sono 1080p60. Ho verificato anche [After Hours a 4K60](../Benchmarks/results/media-uhd.log). [Tempi di esportazione](../Benchmarks/results/movies.log).

Ho misurato [142 strumenti](../Benchmarks/results/balance-after.tsv) su frasi brevi e tenute, poi [86 brani](../Benchmarks/results/library-after.tsv) con il mix originale. A −14 LUFS, 33 brani arrivavano entro 0,1 LU con il solo guadagno. Con la limitazione controllata i [risultati interni](../Benchmarks/results/deliveries.tsv) rientrano tutti nella stessa tolleranza, con scarto massimo di 0,031 LU e picco massimo −1,05 dBTP. Un [secondo misuratore](../Benchmarks/results/wav.json) basato su pyloudnorm e SciPy ha letto −14,05 LUFS su *Night Drive* e −14,07 LUFS su *Vespers*, entrambi a −1,04 dBTP. Sono verifiche sul materiale di prova, senza certificazione metrologica.

## Ripetere le prove

Dal repository, con Xcode e Rust disponibili, i seguenti comandi funzionano senza credenziali o richieste ai servizi di composizione. Per le prove native servono una sessione grafica macOS e un'uscita audio. `make verify` usa una copia temporanea delle risorse firmate e una build di collaudo con identificativo separato. Il driver simula le interazioni esclusivamente nella propria finestra. I risultati prodotti dai modelli vengono riletti dai file sotto [Benchmarks/results](../Benchmarks/results).

```sh
make lint
make verify
make showcase
.build/release/StudioLab verify-examples
.build/release/StudioLab audio
.build/release/StudioLab realtime
.build/release/StudioLab deliveries
.build/release/StudioLab balance
.build/release/StudioLab library
.build/release/StageLab 2400 1180 480
.build/release/StageLab 3024 1964 300
.build/release/StageLab 3840 2160 240
.build/release/StageLab 1920 1080 300 64
.build/release/StageLab movie "After Hours" uhd
(cd dist/Examples && shasum -a 256 -c SHA256SUMS)
```

Le verifiche indipendenti impiegano Python 3.12, uv, FFmpeg e ffprobe. Le versioni del laboratorio sono riportate nelle [dipendenze facoltative](../Benchmarks/requirements.txt). Per la generazione delle frasi di prova ho usato Node 24, `say` e le voci di sistema Alice, Daniel e Samantha. *Night Drive* e *After Hours* provengono da `make showcase`.

```sh
test -x .build/audio-lab/bin/python || uv venv --python 3.12 .build/audio-lab
source .build/audio-lab/bin/activate
uv pip install -r Benchmarks/requirements.txt
uv pip check
python Benchmarks/media.py --root dist/Examples
python Benchmarks/media.py --uhd
python Benchmarks/audio.py
node Benchmarks/speech.mjs prepare
python Benchmarks/detection.py prepare
.build/release/StudioLab detection
```

Per verificare le cadenze della finestra, `Scripts/check-windows --profile` include il mixer con 64 tracce. Il comando facoltativo `Scripts/check-windows --present` porta la finestra di verifica in primo piano e richiede una sessione sbloccata. Fallisce se il sistema non fornisce i tempi di presentazione.

Per le prove sul canto, collocare l'[archivio ufficiale](https://zenodo.org/records/5578807) in `.build/research/vocadito.zip`. Lo script controlla l'hash prima di estrarre i file. Il comando `corpus` produce i risultati della versione corrente. Le misure iniziali sono conservate nel [resoconto delle due versioni](../Benchmarks/results/vocadito.log).

```sh
python Benchmarks/vocadito.py prepare
.build/release/StudioLab corpus
python Benchmarks/vocadito.py score --split development
python Benchmarks/vocadito.py score --split test
.build/release/StudioLab pitch
python Benchmarks/pitch_parity.py
.build/release/StudioLab voice-corpus
python Benchmarks/vocal_effects.py
```

Per ripetere la verifica di Silero rispetto all'originale usare il [file ONNX 16 kHz](https://github.com/snakers4/silero-vad/blob/446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4/src/silero_vad/data/silero_vad_16k_op15.onnx) in `.build/research/silero-vad16.onnx`, quindi `python Benchmarks/detection.py reference`, di nuovo `.build/release/StudioLab detection`, che applica il rilevatore dell'app anche a quei punteggi, e `python Benchmarks/detection.py parity`. [convert_vad.py](../Scripts/convert_vad.py) e [convert_pitch.py](../Scripts/convert_pitch.py) registrano versioni e digest dei pesi di partenza. I modelli inclusi sono già convertiti.

I test `cloud`, `stream`, `rehearse`, `expression` e quelli che terminano con `-cost` usano davvero i servizi online. Le prove automatiche e la rigenerazione degli esempi li escludono. Per leggere selezione, costi e latenza delle prove effettuate, vedi [i confronti sui modelli](modelli.md).
