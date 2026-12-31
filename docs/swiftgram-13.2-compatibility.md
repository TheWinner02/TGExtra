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

## Verifiche CI e correzioni

I test nativi sul runner macos-15-intel con Xcode 16.4 hanno verificato identita e isolamento account, allocazione scalare, conservazione dei campi enum, dispatch dei servizi rete, risposte locali tramite il metodo completed nativo, rifiuto di callback incompatibili e trasformazione di payload/risposta una sola volta attraverso servizi annidati. Il test di rete passa sia con -Onone sia con -O sul commit 818941a. La compilazione completa dei pacchetti viene verificata separatamente nel workflow.

Il primo errore dipendeva dall'assenza dello SPI _forEachField nell'interfaccia pubblica dell'SDK. La reflection ora risolve tramite dlsym i tre entry point recursiveCount/recursiveChildMetadata/recursiveChildOffset e verifica il record SwiftShims, inclusi proprieta e callback di liberazione dei nomi.

Il crash del parser dipendeva dalla ri-astrazione del campo parse tramite una funzione Swift generica: la closure inserita riceveva Data indirettamente, mentre il client lo passa in due parole dirette. Il ponte C swiftcall ora usa il risultato Any? indiretto, le due parole di Data e il registro di contesto Swift, sia per chiamare il parser originale sia per installare il filtro. Il contesto originale viene conservato senza caricare o assegnare la closure attraverso il tipo generico. Il fixture include una closure con contesto catturato.

L'ottimizzazione di release eliminava inoltre il metodo della witness table privata, raggiunto soltanto attraverso l'aggancio nativo. Protocollo e conformance sono ora esportati per conservarlo. I dump temporanei LLVM sono stati rimossi; il backtrace viene prodotto soltanto quando il test fallisce. Le esecuzioni intermedie fallite vengono rimosse da Actions dopo una build riuscita.

Questo host Windows non dispone della toolchain Apple. I test su macOS non certificano il comportamento nell'app: serve la regressione sul dispositivo indicata sotto.

## Limiti espliciti

Il nuovo adattatore ABI opaco e previsto per il processo arm64 dell'IPA fornita. Nei processi compilati con autenticazione dei puntatori arm64e viene rifiutato: non vengono inventati i discriminator delle firme delle witness appartenenti a un altro protocollo. I client precedenti mantengono il percorso Swift originale. Un eventuale nuovo client arm64e richiede un adattamento dedicato e non e certificato da questi controlli.

Le verifiche statiche non certificano il caricamento del tweak, il dispatch effettivo, la gestione dei callback, la persistenza sul server o il comportamento delle viste.

## Regressione sul dispositivo

1. Avvio, apertura chat, cambio account, avatar, archivio e pulizia globale/per chat, inclusi gruppi e topics.
2. Letture automatiche bloccate e lettura manuale inviata solo alla chat/topic scelto; impostazione globale ancora attiva.
3. Anti-delete con aggiornamenti ricevuti sia in chat sia dopo riconnessione; icone e pulizia del database corrette.
4. Programmazione di testo, voce, videomessaggi, foto/video singoli e album, file, contatti e musica; nessuna copia immediata e UI di input pulita.
5. Invio silenzioso, inclusi inoltri e invii gia programmati; verifica anche dal dispositivo destinatario.
6. Annunci, storie, spoiler durante scrolling, contenuti protetti e media temporanei.

Nel log `[TGExtraFE Network]` viene registrato se e stato installato l'adattatore della nuova rete. In caso di ABI non riconosciuta le richieste privacy interessate vengono sospese; il dettaglio e salvato anche in TGExtraFENetworkCompatibilityStatus.

Riferimenti usati per incrociare il binario: [Network](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramCore/Sources/Network/Network.swift), [NetworkEngine](https://github.com/TelegramMessenger/Telegram-iOS/blob/master/submodules/TelegramCore/Sources/Network/NetworkEngine.swift), [ABI Swift](https://github.com/swiftlang/swift/tree/main/include/swift/ABI). I sorgenti master sono riferimenti per interpretare il binario, non prova della revisione esatta usata da Swiftgram.
