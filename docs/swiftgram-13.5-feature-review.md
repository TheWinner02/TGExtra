# Swiftgram 13.5: controlli mirati per funzione

Revisione del codice `d984fdb` e della stessa IPA 13.5 build 370 indicata nel rapporto di compatibilita. La revisione iniziale e stata seguita dalle correzioni locali descritte sotto, ancora da compilare su macOS.

Esito: implementate correzioni locali per **contenuti protetti e nuove azioni di digitazione/bozza**. Passano **84/84 controlli statici** sull'IPA. La verifica statica non certifica il comportamento sul dispositivo; i nuovi test nativi richiedono macOS.

## Fonte dei confronti di protocollo

Il framework TelegramCore contiene una tabella nativa compressa zlib, a offset file `0xce3c08`. La tabella decodificata misura 346190 byte, formato `TLS1/v3`, e descrive **1776 costruttori e 889 funzioni**. Sono stati validati lunghezza, confini delle sezioni e intervalli dei campi prima di leggere i record.

Il confronto usa quindi la tabella incorporata in questa IPA, senza attribuirle lo schema di un repository master. Gli offset dei campi nella tabella descrivono lo storage degli oggetti TLObject: **non sono offset nel payload di rete**.

Dettagli selezionati: [swiftgram-13.5-feature-checks.json](swiftgram-13.5-feature-checks.json). La tabella completa resta nella directory temporanea.

## Privacy e attivita

I nove identificativi RPC usati per online, digitazione, letture normali/canali/topics, lettura storie, inserzioni, screenshot e contenuti temporanei coincidono con la tabella nativa. Coincidono anche tutti i **17 identificativi delle azioni di attivita gia configurate** e i formati delle risposte locali Bool, affectedMessages, sponsoredMessagesEmpty e Updates.

| Funzione del menu | Controllo mirato | Esito |
| --- | --- | --- |
| Nascondi online | account.updateStatus, campo offline, risposta Bool | Identificativo e struttura coerenti; presenza effettiva da osservare da un altro account |
| Nascondi digitazione | messages.setTyping, flags/peer/topMsgId/action, sendMessageTypingAction | Percorso tradizionale coerente; aggiunta policy per le nuove bozze, vedere sotto |
| Nascondi registrazione video | sendMessageRecordVideoAction e preferenza del relativo case | ID coerente |
| Nascondi caricamento video | sendMessageUploadVideoAction | ID coerente |
| Nascondi registrazione vocale | sendMessageRecordAudioAction | ID coerente |
| Nascondi caricamento vocale | sendMessageUploadAudioAction | ID coerente |
| Nascondi caricamento foto | sendMessageUploadPhotoAction | ID coerente |
| Nascondi caricamento file | sendMessageUploadDocumentAction | ID coerente |
| Nascondi scelta posizione | sendMessageGeoLocationAction | ID coerente |
| Nascondi scelta contatto | sendMessageChooseContactAction | ID coerente |
| Nascondi stato gioco | sendMessageGamePlayAction | ID coerente |
| Nascondi registrazione videomessaggio | sendMessageRecordRoundAction | ID coerente |
| Nascondi caricamento videomessaggio | sendMessageUploadRoundAction | ID coerente |
| Nascondi attivita chiamata di gruppo | speakingInGroupCallAction | ID coerente |
| Nascondi scelta sticker | sendMessageChooseStickerAction | ID coerente |
| Nascondi interazione emoji | sendMessageEmojiInteraction | ID coerente |
| Nascondi conferma interazione emoji | sendMessageEmojiInteractionSeen | ID coerente |
| Nascondi lettura messaggi | messages.readHistory / channels.readHistory / messages.readDiscussion, risposte affectedMessages/Bool | Identificativi, ordine dei parametri e costruttori di risposta coerenti |
| Nascondi lettura storie | stories.readStories, peer/maxId, risposta vettoriale vuota | Identificativo e struttura coerenti |

