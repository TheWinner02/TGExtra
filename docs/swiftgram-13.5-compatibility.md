# Swiftgram 13.5: verifica di compatibilita

Aggiornamento: i [controlli mirati per funzione](swiftgram-13.5-feature-review.md) hanno portato a correzioni locali aggiuntive per i controlli nativi dei contenuti protetti e le nuove bozze. Ora passano **84 controlli statici su 84** (80 prima di aggiungere i quattro controlli della protezione nativa).

Il carrier di rete corretto nel commit `d984fdb` ha superato i test ABI macOS nel run 50832700510, con quattro producer e due livelli di ottimizzazione. La build si e poi fermata nel setup Homebrew per un conflitto dei link OpenSSL: aggiunta una correzione a entrambi i workflow. Nel successivo run 50841024345 passano anche i nuovi test di bozze/protezione; il setup Homebrew richiede un ulteriore intervento sui link residui e i pacchetti iOS restano da compilare; su questo host Windows manca la toolchain Apple. La prova sul dispositivo resta necessaria.

## Binario esaminato

- File: `app.swiftgram.ios-13.5-eeveedecrypter.ipa`.
- Bundle: `app.swiftgram.ios`, versione **13.5**, build **370**.
- Eseguibile e framework principali: **arm64**, senza slice arm64e nell'IPA esaminata.
- iOS minimo dichiarato: **15.0**. SDK dichiarato: `iphoneos27.1`, Xcode build `27A9275`.
- Eseguibile e cinque framework usati dal controllo: `cryptid = 0`, fixup supportati dal lettore statico.
- SHA256: `6bf3a8191807c89b35e32e923d6193df2ebe9ace5fee156cb43b9fe91fc1cfa6`.

I risultati riproducibili sono in [swiftgram-13.5-static-checks.json](swiftgram-13.5-static-checks.json). Il dump completo dei metadata e rimasto nella directory temporanea, fuori dal repository.

## Differenza verificata e correzione

`TelegramCore.NetworkEngineResponseInfo` ora contiene sei campi:

```text
timestamp
networkType
duration
transmissions
answeredMessageId
chainedToMessageId
```

Il vecchio adattatore accettava solo i primi tre campi. La struttura nativa nuova, letta dai metadata e dalla value witness table dell'IPA, ha dimensione e stride **48 byte**, allineamento **8** e questi tipi/offset:

| Campo | Tipo Swift | Offset |
| --- | --- | --- |
| timestamp | Double | 0 |
| networkType | Int32 | 8 |
| duration | Double | 16 |
| transmissions | Int | 24 |
| answeredMessageId | Int64 | 32 |
| chainedToMessageId | Int64 | 40 |

I riferimenti simbolici importati di Int32 e Int64 sono stati risolti tramite i chained bindings del binario. Il vecchio formato resta di 24 byte, con i primi tre campi.

`NativeNetworkServices.swift` ora sceglie fra due carrier distinti usando i metadata della closure nativa. Prima della scelta verifica nomi, tipi, proprieta e offset di tutti i campi, la struttura di successo/errore, dimensione e stride del Result, flag della value witness table e tag del caso success. Il completamento continua a passare dal metodo nativo `NetworkEngineRequest.completed`; non viene reinterpretata una closure con un tipo Result nominalmente diverso.

Le risposte locali del formato esteso inizializzano transmissions, answeredMessageId e chainedToMessageId a zero: non rappresentano trasmissioni al server. Un formato sconosciuto resta bloccato prima della chiamata. Il controllo non e stato rimosso o ridotto al solo numero dei campi.

Prima della correzione, le richieste bloccate dalle policy privacy e annunci restavano senza completamento per il rifiuto del formato a sei campi. Questo era dedotto dal percorso del codice, senza esecuzione dell'app. Il nuovo percorso e implementato; i test nativi del carrier ora passano, mentre il funzionamento effettivo nell'app richiede ancora la prova sul dispositivo.

## Copertura delle altre funzioni

