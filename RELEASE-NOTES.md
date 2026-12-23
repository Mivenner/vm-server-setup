# VM Server Setup 1.0.2

Release di correzione e trasparenza: prima mostra il piano, poi applica; questa versione rende vere e verificabili le promesse su firewall, backup e guard SSH.

## Correzioni

- **Policy firewall davvero su blocco.** Prima di attivare il firewall vengono aperte la porta SSH e le porte del profilo, poi impostata la policy predefinita in ingresso su blocco (`ufw default deny incoming` o target `DROP` firewalld). Lo stato precedente viene salvato con timestamp nella cartella di output.
- **Regole preesistenti visibili.** Il piano elenca le regole ufw/firewalld già presenti e dichiara che restano attive: lo script aggiunge porte e policy, non rimuove regole.
- **Backup prima delle modifiche.** `/etc/hosts`, aggiornamenti automatici e jail fail2ban vengono copiati con timestamp prima della scrittura; se il backup fallisce, il file non viene modificato.
- **Guard anti-blocco SSH.** Password e root vengono limitati solo con una chiave SSH valida e utilizzabile, con permessi e proprietario verificati o corretti in modo idempotente, incluso il bit setgid ereditato dalla home su Alpine (`.ssh` 2700 → 700).
- **`html_esc` corretto su bash 5.2+** per i report HTML.

## Altro

- Licenza MIT esplicita, test di regressione in CI su più distribuzioni, `.gitignore` per report/log generati.
- Provato in automatico in container; firewall, fail2ban e servizi non partono in container. **Prima prova su VM o server di test, con snapshot se possibile.** Dopo l'applicazione, provare un secondo accesso SSH prima di chiudere la sessione.

## Aggiornamento

Scaricare `vm-server-setup.sh` e `vm-server-setup.sh.sha256` dalla release e verificare con `sha256sum -c vm-server-setup.sh.sha256`. I profili esistenti restano compatibili.
