# Changelog

Tutte le modifiche rilevanti di VM Server Setup sono elencate in questo file.
Il formato segue [Keep a Changelog](https://keepachangelog.com/it/1.1.0/).

## [1.0.2] - 2026-12-23

### Corretto

- Firewall: la policy predefinita in ingresso viene ora impostata davvero su blocco prima dell'attivazione (`ufw default deny incoming` per ufw, target `DROP` della zona predefinita per firewalld), dopo l'apertura della porta SSH. Prima il piano affermava che il resto del traffico in ingresso veniva bloccato, ma su un sistema con policy predefinita `allow` preesistente non era vero. Lo stato del firewall viene salvato prima delle modifiche in un file con timestamp nella cartella di output.
- Backup mancanti: prima di modificare `/etc/hosts`, `/etc/apt/apt.conf.d/20auto-upgrades`, `automatic.conf` di dnf e la jail di fail2ban viene salvata una copia con timestamp (`<file>.vmsetup-<data-ora>`, come già avveniva per `sshd_config`). I backup sono annunciati nel piano e riportati nel report; se un backup non riesce, il file non viene modificato.
- Piano firewall trasparente: le regole preesistenti di ufw/firewalld sono elencate nel piano e nel report e restano attive; lo script aggiunge porte e policy senza rimuoverle. Corretto anche `html_esc` su bash 5.2 e successivi.
- Guard anti-blocco SSH rafforzato: l'accesso SSH con password viene disattivato solo se esiste una chiave davvero utilizzabile. `authorized_keys` deve contenere almeno una riga con formato di chiave valido (tipo `ssh-rsa`/`ssh-ed25519`/`ecdsa-...` seguito da base64) e vengono verificati permessi e proprietario (cartella `.ssh` 700, file 600, proprietario l'utente): se sono errati vengono segnalati nel piano e corretti in applicazione, in modo idempotente. Su Alpine la home creata da `adduser` è setgid (2755) e `.ssh` eredita il bit: `chmod 700` su una cartella lo conserva (2700), quindi il setgid viene ora tolto esplicitamente, altrimenti la chiave risultava non correggibile e l'accesso con password restava attivo.

### Aggiunto

- File `LICENSE` con licenza MIT.
- Test di regressione in `tests/test_regressioni.sh`, eseguiti anche in CI: coprono la policy del firewall, i backup e il guard SSH, oltre alla modalità piano.

### Documentazione

- README: nuove sezioni Requisiti, Licenza e Versione/Changelog; precisato che il file di log viene creato solo con `--applica` e che `--serve` espone via web l'intera cartella di output (log incluso, quando presente), con ascolto predefinito solo su localhost.

## [1.0.1] - 2026-11-14

### Corretto

- Lettura della configurazione SSH effettiva con OpenSSH 10.

## [1.0] - 2026-11-14

### Aggiunto

- Prima versione: preparazione di un server Linux da profilo (utente amministratore, SSH, firewall, aggiornamenti automatici, fuso orario, pacchetti di base), con modalità piano prima dell'applicazione.
