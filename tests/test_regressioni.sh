#!/usr/bin/env bash
# Test di regressione di VM Server Setup.
# Non richiede root e non applica modifiche: esercita le funzioni dello script
# (estratte dal file) e la modalita' piano su profili temporanei.
# Uso: bash tests/test_regressioni.sh   (codice di uscita 0 = tutto ok)

set -u
cd "$(dirname "$0")/.." || exit 1
SCRIPT="vm-server-setup.sh"
PASS=0; FAIL=0; SKIP=0

ok()     { PASS=$((PASS+1)); printf 'ok %d - %s\n' "$((PASS+FAIL))" "$1"; }
not_ok() { FAIL=$((FAIL+1)); printf 'NON ok %d - %s\n' "$((PASS+FAIL))" "$1"; }
skip()   { SKIP=$((SKIP+1)); printf 'saltato - %s (%s)\n' "$1" "$2"; }
check()  { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$desc"; else not_ok "$desc"; fi; }

# estrae la definizione di una funzione dallo script (da "nome() {" alla "}" a inizio riga)
extract() { awk -v fn="$1" '$0 ~ "^" fn "\\(\\) \\{" { f=1 } f { print } f && /^\}/ { exit }' "$SCRIPT"; }
line_of() { grep -n -m1 -F -e "$1" "$SCRIPT" | cut -d: -f1; }

TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT

echo "== Sintassi =="
check "bash -n sullo script" bash -n "$SCRIPT"
check "bash -n su questo file di test" bash -n tests/test_regressioni.sh

echo "== Firewall: policy predefinita in ingresso =="
# ordine ufw: apertura porte (SSH inclusa) prima della policy deny, policy prima dell'attivazione
a="$(line_of 'run ufw allow')"; d="$(line_of 'run ufw default deny incoming')"; e="$(line_of 'ufw --force enable')"
if [ -n "$a" ] && [ -n "$d" ] && [ -n "$e" ] && [ "$a" -lt "$d" ] && [ "$d" -lt "$e" ]; then
    ok "ufw: apertura porte < default deny incoming < attivazione"
else
    not_ok "ufw: apertura porte < default deny incoming < attivazione (righe: allow=$a deny=$d enable=$e)"
fi
# ordine firewalld: porte e target DROP nella configurazione permanente prima dell'avvio
a="$(line_of 'firewall-offline-cmd --zone="$zone" --add-port=')"; d="$(line_of '--set-target=DROP')"; e="$(line_of 'systemctl enable --now firewalld')"
if [ -n "$a" ] && [ -n "$d" ] && [ -n "$e" ] && [ "$a" -lt "$d" ] && [ "$d" -lt "$e" ]; then
    ok "firewalld: apertura porte < target DROP < avvio"
else
    not_ok "firewalld: apertura porte < target DROP < avvio (righe: add-port=$a target=$d enable=$e)"
fi
# il piano deve descrivere la policy che verra' impostata, per entrambi i firewall
check "piano ufw: descrive la policy deny" grep -q 'policy predefinita in ingresso su deny (ufw default deny incoming)' "$SCRIPT"
check "piano firewalld: descrive il target DROP" grep -q 'target su DROP (policy predefinita in ingresso: blocco)' "$SCRIPT"
# backup dello stato prima del cambio di policy
check "ufw: backup dello stato con timestamp" grep -q 'ufw-status-prima-\$STAMP' "$SCRIPT"
check "firewalld: backup dello stato con timestamp" grep -q 'firewalld-stato-prima-\$STAMP' "$SCRIPT"
# lettura della policy attuale dall'output di "ufw status verbose"
eval "$(extract ufw_policy_deny)"
if printf 'Status: active\nDefault: deny (incoming), allow (outgoing), deny (routed)\n' | ufw_policy_deny; then
    ok "ufw_policy_deny riconosce deny (incoming)"
else
    not_ok "ufw_policy_deny riconosce deny (incoming)"
fi
if printf 'Status: active\nDefault: allow (incoming), allow (outgoing), disabled (routed)\n' | ufw_policy_deny; then
    not_ok "ufw_policy_deny rifiuta allow (incoming)"
else
    ok "ufw_policy_deny rifiuta allow (incoming)"
fi

echo "== Piano (integrazione, nessuna modifica) =="
printf 'FIREWALL=si\nPORTE_APERTE="80/tcp"\n' > "$TMP/piano.conf"
bash "./$SCRIPT" --no-color -p "$TMP/piano.conf" -o "$TMP/out" > "$TMP/piano.txt" 2>&1; code=$?
if grep -q 'In un container il firewall' "$TMP/piano.txt"; then
    skip "il piano elenca la policy deny" "ambiente container: voce firewall non applicabile"
    skip "codice di uscita del piano con modifiche previste" "ambiente container"
else
    if grep -qE 'policy predefinita in ingresso su deny|target su DROP' "$TMP/piano.txt"; then
        ok "il piano elenca la policy deny da impostare"
    else
        not_ok "il piano elenca la policy deny da impostare"
    fi
    if [ "$code" -eq 1 ]; then ok "piano con modifiche previste: codice di uscita 1"; else not_ok "piano con modifiche previste: codice di uscita 1 (ottenuto $code)"; fi
fi
check "il piano scrive il report JSON" test -n "$(ls "$TMP"/out/*.json 2>/dev/null)"
check "il piano NON crea il file di log (solo --applica lo crea)" test -z "$(ls "$TMP"/out/*.log 2>/dev/null)"

echo "== Backup prima delle sovrascritture =="
STAMP="20261208-200000"
eval "$(extract backup_file)"
printf 'contenuto originale\n' > "$TMP/prova.conf"
bak="$(backup_file "$TMP/prova.conf")"
if [ "$bak" = "$TMP/prova.conf.vmsetup-$STAMP" ] && [ -f "$bak" ]; then ok "backup_file crea la copia con timestamp"; else not_ok "backup_file crea la copia con timestamp (ottenuto: $bak)"; fi
check "la copia ha lo stesso contenuto dell'originale" cmp -s "$TMP/prova.conf" "$bak"
bak2="$(backup_file "$TMP/prova.conf")"
if [ -n "$bak2" ] && [ "$bak2" != "$bak" ] && [ -f "$bak2" ]; then ok "backup_file non sovrascrive un backup con lo stesso timestamp"; else not_ok "backup_file non sovrascrive un backup con lo stesso timestamp"; fi
bak3="$(backup_file "$TMP/non-esiste.conf")"; rc=$?
if [ -z "$bak3" ] && [ "$rc" -eq 0 ] && [ ! -e "$TMP/non-esiste.conf.vmsetup-$STAMP" ]; then ok "backup_file su file assente: nessuna copia, nessun errore"; else not_ok "backup_file su file assente: nessuna copia, nessun errore"; fi
# in ogni punto di scrittura il backup deve precedere la modifica
before() { # descrizione riga-backup riga-scrittura
    local desc="$1" b="$2" w="$3"
    if [ -n "$b" ] && [ -n "$w" ] && [ "$b" -lt "$w" ]; then ok "$desc"; else not_ok "$desc (backup riga $b, scrittura riga $w)"; fi
}
before "/etc/hosts: backup prima della modifica" "$(line_of 'backup_file /etc/hosts')" "$(line_of 'sed -i "s/^127')"
before "20auto-upgrades: backup prima della scrittura" "$(line_of 'backup_file "$f"')" "$(line_of '> "$f"; then')"
before "automatic.conf dnf: backup prima della modifica" "$(line_of 'backup_file "$conf"')" "$(line_of "sed -i -E 's/^[[:space:]]*#?[[:space:]]*apply_updates")"
before "jail fail2ban: backup prima della scrittura" "$(line_of 'backup_file "$jail"')" "$(line_of '} > "$jail"')"
# il piano deve annunciare i backup
check "piano: annuncia il backup di /etc/hosts" grep -q 'backup con timestamp di /etc/hosts' "$SCRIPT"
check "piano: annuncia il backup di 20auto-upgrades" grep -q 'backup con timestamp di \$f prima di scriverlo' "$SCRIPT"
check "piano: annuncia il backup di automatic.conf" grep -q 'backup con timestamp di automatic.conf prima di modificarlo' "$SCRIPT"
check "piano: annuncia il backup della jail fail2ban" grep -q 'backup con timestamp della jail' "$SCRIPT"
# integrazione piano: hostname diverso da quello attuale
printf 'HOSTNAME=nome-di-prova-xyz\nAGGIORNAMENTI_AUTO=si\nFAIL2BAN=si\n' > "$TMP/backup.conf"
bash "./$SCRIPT" --no-color -p "$TMP/backup.conf" -o "$TMP/out2" > "$TMP/backup.txt" 2>&1
if grep -q 'backup con timestamp di /etc/hosts' "$TMP/backup.txt"; then ok "il piano annuncia il backup di /etc/hosts"; else not_ok "il piano annuncia il backup di /etc/hosts"; fi
if grep -q 'Da fare: installare e attivare unattended-upgrades' "$TMP/backup.txt"; then
    if grep -q 'backup con timestamp di /etc/apt/apt.conf.d/20auto-upgrades' "$TMP/backup.txt"; then ok "il piano annuncia il backup di 20auto-upgrades"; else not_ok "il piano annuncia il backup di 20auto-upgrades"; fi
else
    skip "il piano annuncia il backup di 20auto-upgrades" "aggiornamenti automatici gia' attivi o gestore non apt"
fi
if grep -q 'Da fare: installare fail2ban' "$TMP/backup.txt"; then
    if grep -q 'backup con timestamp della jail' "$TMP/backup.txt"; then ok "il piano annuncia il backup della jail fail2ban"; else not_ok "il piano annuncia il backup della jail fail2ban"; fi
else
    skip "il piano annuncia il backup della jail fail2ban" "fail2ban gia' attivo o ambiente container"
fi

echo "== Guard SSH: chiave valida, permessi e proprieta' =="
eval "$(extract valid_key_line)"
eval "$(extract authorized_keys_valid)"
eval "$(extract key_file_problems)"
eval "$(extract key_check)"
eval "$(extract has_key)"
# chiave di prova: generata se ssh-keygen e' disponibile, altrimenti una stringa con formato valido
PUB="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM4Pq1iRr0yJm3jv0m8mV3m0V0x8e3o2o0mXk0bq3b1T prova@test"
if command -v ssh-keygen >/dev/null 2>&1 && ssh-keygen -t ed25519 -N '' -q -f "$TMP/id_prova" 2>/dev/null; then PUB="$(cat "$TMP/id_prova.pub")"; fi
check "valid_key_line accetta una chiave ed25519 valida" valid_key_line "$PUB"
check "valid_key_line accetta una riga con opzioni authorized_keys" valid_key_line "restrict,from=\"10.0.0.0/8\" $PUB"
if valid_key_line "ssh-ed25519 non!base64"; then not_ok "valid_key_line rifiuta base64 non valido"; else ok "valid_key_line rifiuta base64 non valido"; fi
if valid_key_line "ssh-ed25519 AAAA"; then not_ok "valid_key_line rifiuta una chiave troppo corta"; else ok "valid_key_line rifiuta una chiave troppo corta"; fi
if valid_key_line "questo non e' una chiave"; then not_ok "valid_key_line rifiuta una riga qualsiasi"; else ok "valid_key_line rifiuta una riga qualsiasi"; fi

TEST_HOME="$TMP/home"; ME="$(id -un)"
home_of() { printf '%s' "$TEST_HOME"; }
mkdir -p "$TEST_HOME/.ssh"; chmod 700 "$TEST_HOME/.ssh"
AK="$TEST_HOME/.ssh/authorized_keys"
# file vuoto
: > "$AK"; chmod 600 "$AK"
if authorized_keys_valid "$AK"; then not_ok "authorized_keys vuoto: nessuna chiave valida"; else ok "authorized_keys vuoto: nessuna chiave valida"; fi
key_check "$ME"
if [ "$K_EXISTS" -eq 1 ] && [ "$K_VALID" -eq 0 ]; then ok "key_check su file vuoto: esiste ma non valido"; else not_ok "key_check su file vuoto: esiste ma non valido"; fi
if has_key "$ME"; then not_ok "has_key falso con authorized_keys vuoto"; else ok "has_key falso con authorized_keys vuoto"; fi
# solo righe non valide
printf '# commento\nriga non valida\nssh-ed25519 non!base64\n' > "$AK"; chmod 600 "$AK"
if authorized_keys_valid "$AK"; then not_ok "authorized_keys con sole righe non valide: respinto"; else ok "authorized_keys con sole righe non valide: respinto"; fi
if has_key "$ME"; then not_ok "has_key falso con sole righe non valide"; else ok "has_key falso con sole righe non valide"; fi
# chiave valida in mezzo a commenti e righe non valide, permessi corretti
printf '# commento\nriga non valida\n%s\n' "$PUB" > "$AK"; chmod 600 "$AK"; chmod 700 "$TEST_HOME/.ssh"
check "authorized_keys_valid trova la chiave valida tra commenti e righe non valide" authorized_keys_valid "$AK"
check "has_key vero con chiave valida e permessi 700/600" has_key "$ME"
key_check "$ME"
if [ "$K_VALID" -eq 1 ] && [ -z "$K_PROBLEMS" ]; then ok "key_check: nessun problema con permessi corretti"; else not_ok "key_check: nessun problema con permessi corretti (problemi: $K_PROBLEMS)"; fi
# permessi errati sul file
chmod 644 "$AK"
if has_key "$ME"; then not_ok "has_key falso con authorized_keys a 644"; else ok "has_key falso con authorized_keys a 644"; fi
key_check "$ME"
case "$K_PROBLEMS" in *"permessi di $AK: 644 (attesi 600)"*) ok "key_check segnala i permessi 644 del file" ;; *) not_ok "key_check segnala i permessi 644 del file (problemi: $K_PROBLEMS)" ;; esac
if [ "$K_VALID" -eq 1 ]; then ok "key_check: la chiave resta valida anche con permessi errati (correggibili)"; else not_ok "key_check: la chiave resta valida anche con permessi errati (correggibili)"; fi
chmod 600 "$AK"
# permessi errati sulla cartella
chmod 755 "$TEST_HOME/.ssh"
key_check "$ME"
case "$K_PROBLEMS" in *"permessi di $TEST_HOME/.ssh: 755 (attesi 700)"*) ok "key_check segnala i permessi 755 della cartella .ssh" ;; *) not_ok "key_check segnala i permessi 755 della cartella .ssh (problemi: $K_PROBLEMS)" ;; esac
chmod 700 "$TEST_HOME/.ssh"
# proprietario errato (solo da root, con un altro utente disponibile)
if [ "$(id -u)" -eq 0 ] && id nobody >/dev/null 2>&1; then
    chown nobody "$AK"
    key_check "$ME"
    case "$K_PROBLEMS" in *"proprietario di $AK: nobody (atteso $ME)"*) ok "key_check segnala il proprietario errato" ;; *) not_ok "key_check segnala il proprietario errato (problemi: $K_PROBLEMS)" ;; esac
    if has_key "$ME"; then not_ok "has_key falso con proprietario errato"; else ok "has_key falso con proprietario errato"; fi
    chown "$ME" "$AK"