La correzione del carrier esteso e necessaria per completare queste risposte locali sulla nuova base. L'esecuzione delle policy e le ricevute realmente viste dal destinatario richiedono comunque test sul dispositivo. L'ID di historyImport e ancora coerente, ma la relativa chiave non e un'opzione esposta in questa lista del menu.

### Nuove azioni di bozza: policy aggiunta

La tabella e l'enum nativo SendMessageAction includono anche:

| Azione | ID | Campi nella tabella |
| --- | --- | --- |
| sendMessageTextDraftAction | 0x3630b85a | flags, randomId, text |
| inputSendMessageRichMessageDraftAction | 0xa937c7be | flags, randomId, richMessage |
| sendMessageRichMessageDraftAction | 0x52564893 | flags, randomId, richMessage |
| sendMessageStopDraftAction | 0xfbf902b0 | randomId |

`TypingActivityPolicy` blocca le prime tre azioni quando e attivo il filtro della digitazione. Lo stop resta consentito: non contiene testo e permette di cancellare una bozza condivisa prima dell'attivazione del filtro. Il lettore controlla i confini del payload, i peer annidati e il parametro topic; richieste sconosciute non vengono reinterpretate. Il nuovo test copre le preferenze indipendenti, peer normali/annidati, topics e payload troncati. La presenza delle azioni nella tabella non dimostra quando Swiftgram le invii: serve ancora una prova sul dispositivo.

## Messaggi, media e UI

| Funzione | Riscontro mirato | Stato e prova residua |
| --- | --- | --- |
| Anti-eliminazione | updateDeleteMessages 0xa20db0e5 e updateDeleteChannelMessages 0xc32d5b12 invariati; campi messages/pts/ptsCount, con channelId per canali; parser Serialization disponibile | Nessun disallineamento statico rilevato; provare evento, icona e persistenza |
| Archivio per chat e nomi | Export batch di lettura peer/messaggi, campi id/text/attributes/media/peers/threadId presenti | Provare record disponibili/non disponibili e cambio account |
| Pulizia globale e per chat | Decoder ID, lookup globale, transaction e deleteMessages presenti; conferma indipendente del DB gia prevista nel codice | Provare chat private, gruppi e topics, verificando che gli altri account/chat rimangano isolati |
| Pulsante occhio | ChatLocation conserva peer/replyThread; ChatReplyThreadMessage conserva peerId, threadId e isMonoforumPost; accessHash conserva personal/genericPublic; RPC e input peer/channel coerenti | Prerequisiti presenti; verificare la conferma dal secondo account e il mantenimento del blocco automatico |
| Blocco timer media temporanei | messages.readMessageContents 0x36a73f77 e affectedMessages 0x84d19185 coerenti | Confermare sul dispositivo che apertura e timer abbiano il comportamento atteso |
| Disattiva notifiche screenshot | sendScreenshotNotification 0xa1405817 e Updates 0x74ae4240 coerenti | Blocco della RPC distinto dalla cattura dello schermo protetto, che dipende anche da UIKit/iOS |
| Programmazione automatica | Export completo enqueueMessages e attributo schedule ancora presenti; classificazione prima della serializzazione | Provare testo, foto/video, album, voce, videomessaggi, file, contatti e musica |
| Pulizia input dopo programmazione | layoutActionOnViewTransitionAction, setupSendActionOnViewUpdate, messageTransitionNode e currentPendingItems presenti | Verificare chiusura del composer e assenza di doppioni per ciascun media |
| Silenzioso predefinito | I cinque ID correnti sendMessage/sendMedia/sendMultiMedia/forwardMessages/sendInlineBotResult sono gia configurati; attributo notifica disponibile | Provare anche inoltri e bot inline, ascoltando sul destinatario |
| Disattiva annunci | getSponsoredMessages corrente 0x3d6ce850 e sponsoredMessagesEmpty 0x1839490f senza campi coerenti; AdMessageAttribute e percorso UI presenti | Nessun disallineamento statico su questo blocco; verificare annunci gia caricati e nuovi |
| Nascondi storie | Marcatori di carosello e indicatori avatar ancora presenti; filtro distinto dal viewer | Verificare lista chat e profili, senza oscurare il viewer aperto volontariamente |
| Spoiler testo | TelegramSpoiler ancora presente; Attribute__Spoiler in input viene preservato dal codice | Verificare scrolling e riuso delle celle, oltre al testo inviato con spoiler |
| Spoiler media | message/extendedMediaOverlayNode, iconNode/dustNode, revealOnTap/isRevealed e tap: presenti | Verificare foto/video; il codice esclude media temporanei e a pagamento |
| Conferma chiamate | Hook ASControlNode disponibile; filtro basato su accessibilityLabel localizzata | Copertura dipendente dal pulsante concreto e dall'etichetta; provare audio e video da chat e profilo |
| Avatar account | Campi account/peer/photo/MediaBox e API batch presenti; caricamento locale con fallback | Provare cambio account, profilo senza foto e foto non in cache |
| Selezione file | Due initializer del picker e callback singolo/multiplo presenti | Provare File e provider esterni con permessi reali |
| Pulizia cache picker | Agisce nella sottocartella temporanea del tweak | Non dipende dallo schema Telegram; verificare solo i file copiati dal picker |
| Posizione simulata | Callback DeviceLocationManager presente e coordinatore CLLocationManager attivo | Provare posizione normale/live; il codice rifiuta coordinate con latitudine o longitudine zero, limite preesistente |
| Menu e traduzioni | Nodi tab/profilo e TGLocalization presenti; interfaccia del tweak e risorse proprie | Provare gesture di apertura e lingua scelta sul dispositivo |

