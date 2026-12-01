# Swiftgram 13.2: adattamento locale di dev

IPA esaminata: app.swiftgram.ios, versione 13.2, build 361, arm64, iOS minimo 15.0.
SHA256: `5f56b146ce0487bdc15b783d151c2ce7e630739b9344019780a4c6db2bf06e1d`.

## Modifiche

- Identita dell'account basata su percorso del database e MTContext. Archivio, pulizia e avatar non richiedono piu il campo memorizzato Network.mtProto, assente nella nuova base.
- Anti-delete sul parser dell'account comune ai motori MtProtoKit e Rust, con fallback sul vecchio MTProto.parseMessage quando il parser comune non esiste. Gli eventi vengono associati tramite l'esatta istanza MTContext.serialization.
- Lettura manuale tramite una sessione MtProtoKit temporanea con il contesto e datacenter dell'account. La sessione viene fermata dopo risposta, errore o timeout, senza cambiare il motore del client o le impostazioni privacy globali.
- Adattatore dei servizi di richiesta della nuova rete: riusa le decisioni e risposte dei vecchi handler prima di raggiungere il motore. Le richieste bloccate non vengono inoltrate; le risposte locali usano un controllo del layout del callback. La cancellazione impedisce una successiva consegna locale.
- Programmazione e silenzioso sulla nuova base senza dipendere dagli initializer e dal metodo withUpdatedAttributes internalizzati. I campi degli attributi vengono verificati tramite metadata; una copia del caso enum mantiene thread, reply, media, grouping e correlation ID. Il percorso originale rimane per i vecchi client.
- Nessun invio immediato di fallback quando una trasformazione richiesta non e supportata. Il segnale resta pendente e viene mostrato un errore localizzato, senza sintetizzare un invio riuscito o accodare un batch vuoto.
- Corretto messages.readMessageContents a `0x36a73f77` e sostituita la risposta Bool errata dello screenshot con un oggetto Updates vuoto valido.

## Controlli eseguiti su Windows

- 38/38 prerequisiti statici verificati direttamente nell'IPA: framework decifrati, fixup supportati, campi, quattro witness table concrete in TelegramCore, export, header di allocazione, selector e marcatori spoiler.
- 13 identificativi RPC/invio e 17 azioni di stato confrontati con lo [schema ufficiale](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramApi/swift_scheme.tl) scaricato il 30 novembre 2026. Il confronto con lo schema corrente non equivale ad avere eseguito queste richieste nell'app.
- Parsing sintattico dei file Swift modificati e dei nuovi fixture, con le sole dichiarazioni esterne @_silgen_name omesse dal parser perche la sua grammatica non le gestisce. Questo controllo non sostituisce swiftc.
- Generazione Logos riuscita per Hooks.xm, ManualReadHooks.xm e UIHooks.xm usando il preprocessore ufficiale, senza compilazione Objective-C++.
- git diff --check.

Ripetere il controllo statico con Python 3.11+:

```powershell
python scripts/verify-client-abi.py "C:/Users/u1645/Downloads/app.swiftgram.ios-13.2-eeveedecrypter.ipa"
```

## Controlli aggiunti, da eseguire su macOS

Il workflow build include test di identita account vecchia/nuova, isolamento fra account, allocazione scalare, conservazione degli altri campi dei casi enum e rifiuto di layout sconosciuti. `bash scripts/test-network-service-abi.sh` verifica tramite un modulo TelegramCore separato il dispatch Swift originale, l'intercettazione di una richiesta bloccata, il callback, il rifiuto di un callback incompatibile e la trasformazione di payload/risposta una sola volta attraverso servizi annidati.

Questo host Windows non dispone della toolchain Apple: i test nativi e la compilazione iOS richiedono macOS/Actions. I riscontri della prima esecuzione CI sono riportati sotto; il comportamento sul dispositivo resta da verificare.

### Primo riscontro CI, 1 dicembre 2026