else
    skip "key_check segnala il proprietario errato" "serve root e un secondo utente"
    skip "has_key falso con proprietario errato" "serve root e un secondo utente"
fi
# key_usable con mock: add/run registrano o eseguono solo sui file temporanei, home_of punta alla home di prova
eval "$(extract key_usable)"
MOCK_LOG=""
add() { MOCK_LOG="$MOCK_LOG
$3 $2: $4"; }
run() { "$@"; }
have() { return 1; }
printf '%s\n' "$PUB" > "$AK"; chmod 644 "$AK"; chmod 755 "$TEST_HOME/.ssh"
APPLY=0; N_TODO=0; MOCK_LOG=""
if key_usable "$ME"; then ok "key_usable (piano): chiave valida con permessi errati conta come utilizzabile"; else not_ok "key_usable (piano): chiave valida con permessi errati conta come utilizzabile"; fi
case "$MOCK_LOG" in *"permessi/proprieta' da correggere"*) ok "key_usable (piano): segnala i permessi da correggere" ;; *) not_ok "key_usable (piano): segnala i permessi da correggere" ;; esac
if [ "$(stat -c %a "$AK")" = "644" ]; then ok "key_usable (piano): non modifica i permessi"; else not_ok "key_usable (piano): non modifica i permessi"; fi
APPLY=1; MOCK_LOG=""
if key_usable "$ME"; then ok "key_usable (applicazione mock): corregge e la chiave e' utilizzabile"; else not_ok "key_usable (applicazione mock): corregge e la chiave e' utilizzabile"; fi
if [ "$(stat -c %a "$AK")" = "600" ] && [ "$(stat -c %a "$TEST_HOME/.ssh")" = "700" ]; then ok "key_usable (applicazione mock): permessi impostati a 600/700"; else not_ok "key_usable (applicazione mock): permessi impostati a 600/700"; fi
case "$MOCK_LOG" in *"Permessi e proprieta' corretti"*) ok "key_usable (applicazione mock): segnala la correzione" ;; *) not_ok "key_usable (applicazione mock): segnala la correzione" ;; esac
MOCK_LOG=""
if key_usable "$ME" && [ -z "$MOCK_LOG" ]; then ok "key_usable e' idempotente: permessi gia' a posto, nessuna segnalazione"; else not_ok "key_usable e' idempotente: permessi gia' a posto, nessuna segnalazione"; fi
# regressione Alpine: home setgid (2755) -> .ssh eredita il setgid e chmod 700 lo conserva (2700);
# la correzione deve toglierlo, altrimenti la chiave risulta non correggibile e la password resta attiva
printf '%s\n' "$PUB" > "$AK"; chmod 600 "$AK"; chmod 2700 "$TEST_HOME/.ssh"
APPLY=1; MOCK_LOG=""
if key_usable "$ME"; then ok "key_usable (applicazione mock): .ssh setgid 2700 corretto e chiave utilizzabile"; else not_ok "key_usable (applicazione mock): .ssh setgid 2700 corretto e chiave utilizzabile"; fi
if [ "$(stat -c %a "$TEST_HOME/.ssh")" = "700" ]; then ok "key_usable (applicazione mock): setgid tolto, .ssh a 700"; else not_ok "key_usable (applicazione mock): setgid tolto, .ssh a 700 (trovato $(stat -c %a "$TEST_HOME/.ssh"))"; fi
printf 'riga non valida\n' > "$AK"; chmod 600 "$AK"
APPLY=0; MOCK_LOG=""
if key_usable "$ME"; then not_ok "key_usable: chiave non valida non conta come accesso"; else ok "key_usable: chiave non valida non conta come accesso"; fi
case "$MOCK_LOG" in *"nessuna chiave con formato valido"*) ok "key_usable: segnala la chiave non valida" ;; *) not_ok "key_usable: segnala la chiave non valida" ;; esac
# il guard usa key_usable e corregge i permessi in applicazione
check "step_ssh valuta gli utenti con key_usable" grep -q 'key_usable "\$u"' "$SCRIPT"
check "step_ssh valuta anche root con key_usable" grep -q 'key_usable root' "$SCRIPT"
check "key_usable corregge cartella a 700 (setgid tolto) e file a 600" grep -q 'run chmod 700 "\$h/.ssh"; run chmod g-s "\$h/.ssh"; run chmod 600 "\$h/.ssh/authorized_keys"' "$SCRIPT"
check "step_admin toglie il setgid da .ssh alla creazione" grep -q 'chmod 700 "\$h/.ssh" && chmod g-s "\$h/.ssh"' "$SCRIPT"
check "key_usable corregge il proprietario" grep -q 'run chown "\$u:"' "$SCRIPT"
check "il blocco password richiede una chiave valida e utilizzabile" grep -q 'nessun utente ha una chiave SSH valida e utilizzabile' "$SCRIPT"
# integrazione piano: con CHIAVE_SSH nel profilo la disattivazione della password e' prevista, senza blocco
cat > "$TMP/ssh.conf" <<EOF
UTENTE_ADMIN=utenteprova
CHIAVE_SSH="$PUB"
SSH_PASSWORD=no
EOF
bash "./$SCRIPT" --no-color -p "$TMP/ssh.conf" -o "$TMP/out3" > "$TMP/ssh.txt" 2>&1
if grep -q 'Server SSH non installato' "$TMP/ssh.txt"; then
    skip "piano: con chiave nel profilo prevede PasswordAuthentication -> no" "server SSH non installato in questo ambiente"
    skip "piano: con chiave nel profilo nessun blocco anti-chiusura" "server SSH non installato in questo ambiente"