| Area | Riscontro statico | Limite della verifica |
| --- | --- | --- |
| Programmazione automatica e silenzioso | Simbolo completo di `enqueueMessages` invariato; due casi `EnqueueMessage` con attributi; classi di programmazione e notifica con gli header di allocazione attesi | Invio reale, persistenza nei programmati e silenzioso dal destinatario richiedono l'app |
| Pulizia UI dopo invio | Presenti `layoutActionOnViewTransitionAction`, `setupSendActionOnViewUpdate`, `messageTransitionNode` e `currentPendingItems` | Presenza dei campi non certifica invocazione e ordine delle transizioni, in particolare voce, videomessaggi e album |
| Anti-eliminazione | Presente `TelegramCore.Serialization.parseMessage:`; identita account tramite `context`, `basePath`, `datacenterId` disponibile | Intercettazione degli aggiornamenti, icone e persistenza da provare |
| Archivio e pulizia globale/per chat | Presenti gli export esatti di decode ID, lookup globale, `messagesAtIds`, `transaction`, `deleteMessages`; campi dei messaggi ancora disponibili | Verificare cancellazione effettiva e isolamento fra account, gruppi e topics |
| Avatar e nomi chat | Export di lettura peer e `MultiplePeersView` presenti; `TelegramUser.photo` e `MediaBox.basePath` presenti | Recupero dell'immagine dalla cache e cambio account da provare |
| Pulsante occhio | Controller, `chatLocation`, contesto account e trasporto MtProtoKit dedicato presenti | Invio manuale e conferma server per chat/topic da provare; questo trasporto e distinto dal carrier incompatibile sopra |
| Inserzioni | `AdMessageAttribute` e hook `ASDisplayNode.layout` presenti | Il filtro visivo conserva i prerequisiti; la risposta locale alla richiesta annunci usa il nuovo percorso di completamento, da verificare nei test nativi |
| Nascondi storie | Presenti i marcatori `StoryPeerListComponent`, `StorySetIndicatorComponent`, `AvatarStoryIndicatorComponent` | Carosello e indicatori effettivamente nascosti da verificare |
| Spoiler | Chiavi degli attributi di testo presenti; campi media/overlay, `MediaDustNode.tap:`, `revealOnTap` e `isRevealed` presenti | Rendering durante scrolling, riuso celle e apertura media da verificare |
| Conferma chiamate e accesso al menu | Presenti `ASControlNode.sendActionsForControlEvents:withEvent:`, nodi tab/profilo e `TGLocalization` | Posizione dei pulsanti, gesture ed etichette di accessibilita dipendono dalla UI in esecuzione |
| Selezione file e posizione | Classi legacy del document picker e relativi selector presenti; callback `DeviceLocationManager.locationManager:didUpdateLocations:` presente | Permessi File, consegna callback e posizione effettiva richiedono il dispositivo |
| Salvataggio contenuti protetti | Aggiunti hook dei tre controlli Swift nativi, verificati export/import UI e layout EnginePeer | Parser legacy non allineato, bypassato solo con tutti e tre gli hook attivi; nuovo fixture e comportamento su dispositivo ancora da verificare. Adattatore arm64e non disponibile |

Le classi Swift modulari sono state riconosciute anche nei nomi ObjC mangled, per esempio `ChatMessageInteractiveMediaNode.ChatMessageInteractiveMediaNode` e `InvisibleInkDustNode.MediaDustNode`.

## Ulteriori riscontri ABI

- Protocollo `NetworkEngineRequestService`: una sola requirement di istanza, flag `0x11`; trovate cinque witness table concrete nel framework Core compatibili con i prerequisiti dello scanner.
- `NetworkEngineRequest`: quindici campi. Gli offset nativi di `payload`, `parse` e `completedImpl` sono rispettivamente 16, 48 e 136; gli offset dei campi successivi sono stati riordinati/ampliati. Il tweak li cerca per nome tramite reflection.
- `OutgoingScheduleInfoMessageAttribute`: header `(25, 7)`, offset `scheduleTime = 16`, `repeatPeriod = 20`.
- `NotificationInfoMessageAttribute`: header `(20, 7)`, offset `flags = 16`.
- Il metodo esportato `NetworkEngineRequest.completed` e ancora presente. La sua presenza non rende compatibile il nuovo payload `Result` con il carrier locale.
- Il trasporto legacy mantiene `MTRequest.setPayload:metadata:shortMetadata:responseParser:`, i callback e l'inizializzatore `MTRequestResponseInfo.initWithNetworkType:timestamp:duration:`. Esiste anche il nuovo inizializzatore esteso.

## Riproduzione e lavoro necessario

```powershell
python scripts/verify-client-abi.py "C:/Users/u1645/Downloads/app.swiftgram.ios-13.5-eeveedecrypter.ipa" --extended --output docs/swiftgram-13.5-static-checks.json
```

L'exit code ottenuto per questa IPA e **0**, con 84/84 controlli statici. Il controllo normale, senza `--extended`, mantiene i 38 prerequisiti precedenti. Il controllo del layout delle risposte ora verifica tipi, offset, dimensione, stride e allineamento dei due formati supportati. I controlli estesi aggiungono export esatti, percorsi riflessi e selector UI/trasporto; nessuno di questi controlli esegue l'app.

Il fixture macOS copre quattro moduli TelegramCore separati: formato precedente, formato esteso, formato esteso con transmissions di tipo Double (stesso ingombro ma tipo errato), formato esteso con un campo aggiuntivo. Gli stessi consumer vengono eseguiti con -Onone e -O contro tutte le varianti. I formati supportati devono completare la risposta una sola volta; quelli sconosciuti devono restare bloccati senza inoltro al motore. Vengono controllati anche i valori di telemetria del nuovo formato.

Eseguire su macOS `bash scripts/test-network-service-abi.sh`, poi la compilazione dei pacchetti e la regressione sul dispositivo. I test del carrier sono passati in CI; anche i nuovi test della policy bozze e dei controlli protetti passano nel run 50841024345. Nessun test nativo e stato eseguito localmente: su questo host mancano swiftc e la toolchain Apple. La compatibilita di tutti gli identificativi e payload RPC/TL non e certificata dall'ispezione dei simboli.

Modifiche locali successive a `d984fdb`: policy bozze, controlli nativi di protezione, relativi fixture/test, setup Homebrew, verifiche e rapporti statici. Non sono stati eseguiti commit o push per queste modifiche. I test precedenti non certificano queste aggiunte o tutte le funzioni di Swiftgram 13.5.

Il limite dell'adattatore della nuova rete nei processi arm64e rimane invariato. Questa IPA arm64 non permette di verificarlo o risolverlo.
