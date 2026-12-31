# Swiftgram 13.5: verifica notifiche push

Percorso dichiarato: IPA originale -> GitHub Actions (iniezione e patch) -> Ksign (firma e installazione). Verifica locale di sola lettura; workflow, app e impostazioni di firma non modificati. I risultati dell'IPA originale sono in [swiftgram-13.5-push-audit.json](swiftgram-13.5-push-audit.json).

## IPA originale

- Bundle ID: `app.swiftgram.ios`, versione 13.5.
- Autorizzazione push incorporata: `aps-environment = production`.
- Application identifier: `XQN86NH3QN.app.swiftgram.ios`.
- App Group dichiarato: `group.app.swiftgram.ios`, comune all'app e alle sei estensioni.
- Presenti `remote-notification` fra le modalita in background, NotificationServiceExtensionv1 e NotificationContentExtension.
- Nessun `embedded.mobileprovision` nell'app o nelle estensioni esaminate. Questo dato dell'IPA originale non dimostra che il profilo usato successivamente da Ksign sia valido o invalido.

Sono stati letti i plist e i blob di autorizzazioni XML nel Mach-O; non sono state validate le firme o la catena dei certificati. La presenza dei requisiti statici non dimostra registrazione APNs, autorizzazione dell'utente o consegna dal server.

## Iniezione: perdita delle autorizzazioni nel workflow

In `.github/workflows/ipa.yml:176` viene eseguito `ldid -S "$BIN_PATH"`, senza file di autorizzazioni. La documentazione di ldid specifica che questa forma firma senza entitlements. Il workflow non salva prima le autorizzazioni originali e non le ripristina esplicitamente. E quindi un difetto concreto di conservazione dei metadata, anche se il risultato finale dipende dalla successiva rifirma con Ksign.

Il sorgente ipapatch esaminato conserva gli entitlements che trova: non recupera quelli gia persi. Il confronto degli artifact ricevuti, descritto sotto, conferma la perdita degli entitlements gia nella fase injected. La versione esatta di tutte le dipendenze usate non e stata certificata.

Prima di correggere la pipeline bisogna conservare i metadata originali prima della prima modifica del binario e verificarli dopo ogni fase. La firma finale deve comunque usare autorizzazioni consentite dal profilo: copiare una voce nel plist non conferisce una capability APNs.