else
    if grep -q 'PasswordAuthentication .* -> no' "$TMP/ssh.txt"; then ok "piano: con chiave nel profilo prevede PasswordAuthentication -> no"; else not_ok "piano: con chiave nel profilo prevede PasswordAuthentication -> no"; fi
    if grep -q 'Non disattivato: nessun utente ha una chiave SSH valida' "$TMP/ssh.txt"; then not_ok "piano: con chiave nel profilo nessun blocco anti-chiusura"; else ok "piano: con chiave nel profilo nessun blocco anti-chiusura"; fi
fi

echo "== Report HTML e regole firewall preesistenti =="
eval "$(extract html_esc)"
if [ "$(html_esc '<a href="x">&'\''</a>')" = '&lt;a href=&quot;x&quot;&gt;&amp;&#39;&lt;/a&gt;' ]; then ok "html_esc codifica < > & virgolette e apostrofo"; else not_ok "html_esc codifica < > & virgolette e apostrofo"; fi
check "piano ufw: elenca le regole preesistenti" grep -q 'Regole ufw preesistenti:' "$SCRIPT"
check "piano firewalld: elenca le regole preesistenti" grep -q 'Regole firewalld preesistenti nella zona' "$SCRIPT"
check ".gitignore copre la cartella di output" grep -qx 'server-setup/' .gitignore

