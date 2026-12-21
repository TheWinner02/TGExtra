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

Il sorgente ipapatch esaminato conserva gli entitlements che trova: non recupera quelli gia persi. Non abbiamo ancora confrontato l'artifact effettivamente scaricato dall'utente, ne verificato la versione esatta di ogni dipendenza usata in quella esecuzione.

Prima di correggere la pipeline bisogna conservare i metadata originali prima della prima modifica del binario e verificarli dopo ogni fase. La firma finale deve comunque usare autorizzazioni consentite dal profilo: copiare una voce nel plist non conferisce una capability APNs.

Riferimenti: [manuale ldid](https://github.com/ProcursusTeam/ldid/blob/master/docs/ldid.1), [ipapatch inject.go esaminato](https://github.com/asdfzxcvbn/ipapatch/blob/60119f79ca3cef90175357559640596c5b820109/inject.go).

## Contenitori condivisi: possibile interferenza

La pipeline carica SideloadFix e NSEFix nell'app principale e applica poi ipapatch all'app e alle estensioni.

Il sorgente SideloadFix esaminato sostituisce le richieste ai contenitori App Group con directory in `Documents/FakeGroupContainers`. Il sorgente zxPluginsInject esaminato usa invece un contenitore condiviso disponibile, oppure un diverso percorso di fallback nei Documents. Due processi che risolvono lo stesso gruppo verso posizioni diverse potrebbero non condividere i dati richiesti dall'estensione notifiche.

Anche l'asset pubblico NSEFix contiene il simbolo di un hook dello stesso metodo `containerURLForSecurityApplicationGroupIdentifier:`. Il repository pubblica soltanto un README: dai simboli non si puo dedurre l'intero comportamento del relativo hook.

Questi sono indizi di una possibile interferenza, non la dimostrazione di quale implementazione prevalga o che causi l'assenza delle push. Il sorgente corrente non certifica la corrispondenza con i dylib scaricati dalla specifica build. Non rimuovere indiscriminatamente i fix: potrebbero essere necessari all'avvio o all'accesso ai dati.

Riferimenti: [SideloadFix esaminato](https://github.com/TheWinner02/SideloadFix/blob/4a4572573fdbfc01c091f7b9bb3b1a5c34807101/Tweak/SideloadFix.x), [zxPluginsInject esaminato](https://github.com/asdfzxcvbn/zxPluginsInject/blob/d849cd510f9a925d692941b8d43c5efe1ca56649/src/SideloadFix.xm), [NSEFix](https://github.com/TheWinner02/NSEFix).

## TGExtra e Ksign

Nei sorgenti compilati di TGExtra esaminati non emergono hook espliciti di registerForRemoteNotifications, dei relativi callback o di UNUserNotificationCenter. NetworkPolicy blocca RPC specifiche di privacy/annunci; le richieste non riconosciute passano. Questo riduce il sospetto di un blocco intenzionale delle push, ma non esclude interferenze indirette a runtime.

Ksign e configurabile: il sorgente esaminato espone Bundle ID personalizzato, file entitlements, opzioni sui file e sulle estensioni. Non conosciamo versione, opzioni effettive e profilo dell'installazione dell'utente. Il solo nome Ksign non permette di stabilire quali autorizzazioni arrivino nell'app installata.

Per il confronto servono l'artifact IPA di Actions e l'IPA finale esportata dopo la firma Ksign. Non servono chiavi private o file p12. Controllare per ogni app/estensione: Bundle ID, application identifier, autorizzazione APNs, App Groups/keychain, presenza delle estensioni e autorizzazioni del profilo se disponibile. Un profilo assente dall'archivio finale puo limitare l'analisi: non prova da solo il motivo del guasto.

Riferimenti: [opzioni Ksign esaminate](https://github.com/Nyasami/Ksign/blob/c14dedc0c9dadb669021cce83435b14f781b8412/Ksign/Backend/Observable/OptionsManager.swift), [requisiti e diagnosi APNs Apple](https://developer.apple.com/library/archive/technotes/tn2265/).

## Prova sul dispositivo

Confrontare prima l'IPA originale firmata con Ksign e poi quella con il tweak, mantenendo lo stesso profilo e le stesse impostazioni. Non richiedere cancellazioni che possano perdere dati senza backup. Distinguere: nessun token/errore di registrazione, token registrato ma nessuna consegna, notifica ricevuta con contenuto mancante, crash dell'estensione. Verificare anche permessi iOS, impostazioni notifiche del client e Focus.

Una notifica service extension elabora una notifica gia consegnata: un problema nell'estensione non dimostra un problema del trasporto APNs. Per distinguere i casi servono callback/log del dispositivo e crash report dell'estensione, senza pubblicare token push o contenuti dei messaggi.
