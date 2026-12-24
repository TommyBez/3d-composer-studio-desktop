# Scelte per Orbita su Mac

L'obiettivo della demo è poter chiedere un giro di accordi, sentirlo subito, cambiarne il timbro conservando le note e cantarci sopra. Per mantenere quel rapporto tra gesto e suono ho scelto una partitura comune a scena, strumenti, voce, editor ed esportazioni. Le [prove sul Mac](verifica.md) documentano cosa regge questa scelta.

## La partitura guida l'interfaccia

Ho usato AppKit per finestre, scorciatoie, proiezione e pannelli di sistema. SwiftUI compone i controlli, mentre le superfici che gestiscono puntatore e disegno continuo hanno una vista dedicata. L'avvio mostra soltanto il trasporto, il brano e il campo di composizione. Un clic seleziona la parte e un doppio clic apre le note. Il comando *Esc* chiude i pannelli quando non ci sono operazioni o selezioni da annullare.

La [sessione](../Sources/Music/Score.swift) contiene le parti effettive, con note, articolazione, tempo, accordi, mix e registrazioni. La scena riutilizza le identità delle parti, segue il tempo dell'audio e disegna oggetti differenti per famiglia. Il colore di una parte si ritrova nel mixer, nel piano roll e nella scena. Le registrazioni hanno un profilo ricavato dai campioni. Anche l'indicatore d'ingresso visualizza [picchi reali](../Sources/Music/InputMeter.swift) in finestre di 32 ms.

La composizione accetta frasi libere in italiano e inglese. I punti di partenza per genere sono facoltativi. Il servizio produce [modifiche strutturate](../Sources/Music/Edits.swift), applicate a una copia del brano. Prima della pubblicazione il programma valida l'insieme e controlla eventuali conflitti con modifiche fatte durante l'attesa. Le operazioni restano annullabili. Prezzi e prestazioni servono al [confronto tecnico](modelli.md). Il prodotto ha una sola configurazione di composizione e dettatura. Gli strumenti che misurano il servizio sono compilati separatamente.

## Audio e timbri

