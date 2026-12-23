<p align="center"><img src="logo.png" width="96" alt="vm technology"></p>
<h1 align="center">VM Server Setup</h1>
<p align="center">Prepara un server Linux appena installato partendo da un profilo: utente amministratore, SSH, firewall, aggiornamenti automatici. Prima mostra il piano, poi applica.</p>

---

## Requisiti

- bash 4 o successivo (lo script lo verifica e si ferma se manca)
- root (`sudo`) per applicare le modifiche con `--applica`; il piano si può leggere anche senza root, ma lo stato attuale di SSH, sudo e firewall non sarà leggibile
- una distribuzione tra Debian/Ubuntu, RHEL/Rocky/Alma/Fedora, openSUSE, Arch e Alpine (vedi la sezione Distribuzioni)
- python3 solo per `--serve` (pubblicazione del report via web)
- systemd o OpenRC per avviare i servizi (fail2ban, firewalld, guest agent); senza, le voci vengono installate e configurate ma l'avvio va fatto a mano

## Uso rapido

```bash
git clone https://github.com/Mivenner/vm-server-setup.git && cd vm-server-setup

# 1. il piano: cosa verrebbe fatto, senza toccare nulla
sudo ./vm-server-setup.sh -p profili/base.conf

# 2. l'applicazione
sudo ./vm-server-setup.sh -p profili/base.conf --applica
```

Le voci che cambiano da server a server si passano sulla riga di comando, senza modificare il profilo:

```bash
sudo ./vm-server-setup.sh -p profili/vm-proxmox.conf \
     --set HOSTNAME=srv-web01 --set UTENTE_ADMIN=mike --set CHIAVE_SSH=/root/mike.pub --applica
```