L'occhio rifiuta esplicitamente i thread marcati `isMonoforumPost` e le chat custom. Questi percorsi non sono coperti dalla verifica dei normali topics; e un limite gia presente nel codice.

## Contenuti protetti: controlli nativi aggiunti

Il salvataggio dei contenuti protetti usa un parser TL incorporato in `api_sources`, oltre ad alcuni hook ObjC legacy. Gli hook isCopyProtected/copyProtectionEnabled/noForwards non sono disponibili con quei selector/classi nella base esaminata. Il parser incorporato, invece, ha questi ID differenti:

| Oggetto | ID parser TGExtraFE | ID nativo 13.5 |
| --- | --- | --- |
| channel | 0x7482147e | 0x7ad15240 |
| message | 0xeabcdd4d | 0x7600b9d3 |
| messageService | 0xd3d28540 | 0x7a800e0a |
| user | 0x020b1422 | 0xb1b8cc83 |
| messages.messages | 0x8c718e87 | 0x1d73e7ea |
| messages.messagesSlice | 0x3a54685e | 0x5f206716 |
| messages.sponsoredMessages | 0xc9ee1d87 | 0x9aa4ce9f |

`TLParser.handleResponse` restituisce nil quando Api.parse non riconosce il costruttore; il chiamante conserva allora i byte originali. Per queste risposte il codice non raggiunge la modifica dei flag presente nei vecchi parser. Il vecchio percorso, da solo, non valida questa opzione sulla 13.5. Non basta sostituire i numeri: sono cambiati anche i campi e gli oggetti contenuti.

Questo disallineamento non equivale a un errore del blocco delle inserzioni: la sua risposta vuota usa sponsoredMessagesEmpty, che mantiene ID e formato. Gli oggetti Postbox usati da archivio e pulizia vengono letti mediante API native e non attraverso questo parser TL incorporato.

La correzione locale intercetta i tre controlli Swift esportati e importati dalla UI: `Message.isCopyProtected()`, `Peer.isCopyProtectionEnabled` ed `EnginePeer.isCopyProtectionEnabled`. Sono stati verificati nel binario arm64 il registro del contesto, i parametri metadata/witness del protocollo e il layout di EnginePeer (8 byte). Con la preferenza attiva restituiscono false; disattivandola richiamano i controlli originali. Non vengono modificati record Postbox o flag memorizzati.