echo "== Versione, licenza e note di release =="
ver="$(bash "./$SCRIPT" --version)"
if [ "$ver" = "1.0.2" ]; then ok "--version riporta 1.0.2"; else not_ok "--version riporta 1.0.2 (ottenuto: $ver)"; fi
check "VERSION nello script e' 1.0.2" grep -q '^VERSION="1.0.2"' "$SCRIPT"
check "LICENSE presente con testo MIT" grep -q 'MIT License' LICENSE
check "LICENSE: copyright 2026 vm technology" grep -q 'Copyright (c) 2026 vm technology' LICENSE
check "nessuna dicitura 'uso interno' nel repo" bash -c '! grep -ri "uso interno" --exclude-dir=.git --exclude=test_regressioni.sh .'
check "CHANGELOG presente con la sezione 1.0.2" grep -q '^## \[1.0.2\]' CHANGELOG.md
check "CHANGELOG 1.0.2: policy firewall" grep -q 'ufw default deny incoming' CHANGELOG.md
check "CHANGELOG 1.0.2: backup" grep -q 'Backup mancanti' CHANGELOG.md
check "CHANGELOG 1.0.2: guard SSH" grep -q 'Guard anti-blocco SSH rafforzato' CHANGELOG.md
check "README: sezione Requisiti" grep -q '^## Requisiti' README.md
check "README: sezione Versione con 1.0.2 e link al CHANGELOG" grep -q 'Versione attuale: \*\*1.0.2\*\*.*CHANGELOG' README.md
check "README: sezione Licenza MIT" grep -q '^## Licenza' README.md
check "README: il log viene creato solo con --applica" grep -q 'viene creato solo con `--applica`' README.md
check "README: --serve espone l'intera cartella di output" grep -q "pubblica via web l'intera cartella di output" README.md
check "README: --serve di default solo su localhost" grep -q 'solo su localhost (127.0.0.1' README.md

echo
echo "Risultato: $PASS superati, $FAIL falliti, $SKIP saltati"
[ "$FAIL" -eq 0 ]