Lo script si può rilanciare quante volte si vuole: quello che è già a posto non viene rifatto. Alla fine restano in `./server-setup/` il report HTML e il report JSON; il file di log con ogni comando eseguito viene creato solo con `--applica` (in modalità piano non viene eseguito nessun comando, quindi non c'è nessun log).

Per vedere il report dal browser: `--serve`. Attenzione a cosa espone: `--serve` pubblica via web l'intera cartella di output — report HTML, report JSON e, quando presente, il file di log — in ascolto per impostazione predefinita solo su localhost (127.0.0.1, porta 8080). Con `--bind` su un altro indirizzo la cartella diventa raggiungibile dalla rete, senza autenticazione: usarlo solo se si accetta che chiunque raggiunga quell'indirizzo possa leggere report e log.

## Profili

| Profilo | A cosa serve |
|---|---|
| `base.conf` | il minimo: fuso orario, aggiornamenti, pacchetti di base, root solo con chiave, firewall, aggiornamenti automatici |
| `vm-proxmox.conf` | come base, più QEMU guest agent, fail2ban, accesso SSH solo con chiave e senza root |
| `web.conf` | server esposto: porte 80 e 443 aperte, fail2ban, accesso SSH solo con chiave e senza root |

Un profilo è un file di testo `CHIAVE=VALORE`. Una voce vuota o assente non viene toccata.

| Voce | Valori | Cosa fa |
|---|---|---|
| `HOSTNAME` | nome | imposta il nome host |
| `TIMEZONE` | es. `Europe/Rome` | imposta il fuso orario |
| `SINCRONIZZA_ORA` | si/no | attiva la sincronizzazione dell'orario (systemd-timesyncd o chrony) |
| `AGGIORNA` | si/no | installa tutti gli aggiornamenti disponibili |
| `PACCHETTI` | elenco | installa i pacchetti indicati |
| `UTENTE_ADMIN` | nome utente | crea l'utente e gli dà sudo |
| `CHIAVE_SSH` | chiave pubblica o file `.pub` | la aggiunge alle chiavi autorizzate dell'utente |
| `SUDO_SENZA_PASSWORD` | si/no | sudo senza chiedere la password |
| `SSH_ROOT` | no / chiave / si | accesso di root via SSH: vietato, solo con chiave, anche con password |
| `SSH_PASSWORD` | no / si | accesso SSH con password |
| `FIREWALL` | si/no | attiva il firewall con policy predefinita in ingresso su blocco (deny per ufw, target DROP per firewalld); la porta SSH resta sempre aperta |
| `PORTE_APERTE` | es. `80/tcp 443/tcp` | altre porte da aprire |
| `AGGIORNAMENTI_AUTO` | si/no | aggiornamenti di sicurezza automatici |
| `FAIL2BAN` | si/no | blocca gli indirizzi che sbagliano troppe volte la password SSH |
| `GUEST_AGENT` | si/no | installa QEMU guest agent (VM su Proxmox/KVM) |

## Per non restare chiusi fuori

- `SSH_PASSWORD=no` viene applicato solo se esiste almeno un utente con una chiave SSH valida e utilizzabile con cui si potrà ancora entrare: `authorized_keys` deve contenere una riga con formato di chiave valido e permessi e proprietario devono essere corretti (cartella `.ssh` 700, file 600, proprietario l'utente). Se i permessi sono errati vengono segnalati nel piano e corretti in applicazione; se non c'è nessuna chiave utilizzabile la voce viene saltata con un avviso.
- `SSH_ROOT=no` viene applicato solo se esiste un altro utente amministratore.
- La configurazione SSH viene verificata con `sshd -t` prima di essere attivata; se non è valida viene ripristinata quella precedente. Dopo la modifica lo script rilegge la configurazione effettiva e segnala se un altro file ha la precedenza.
- Il firewall apre la porta SSH, imposta la policy predefinita in ingresso su blocco e solo dopo si attiva; prima di cambiare policy e regole salva lo stato attuale in un file con timestamp nella cartella di output. Nel piano le regole firewall preesistenti sono elencate e restano attive: lo script aggiunge porte e policy, non rimuove regole.
- Prima di modificare `/etc/hosts`, la configurazione degli aggiornamenti automatici e la jail di fail2ban viene salvata una copia con timestamp (`<file>.vmsetup-<data-ora>`), come già avviene per `sshd_config`; i backup sono annunciati nel piano e riportati nel report.
- **Dopo l'applicazione, prima di chiudere la sessione, aprire un secondo terminale e provare a entrare.**

## Distribuzioni

| | Debian / Ubuntu | RHEL / Rocky / Alma / Fedora | openSUSE | Arch | Alpine |
|---|---|---|---|---|---|
| Sistema, pacchetti, utente, SSH | sì | sì | sì | sì | sì |
| Firewall | ufw | firewalld | firewalld | ufw | ufw |
| Aggiornamenti automatici | unattended-upgrades | dnf-automatic | non gestiti | non gestiti | non gestiti |
| fail2ban | sì | sì (da EPEL) | sì | sì | sì |

I nomi in `PACCHETTI` sono quelli della distribuzione: un nome che non esiste viene segnalato senza fermare il resto.

## Limiti

- Provato in automatico dentro container di ogni distribuzione (vedi la scheda Actions), dove firewall, fail2ban e servizi non possono partire. **Su un server vero conviene provarlo la prima volta su una VM di test.**
- Con Docker, le porte pubblicate dai container scavalcano ufw: è un comportamento noto di Docker, non dello script.
- Non cambia la porta di SSH e non tocca la configurazione di rete.
- Per decine di server o configurazioni complesse lo strumento giusto è Ansible. Questo script serve quando si vuole preparare un server in due minuti senza altro che bash.

## Versione

Versione attuale: **1.0.2**, scaricabile dalla [Release v1.0.2](https://github.com/Mivenner/vm-server-setup/releases/tag/v1.0.2) con file SHA256 per la verifica. Le modifiche di ogni versione sono elencate nel [CHANGELOG](CHANGELOG.md).

## Licenza

VM Server Setup è distribuito con licenza MIT: vedi il file [LICENSE](LICENSE).

---

Altri strumenti vm technology per Linux: [Health Check](https://github.com/Mivenner/vm-linux-health-check) · [Network Check](https://github.com/Mivenner/vm-network-check) · [Server Setup](https://github.com/Mivenner/vm-server-setup) · [Proxmox Toolkit](https://github.com/Mivenner/vm-proxmox-toolkit)