La versione web di riferimento, al commit `b8977d13989dea82012f367dc6b63a4b9882c089`, offriva già un catalogo e un sintetizzatore Rust con test. Ho portato gli strumenti in una libreria nativa Rust, scritto un [mixer stereo](../Engine/src/mixer.rs) e collegato il tutto a Core Audio con [AVAudioSourceNode](https://developer.apple.com/documentation/avfaudio/avaudiosourcenode). Il progetto desktop compila con le risorse che contiene. La cartella della versione web serve solo per rigenerare il materiale importato da quella versione.

Il motore elabora 48.000 campioni al secondo per canale. Il lato di scrittura costruisce una [partitura immutabile](../Engine/src/bridge.rs), riusa gli eventi delle tracce invariate e ritira le versioni precedenti dopo la lettura. Il callback usa memoria già predisposta. Decodifica, salvataggi, inferenza e analisi della voce avvengono fuori dal callback. Le modifiche di volume e mute non richiedono di ricostruire tutte le note né tutti gli oggetti grafici. [Contesto sui vincoli in tempo reale](https://developer.apple.com/videos/play/wwdc2019/510/).

Per gli strumenti acustici ho selezionato 557 regioni da [Meta Open Sound](https://github.com/facebookincubator/Meta-open-sound), [VSCO 2 CE](https://github.com/sgossner/VSCO-2-CE), [VCSL](https://github.com/sgossner/VCSL) e [Big Rusty Drums](https://github.com/sfzinstruments/karoryfer.big-rusty-drums). La [selezione](../Scripts/select_samples.py) blocca le versioni delle sorgenti. La [preparazione](../Scripts/make_bank.py) regola intonazione, inviluppi e punti di ripetizione. I [crediti](../Resources/Licenses/Attribution.txt) identificano i contributi e le licenze.

I 22 banchi FLAC vengono decodificati da un massimo di quattro lettori e condivisi tra riproduzione ed esportazione. Il [campionatore](../Engine/src/sampler.rs) sceglie la regione per tasto, intensità e variante, interpola e applica le correzioni di intonazione. Il catalogo conta 142 strumenti, inclusi quelli di sintesi. La scelta del motore segue lo strumento. La parte musicale controlla dinamica, pressione e intonazione. La [catena stereo](../Engine/src/effects.rs) include equalizzazione, saturazione, ampiezza, rotazione, phaser, delay, riverbero, compressione e limitazione.

## Parlare e cantare

- **V e ⇧V** attivano i comandi vocali. [Silero VAD 6.3](https://github.com/snakers4/silero-vad/releases/tag/v6.3) delimita le frasi sul Mac. Si conservano fino a 300 ms precedenti all'attacco per proteggere le consonanti iniziali. La trascrizione avviene online. Una coda ordinata permette di parlare mentre una richiesta precedente viene applicata. Il rumore o la musica sovrapposti a una frase possono essere trasmessi con la frase.
- **R** registra sul Mac. Il [conteggio](../Sources/Music/CountIn.swift) allinea i tempi dei pacchetti di [AVCaptureSession](https://developer.apple.com/documentation/avfoundation/avcapturesession/synchronizationclock) e dell'uscita audio. Se manca un riferimento usa la latenza disponibile. *Recording offset* compensa un eventuale scarto fisso della catena fisica. Il passaggio da tempo a note usa la griglia del progetto. L'opzione di adattamento agli accordi è una scelta armonica.
- Il rilevamento melodico usa [SwiftF0](https://github.com/lars76/swift-f0/tree/9495fd31a532c28aa799fb24b93df77dd8bd7d31) e una [segmentazione](../Sources/Music/Phrase.swift) che pesa attacchi, durata ed escursione d'intonazione. Il ritmo cantato usa gli attacchi per articolare gli accordi. I pesi delle due reti locali sono convertiti in Core ML. Il segnale viene preparato con Accelerate. Python serve alle prove e alle conversioni.
- La correzione leggera usa [sovrapposizione di periodi](https://praat.org/manual/overlap-add.html). Le trasformazioni d'ottava e le armonie combinano il profilo melodico con l'analisi di [WORLD](https://github.com/mmorise/World). Il [codice vocale](../Sources/CStudio/Voice.cpp) condivide l'analisi spettrale e di aperiodicità tra le voci e sintetizza le parti separatamente. La traccia conserva l'originale e può tornare alla modalità *Original*.

## Scena e consegne

[MetalKit](https://developer.apple.com/documentation/metalkit/mtkview) gestisce la superficie. Il [renderer](../Sources/StageKit/Renderer.swift) usa istanze 3D, colore intermedio RGBA a 16 bit in virgola mobile per canale, antialiasing 4× e sfocatura a risoluzione ridotta per i bagliori. Nebulosa, anelli e geometrie sono generati dagli [shader](../Resources/Stage.metal). Il Mac di sviluppo aveva l'SDK ma non il compilatore Metal da riga di comando. Il codice shader si compila all'inizializzazione della vista con Metal sul dispositivo.

Ogni finestra segue il proprio [display link](https://developer.apple.com/documentation/appkit/nsview/displaylink(target:selector:)) e richiede una [cadenza](https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange) legata allo schermo. A riposo riduce il numero di aggiornamenti. Quando il sistema segnala una finestra interamente coperta, la versione distribuita salta il disegno. Il test di cadenza può disegnare anche dietro altre finestre. Per questo distingue presentazione e completamento GPU.

Per la [consegna](../Sources/Music/Bounce.swift) il motore prepara la coda del giro precedente o lascia decadere il riverbero. La modalità *Keep mix* conserva il mix. Il [misuratore](../Sources/Music/Loudness.swift) usa i filtri e la selezione a soglia di [ITU-R BS.1770-5](https://www.itu.int/dms_pubrec/itu-r/rec/bs/R-REC-BS.1770-5-202311-I%21%21PDF-E.pdf) e stima il picco vero con interpolazione 4×. Se si sceglie un livello obiettivo, il programma prova prima il guadagno uniforme. Se il margine è insufficiente, limita i picchi con un inviluppo stereo comune. Per proteggere la dinamica limita la riduzione a 6 dB e il recupero a 1,25 LU sopra il guadagno richiesto. Materiale estremo può quindi rimanere più basso dell'obiettivo.

| Uscita | Contenuto |
| --- | --- |
| WAV mix | PCM stereo 24 bit, 48 kHz. Tetto di −1 dBTP per gli obiettivi di volume. |
| WAV stems | Stereo a 32 bit in virgola mobile, inclusi i guadagni dinamici condivisi. Gli effetti comuni hanno un file separato. |
| MIDI | File standard con tracce nominate, accordi e griglia a 960 tick per quarto. *MIDI with feel* include le variazioni di tempo esecutivo e intensità. |
| Video | [MP4 H.264](../Sources/StageKit/Movie.swift) Rec.709 con audio AAC stereo a 48 kHz. 720p, 1080p o 4K a 24, 30 o 60 fps. Tetto di −2 dBTP prima della codifica se si imposta un obiettivo. |

La partitura accetta 64 tracce, 128 battute e 131.072 note complessive entro 32.768 per parte. Il tempo è costante tra 30 e 260 BPM. L'importazione MIDI supporta formati 0 e 1 a divisione metrica e prende il primo tempo e il primo metro. Le curve MIDI 1.0 sui canali polifonici hanno limiti perché pitch bend ed espressione agiscono su tutto il canale. Una consegna audio copre al massimo 30 minuti. Per conservare il progetto completo, comprese le voci e gli effetti, usa il formato `.orbita`.