Quando tutti e tre gli hook risultano installati nel processo corrente, `TLParser.handleResponse` lascia intatti i byte originali e non usa il vecchio parser. In caso contrario resta il percorso legacy, con i limiti sopra documentati. Nei processi arm64e il nuovo adattatore non viene installato: la compatibilita non e certificata da questa IPA arm64. I vincoli applicati dal server restano indipendenti dai controlli UI.

Il fixture aggiunto usa i moduli Postbox/TelegramCore separati, il rebinding reale e consumer Swift con `-Onone` e `-O`; verifica anche il ripristino dei controlli dopo la disattivazione e gli otto tag dell'enum. Il fixture ha superato entrambi i livelli di ottimizzazione nel run 50841024345; nello stesso run passa anche il test della policy bozze. Non e stato eseguito localmente su Windows.

## Build CI

Nel [run 50832700510](https://github.com/TheWinner02/TGExtra/actions/runs/50832700510) i test del carrier di rete passano per i quattro producer, sia con `-Onone` sia con `-O`. Il job rootful si interrompe durante Configure Theos: Homebrew non riesce a collegare OpenSSL 3 perche `/usr/local/bin/openssl` appartiene a OpenSSL 1.1.

Entrambi i workflow usano ora `scripts/install-build-tools.sh`: scollega i vecchi link OpenSSL 1.1, mantiene i file installati e installa gli strumenti richiesti senza aggiornare quelli gia presenti. Il job di iniezione IPA riceve lo stesso helper tramite l'artifact dependencies. Aggiunti test della policy bozze e dell'ABI dei controlli protetti, oltre al controllo sintattico dei nuovi bridge con l'SDK dei pacchetti.

Nel [run 50841024345](https://github.com/TheWinner02/TGExtra/actions/runs/50841024345) i nuovi test bozze e protezione nativa passano. Configure Theos fallisce ancora: `brew unlink openssl@1.1` riporta 0 link rimossi, ma `bin/openssl` punta ancora a `opt/openssl@1.1/bin/openssl`. L'helper ora rimuove anche i link residui `bin/openssl` e `bin/c_rehash`, soltanto se puntano esplicitamente alla vecchia installazione. Verificati con comandi simulati i target assoluti/relativi, la conservazione di target diversi e file normali, l'installazione di solo ldid e la propagazione degli errori. Serve una nuova esecuzione su macOS per confermare il setup completo.

Nel [run 50845159375](https://github.com/TheWinner02/TGExtra/actions/runs/50845159375) il setup Homebrew/Theos passa. Build Package fallisce invece con quattro `-Werror,-Wunused-function` nel nuovo adattatore su arm64e: il ramo di installazione era escluso, ma i relativi helper restavano compilati. La correzione locale esclude anche gli helper quando `ptrauth_calls` e attivo, mantenendo le due funzioni pubbliche e il ritorno legacy. Il controllo preliminare dei bridge ora abilita `-Werror=unused-function` per entrambe le architetture. La nuova compilazione macOS resta da eseguire.

## Riproduzione e limiti

```powershell
python scripts/inspect-native-schema.py "C:/Users/u1645/Downloads/app.swiftgram.ios-13.5-eeveedecrypter.ipa" --output "$env:TEMP/tgextrafe-13.5-native-schema.json"
```

Il nuovo script usa soltanto la libreria standard Python e il lettore Mach-O del repository. Non carica o esegue codice dell'IPA. Le correzioni restano locali su dev: nessun commit o push eseguito.

Prossimo passo: confermare il setup Homebrew corretto e compilare i pacchetti, poi provare le opzioni sul dispositivo. Per le altre funzioni non sono emersi ulteriori disallineamenti nei punti controllati; restano i limiti esplicitati nella tabella.