Riferimenti: [manuale ldid](https://github.com/ProcursusTeam/ldid/blob/master/docs/ldid.1), [ipapatch inject.go esaminato](https://github.com/asdfzxcvbn/ipapatch/blob/60119f79ca3cef90175357559640596c5b820109/inject.go).

## Confronto degli artifact Actions ricevuti

Esaminati `injected-artifacts/app.swiftgram.ios-13.5-TGExtraFE-2.0.ipa` e `patched-artifacts/app.swiftgram.ios-13.5-TGExtraFE-2.0.ipa`. Hash e dettagli sono in [swiftgram-13.5-push-stages.json](swiftgram-13.5-push-stages.json).

| Controllo | Originale | Injected | Patched |
| --- | --- | --- | --- |
| Bundle ID principale | app.swiftgram.ios | invariato | invariato |
| aps-environment principale | production | assente | assente |
| App Groups nell'eseguibile principale | group.app.swiftgram.ios | assenti | assenti |
| application-identifier principale | XQN86NH3QN.app.swiftgram.ios | assente | assente |
| Entitlements XML e DER principali | presenti | assenti | assenti |
| Sei estensioni, comprese NotificationService e NotificationContent | presenti | presenti | presenti |
| Entitlements XML delle sei estensioni | presenti | invariati | invariati |
| Info.plist app ed estensioni | riferimento | byte per byte invariati | byte per byte invariati |

Nell'archivio injected cambia un solo file preesistente: l'eseguibile principale; vengono aggiunte tre librerie e le risorse del tweak. La patch successiva cambia sette eseguibili (app e sei estensioni) e aggiunge zxPluginsInject.dylib. Non vengono rimossi file nelle due transizioni, ne trovate entry ZIP duplicate.

La libreria zxPluginsInject risulta risolvibile tramite gli LC_RPATH propri dell'app e delle due estensioni notifiche; questo esclude un errore evidente di percorso per tale libreria, non certifica il caricamento o l'esecuzione sul dispositivo. L'NSEFix incluso coincide byte per byte con l'asset pubblico ispezionato nel controllo precedente.

La perdita delle autorizzazioni prima di Ksign e quindi confermata sugli artifact reali. Non dimostra ancora la causa finale delle push mancanti: Ksign potrebbe ricostruire o sostituire le autorizzazioni durante la firma. L'export Ksign ricevuto successivamente conferma che l'autorizzazione push non viene ripristinata. Nessuna modifica funzionale o al workflow eseguita durante questo controllo.

## Contenitori condivisi: possibile interferenza

La pipeline carica SideloadFix e NSEFix nell'app principale e applica poi ipapatch all'app e alle estensioni.

Il sorgente SideloadFix esaminato sostituisce le richieste ai contenitori App Group con directory in `Documents/FakeGroupContainers`. Il sorgente zxPluginsInject esaminato usa invece un contenitore condiviso disponibile, oppure un diverso percorso di fallback nei Documents. Due processi che risolvono lo stesso gruppo verso posizioni diverse potrebbero non condividere i dati richiesti dall'estensione notifiche.

Anche l'asset pubblico NSEFix contiene il simbolo di un hook dello stesso metodo `containerURLForSecurityApplicationGroupIdentifier:`. Il repository pubblica soltanto un README: dai simboli non si puo dedurre l'intero comportamento del relativo hook.

Questi sono indizi di una possibile interferenza, non la dimostrazione di quale implementazione prevalga o che causi l'assenza delle push. Il sorgente corrente non certifica la corrispondenza con i dylib scaricati dalla specifica build. Non rimuovere indiscriminatamente i fix: potrebbero essere necessari all'avvio o all'accesso ai dati.

Riferimenti: [SideloadFix esaminato](https://github.com/TheWinner02/SideloadFix/blob/4a4572573fdbfc01c091f7b9bb3b1a5c34807101/Tweak/SideloadFix.x), [zxPluginsInject esaminato](https://github.com/asdfzxcvbn/zxPluginsInject/blob/d849cd510f9a925d692941b8d43c5efe1ca56649/src/SideloadFix.xm), [NSEFix](https://github.com/TheWinner02/NSEFix).

## TGExtraFE e Ksign

Nei sorgenti compilati di TGExtraFE esaminati non emergono hook espliciti di registerForRemoteNotifications, dei relativi callback o di UNUserNotificationCenter. NetworkPolicy blocca RPC specifiche di privacy/annunci; le richieste non riconosciute passano. Questo riduce il sospetto di un blocco intenzionale delle push, ma non esclude interferenze indirette a runtime.

Ksign e configurabile: il sorgente esaminato espone Bundle ID personalizzato, file entitlements, opzioni sui file e sulle estensioni. Non conosciamo versione, opzioni effettive e profilo dell'installazione dell'utente. Il solo nome Ksign non permette di stabilire quali autorizzazioni arrivino nell'app installata.

Gli artifact IPA di Actions e l'export finale Ksign sono stati confrontati. Il profilo di firma non e incluso nell'export. Non servono chiavi private o file p12. Controllare per ogni app/estensione: Bundle ID, application identifier, autorizzazione APNs, App Groups/keychain, presenza delle estensioni e autorizzazioni del profilo se disponibile. Un profilo assente dall'archivio finale puo limitare l'analisi: non prova da solo il motivo del guasto.

Riferimenti: [opzioni Ksign esaminate](https://github.com/Nyasami/Ksign/blob/c14dedc0c9dadb669021cce83435b14f781b8412/Ksign/Backend/Observable/OptionsManager.swift), [requisiti e diagnosi APNs Apple](https://developer.apple.com/library/archive/technotes/tn2265/).

## Export firmato da Ksign

L'archivio Swiftgram_13.5_1797940942.ipa mantiene il Bundle ID app.swiftgram.ios, la build 370, tutte le sei estensioni e le librerie iniettate. La firma principale non dichiara aps-environment in XML o DER. L'application-identifier dichiara il medesimo App ID estraneo a Swiftgram nelle firme di app ed estensioni, nonostante i Bundle ID distinti nei plist. La firma sostituisce inoltre group.app.swiftgram.ios con cinque altri gruppi.

Remove Provisioning risulta attivo nello screenshot e l'export non include profili embedded.mobileprovision. Questa corrispondenza non consente di stabilire se il profilo selezionato autorizzasse le push, o se Ksign le abbia omesse in fase di firma. Disattivare Remove Provisioning e conservare un nuovo export con lo stesso profilo permette di distinguere i due casi se il profilo viene incluso. Per un'installazione con push servono un App ID coerente e una firma/profilo che autorizzino aps-environment, oltre a un test di consegna sul dispositivo.

## Secondo export Ksign con profilo incluso

L'archivio Swiftgram_13.5_1797941406.ipa contiene un profilo nell'app principale. Il profilo dichiara un App ID esplicito che coincide con quello della firma, ma appartiene a un altro bundle rispetto ad app.swiftgram.ios. Il profilo e la firma dell'app non contengono aps-environment. Le sei estensioni rimangono presenti. Il profilo non autorizza il gruppo originale di Swiftgram e la firma non lo include.

La prova conferma che il profilo selezionato non offre la configurazione APNs necessaria. Prima di intervenire sul workflow, occorre un profilo legittimo per un App ID coerente con il client e autorizzato alle push. Conservare il profilo nell'export rende possibile il controllo. I risultati sono in [swiftgram-13.5-push-stages.json](swiftgram-13.5-push-stages.json). L'ispezione legge i dati del profilo senza validare la catena di fiducia o la consegna APNs.

## Prova sul dispositivo

Confrontare prima l'IPA originale firmata con Ksign e poi quella con il tweak, mantenendo lo stesso profilo e le stesse impostazioni. Non richiedere cancellazioni che possano perdere dati senza backup. Distinguere: nessun token/errore di registrazione, token registrato ma nessuna consegna, notifica ricevuta con contenuto mancante, crash dell'estensione. Verificare anche permessi iOS, impostazioni notifiche del client e Focus.

Una notifica service extension elabora una notifica gia consegnata: un problema nell'estensione non dimostra un problema del trasporto APNs. Per distinguere i casi servono callback/log del dispositivo e crash report dell'estensione, senza pubblicare token push o contenuti dei messaggi.