Il runner macos-15-intel ha avviato il job [142596294366](https://github.com/TheWinner02/TGExtra/actions/runs/46634200809/job/142596294366). Il test dei tempi e il test di identita/isolamento account sono passati. La compilazione del successivo test NativeValueAccess si e fermata: l'interfaccia Swift pubblica di Xcode 16.4 non contiene lo SPI _forEachField.

Correzione: rimossi l'import SPI e le dichiarazioni dirette dei simboli riservati swift_allocObject/swift_conformsToProtocol. Le funzioni runtime vengono risolte tramite dlsym; per la reflection vengono usati i tre entry point recursiveCount/recursiveChildMetadata/recursiveChildOffset, con layout del record confrontato con SwiftShims.Reflection.h. La query conserva e libera il nome tramite il callback nativo; le scritture rifiutano anche campi weak/unowned. I tre test sono ora step CI distinti. Questa correzione richiede ancora una nuova esecuzione CI.

### Secondo riscontro CI, commit c127da4

Nella [build 46635940934](https://github.com/TheWinner02/TGExtra/actions/runs/46635940934) sono passati tempi, isolamento account e NativeValueAccess, inclusa la conservazione dei campi enum e l'allocazione degli attributi scalari. Il test del servizio di rete si e compilato e ha installato due agganci nel fixture, ma si e fermato sulla verifica della risposta locale attesa. Il log iniziale non riporta il valore ricevuto: non e ancora possibile attribuire con certezza il problema al dispatch o al callback.

Diagnostica locale aggiunta, senza allentare le verifiche: controllo indipendente della policy Objective-C; contatori delle chiamate alla policy e delle decisioni di blocco; libreria contenente il metodo della witness table effettivamente ottenuta a runtime; valore della risposta fittizia, conteggio delle richieste arrivate al motore e stato dell'adattatore nelle precondition. Tutti i dati stampati appartengono al fixture con payload artificiali; nessun contenuto di messaggi reali viene registrato. Questa diagnostica non costituisce una correzione funzionale del fallimento e richiede un'altra esecuzione macOS.

### Diagnostica 33890dd e completamento nativo

La build 46637727893 ha confermato il percorso di blocco: tre visite alla policy dopo il controllo indipendente, una decisione di risposta locale, una sola richiesta arrivata al motore (quella ordinaria). La risposta locale attesa era la sequenza ASCII fake, mentre il callback ha ricevuto quattro byte alterati. La richiesta protetta non e stata inoltrata al motore.

Correzione successiva: rimosso il cast del campo completedImpl a una closure con Result nominalmente diverso. Viene chiamato il metodo esportato NetworkEngineRequest.completed mediante un ponte C swiftcall con parametro swift_context. Nel binario arm64 fornito e stato verificato che il metodo riceve il Result indiretto in x0 e l'istanza in x20, quindi invoca il proprio callback e la propria telemetria. Il layout dei carrier locali viene verificato oltre a quello nativo. Il fixture espone lo stesso metodo, ne conta le chiamate e controlla i byte all'ingresso del parser. Questa correzione resta soggetta alla successiva esecuzione CI.

## Limiti espliciti

### Ponte del parser e verifica CI

Il test del servizio rete e passato sul commit 57d3194 nella build 46642333716. La causa del crash era la ri-astrazione del campo parse tramite una funzione Swift generica: la closure inserita riceveva Data indirettamente, mentre il client lo passa in due parole dirette. Il ponte C swiftcall ora usa il risultato Any? indiretto, le due parole di Data e il registro di contesto Swift, sia per chiamare il parser originale sia per installare il filtro delle risposte. Il contesto originale viene conservato e la sua proprieta trasferita senza caricare o assegnare la closure attraverso il tipo generico.

Il fixture verifica anche una closure con contesto catturato, la risposta locale attraverso il metodo completed nativo e l'applicazione del filtro una sola volta attraverso servizi annidati. Sono previste entrambe le compilazioni del consumer, -Onone e -O, per verificare il ponte anche con l'ottimizzazione di release. I dump temporanei LLVM sono stati rimossi; il backtrace viene prodotto soltanto quando il test fallisce. La compilazione completa dei pacchetti e il controllo sul dispositivo restano verifiche distinte.

Il nuovo adattatore ABI opaco e previsto per il processo arm64 dell'IPA fornita. Nei processi compilati con autenticazione dei puntatori arm64e viene rifiutato: non vengono inventati i discriminator delle firme delle witness appartenenti a un altro protocollo. I client precedenti mantengono il percorso Swift originale. Un eventuale nuovo client arm64e richiede un adattamento dedicato e non e certificato da questi controlli.

Le verifiche statiche non certificano il caricamento del tweak, il dispatch effettivo, la gestione dei callback, la persistenza sul server o il comportamento delle viste.

## Regressione sul dispositivo

1. Avvio, apertura chat, cambio account, avatar, archivio e pulizia globale/per chat, inclusi gruppi e topics.
2. Letture automatiche bloccate e lettura manuale inviata solo alla chat/topic scelto; impostazione globale ancora attiva.
3. Anti-delete con aggiornamenti ricevuti sia in chat sia dopo riconnessione; icone e pulizia del database corrette.
4. Programmazione di testo, voce, videomessaggi, foto/video singoli e album, file, contatti e musica; nessuna copia immediata e UI di input pulita.
5. Invio silenzioso, inclusi inoltri e invii gia programmati; verifica anche dal dispositivo destinatario.
6. Annunci, storie, spoiler durante scrolling, contenuti protetti e media temporanei.

Nel log `[TGExtra Network]` viene registrato se e stato installato l'adattatore della nuova rete. In caso di ABI non riconosciuta le richieste privacy interessate vengono sospese; il dettaglio e salvato anche in TGExtraNetworkCompatibilityStatus.

Riferimenti usati per incrociare il binario: [Network](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramCore/Sources/Network/Network.swift), [NetworkEngine](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramCore/Sources/Network/NetworkEngine.swift), [ABI Swift](https://github.com/swiftlang/swift/tree/main/include/swift/ABI). I sorgenti master sono riferimenti per interpretare il binario, non prova della revisione esatta usata da Swiftgram.
