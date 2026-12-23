#!/usr/bin/env bash
# VM Server Setup - prepara un server Linux appena installato partendo da un profilo: utente amministratore,
# SSH, firewall, aggiornamenti automatici, fuso orario, pacchetti di base.
# Copyright (c) 2026 vm technology. Licenza MIT: vedi il file LICENSE. Senza --applica mostra solo il piano e non modifica nulla.
# Debian/Ubuntu, RHEL/Rocky/Alma/Fedora, openSUSE; Arch e Alpine con alcune voci non gestite. Richiede bash >= 4.
# Uscita: piano 0 = niente da fare, 1 = modifiche previste; applicazione 0 = ok, 1 = avvisi, 2 = errori; 3 = errore d'uso.

VERSION="1.0.2"; TOOL="VM Server Setup"; PREFIX="setup"
OUT_DIR=""; CLIENTE=""; TECNICO="${SUDO_USER:-${USER:-}}"; QUIET=0; JSON_ONLY=0; NO_COLOR=0
SERVE=0; SERVE_PORT=8080; SERVE_BIND="127.0.0.1"
PROFILE=""; APPLY=0; ASSUME_YES=0; OVERRIDES=()
FOOT="le modifiche vengono fatte solo con --applica; ogni comando eseguito e' nel file di log."

usage() {
cat <<'EOF'
VM Server Setup - prepara un server Linux partendo da un profilo.

Uso: sudo ./vm-server-setup.sh -p PROFILO [opzioni]

  -p, --profilo FILE   profilo da applicare (vedi cartella profili/)
      --applica        esegue le modifiche (senza questa opzione mostra solo il piano)
      --si             non chiede conferma prima di applicare
      --set CHIAVE=VAL sostituisce una voce del profilo, es. --set HOSTNAME=srv-web01 (ripetibile)
  -o, --out DIR        cartella di report e log (default: ./server-setup)
  -c, --cliente NOME   cliente o sede
  -t, --tecnico NOME   tecnico
      --json           stampa solo il JSON su stdout
  -q, --quiet          nessun output a schermo
      --no-color       output senza colori
      --serve [PORTA]  alla fine pubblica il report via web (default 8080, solo localhost)
      --bind INDIRIZZO indirizzo di ascolto per --serve
  -h, --help           questo aiuto
      --version        versione

Voci del profilo (tutte facoltative; una voce vuota o assente non viene toccata):
  HOSTNAME, TIMEZONE, AGGIORNA, PACCHETTI, UTENTE_ADMIN, CHIAVE_SSH, SUDO_SENZA_PASSWORD,
  SSH_ROOT (no|chiave|si), SSH_PASSWORD (no|si), FIREWALL, PORTE_APERTE, AGGIORNAMENTI_AUTO,
  FAIL2BAN, GUEST_AGENT, SINCRONIZZA_ORA

Lo script si puo' rilanciare quante volte si vuole: quello che e' gia' a posto non viene rifatto.
EOF
}
need() { [ $# -ge 2 ] || { echo "L'opzione $1 richiede un valore." >&2; exit 3; }; }
while [ $# -gt 0 ]; do
    case "$1" in
        -p|--profilo) need "$@"; PROFILE="$2"; shift 2 ;;
        --applica) APPLY=1; shift ;;
        --si) ASSUME_YES=1; shift ;;
        --set) need "$@"; OVERRIDES+=("$2"); shift 2 ;;
        -o|--out) need "$@"; OUT_DIR="$2"; shift 2 ;;
        -c|--cliente) need "$@"; CLIENTE="$2"; shift 2 ;;
        -t|--tecnico) need "$@"; TECNICO="$2"; shift 2 ;;
        --json) JSON_ONLY=1; QUIET=1; shift ;;
        -q|--quiet) QUIET=1; shift ;;
        --no-color) NO_COLOR=1; shift ;;
        --serve) SERVE=1; if [[ "${2:-}" =~ ^[0-9]+$ ]]; then SERVE_PORT="$2"; shift; fi; shift ;;
        --bind) need "$@"; SERVE_BIND="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --version) echo "$VERSION"; exit 0 ;;
        *) echo "Opzione sconosciuta: $1 (usa --help)" >&2; exit 3 ;;
    esac
done
[ -z "$OUT_DIR" ] && OUT_DIR="./server-setup"
[ -z "$PROFILE" ] && { echo "Indica un profilo con -p (es. -p profili/base.conf). Vedi --help." >&2; exit 3; }
[ -r "$PROFILE" ] || { echo "Profilo non leggibile: $PROFILE" >&2; exit 3; }
# --- parte comune vm technology (uguale in tutti gli strumenti Linux) -----------------------------
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then echo "Serve bash 4 o successivo." >&2; exit 3; fi
export LC_ALL=C LANG=C
IS_ROOT=0; [ "$(id -u)" -eq 0 ] && IS_ROOT=1
have() { command -v "$1" >/dev/null 2>&1; }
tmo() { local s="$1"; shift; if have timeout; then timeout "$s" "$@"; else "$@"; fi; }
if [ "$NO_COLOR" -eq 0 ] && [ -t 1 ]; then C_OK=$'\e[32m'; C_WARN=$'\e[33m'; C_CRIT=$'\e[31m'; C_INFO=$'\e[36m'; C_NA=$'\e[90m'; C_B=$'\e[1m'; C_0=$'\e[0m'
else C_OK=""; C_WARN=""; C_CRIT=""; C_INFO=""; C_NA=""; C_B=""; C_0=""; fi
say() { [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"; return 0; }

R_CAT=(); R_TIT=(); R_ST=(); R_MSG=(); R_DET=(); R_ACT=()
N_OK=0; N_WARN=0; N_CRIT=0; LAST_CAT=""
# add CATEGORIA TITOLO STATO MESSAGGIO [DETTAGLI] [AZIONE]   STATO = OK|WARN|CRIT|INFO|NA
add() {
    local cat="$1" tit="$2" st="$3" msg="$4" det="${5:-}" act="${6:-}"
    R_CAT+=("$cat"); R_TIT+=("$tit"); R_ST+=("$st"); R_MSG+=("$msg"); R_DET+=("$det"); R_ACT+=("$act")
    case "$st" in OK) N_OK=$((N_OK+1));; WARN) N_WARN=$((N_WARN+1));; CRIT) N_CRIT=$((N_CRIT+1));; esac
    [ "$QUIET" -eq 1 ] && return 0
    if [ "$cat" != "$LAST_CAT" ]; then printf '\n%s== %s ==%s\n' "$C_B" "$cat" "$C_0"; LAST_CAT="$cat"; fi
    local col lab
    case "$st" in OK) col="$C_OK"; lab=" OK ";; WARN) col="$C_WARN"; lab="WARN";; CRIT) col="$C_CRIT"; lab="CRIT";; INFO) col="$C_INFO"; lab="INFO";; *) col="$C_NA"; lab="N/D ";; esac
    printf '  %s[%s]%s %s: %s\n' "$col" "$lab" "$C_0" "$tit" "$msg"
    if [ -n "$det" ]; then
        local nl; nl="$(printf '%s\n' "$det" | wc -l)"
        printf '%s\n' "$det" | head -n 8 | sed 's/^/           /'
        [ "$nl" -gt 8 ] && printf '           ... altre %d righe nel report\n' "$((nl-8))"
    fi
    [ -n "$act" ] && printf '         %s-> %s%s\n' "$C_NA" "$act" "$C_0"
    return 0
}
human() { awk -v b="${1:-0}" 'BEGIN{ split("B KB MB GB TB PB",u," "); i=1; while (b>=1024 && i<6) { b/=1024; i++ } if (i==1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i] }'; }

OS_ID=""; OS_NAME=""; OS_LIKE=""
if [ -r /etc/os-release ]; then
    OS_ID="$(. /etc/os-release 2>/dev/null; echo "${ID:-}")"
    OS_NAME="$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-${NAME:-}}")"
    OS_LIKE="$(. /etc/os-release 2>/dev/null; echo "${ID_LIKE:-}")"
fi
PKG=""
if have apt-get; then PKG="apt"; elif have dnf; then PKG="dnf"; elif have yum; then PKG="yum"; elif have zypper; then PKG="zypper"; elif have pacman; then PKG="pacman"; elif have apk; then PKG="apk"; fi
HAS_SYSTEMD=0; [ -d /run/systemd/system ] && have systemctl && HAS_SYSTEMD=1
HOST="$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || echo sconosciuto)"; HOST="${HOST%%.*}"
START_TS="$(date +%s)"; START_ISO="$(date '+%Y-%m-%d %H:%M:%S')"; STAMP="$(date '+%Y%m%d-%H%M%S')"

json_esc() { local s="$1"; s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\r'/}"; s="${s//$'\t'/\\t}"; printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037'; }
html_esc() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&#39;/g"; }

make_json() {
    local i
    printf '{\n  "strumento": "%s",\n  "versione": "%s",\n  "computer": "%s",\n  "distribuzione": "%s",\n  "inizio": "%s",\n  "durata_secondi": %d,\n  "cliente": "%s",\n  "tecnico": "%s",\n  "semaforo": "%s",\n  "critici": %d,\n  "avvisi": %d,\n  "ok": %d,\n' \
        "$TOOL" "$VERSION" "$(json_esc "$HOST")" "$(json_esc "$OS_NAME")" "$START_ISO" "$DUR" "$(json_esc "$CLIENTE")" "$(json_esc "$TECNICO")" "$SEM" "$N_CRIT" "$N_WARN" "$N_OK"
    declare -F extra_json >/dev/null && extra_json
    printf '  "risultati": [\n'
    for i in "${!R_CAT[@]}"; do
        printf '    {"categoria": "%s", "titolo": "%s", "stato": "%s", "messaggio": "%s", "dettagli": "%s", "azione": "%s"}%s\n' \
            "$(json_esc "${R_CAT[$i]}")" "$(json_esc "${R_TIT[$i]}")" "${R_ST[$i]}" "$(json_esc "${R_MSG[$i]}")" "$(json_esc "${R_DET[$i]}")" "$(json_esc "${R_ACT[$i]}")" "$([ "$i" -lt $(( ${#R_CAT[@]} - 1 )) ] && echo ,)"
    done
    printf '  ]\n}\n'
}

make_html() {
    local semcol i j cat st col lab seen=" "
    case "$SEM" in VERDE) semcol="#2ecc71";; GIALLO) semcol="#f1c40f";; *) semcol="#e74c3c";; esac
    cat <<EOF
<!DOCTYPE html><html lang="it"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$TOOL - $(html_esc "$HOST")</title><style>
body{font-family:Segoe UI,Ubuntu,Helvetica,Arial,sans-serif;margin:0;background:#f4f6fa;color:#1b2740}
.hdr{background:#0a1428;color:#e6f1ff;padding:18px 28px}.hdr h1{margin:0;font-size:20px;color:#38d6ff}.hdr small{color:#8fa3c7}
.wrap{max-width:1100px;margin:20px auto;padding:0 16px}
.sem{display:flex;flex-wrap:wrap;gap:14px;align-items:center;background:#fff;border-radius:10px;padding:16px 20px;box-shadow:0 1px 4px rgba(0,0,0,.08);margin-bottom:18px}
.dot{width:46px;height:46px;border-radius:50%;background:$semcol}
.kpi{display:flex;gap:10px;margin-left:auto}.kpi div{background:#f4f6fa;border-radius:8px;padding:8px 14px;text-align:center;font-size:12px;color:#5a6a8a}.kpi b{display:block;font-size:20px;color:#1b2740}
h2{font-size:15px;margin:22px 0 8px;color:#0a1428;border-bottom:2px solid #dfe6f2;padding-bottom:4px}
.row{background:#fff;border-radius:8px;padding:10px 14px;margin-bottom:6px;display:grid;grid-template-columns:110px 1fr;gap:10px;box-shadow:0 1px 3px rgba(0,0,0,.06)}
.badge{display:inline-block;padding:3px 10px;border-radius:12px;font-size:11px;font-weight:600;color:#0a1428}
.t{font-weight:600}.m{color:#3b4a66;font-size:13px}.d{color:#6b7a95;font-size:12px;margin-top:4px;white-space:pre-wrap;font-family:Consolas,Menlo,monospace}.a{color:#b03a2e;font-size:12px;margin-top:4px}
table{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.06);font-size:13px}
th{background:#0a1428;color:#e6f1ff;text-align:left;padding:8px 10px;font-weight:600}td{padding:7px 10px;border-top:1px solid #edf1f7;vertical-align:top}
td.mono{font-family:Consolas,Menlo,monospace;font-size:12px}tr.new td{background:#eafaf1}tr.chg td{background:#fef9e7}.tblwrap{overflow-x:auto}
.foot{color:#8fa3c7;font-size:11px;text-align:center;margin:26px 0}@media print{.row{break-inside:avoid}body{background:#fff}}
</style></head><body>
<div class="hdr"><h1>$TOOL</h1><small>$(html_esc "$HOST") - $(html_esc "$OS_NAME") - $START_ISO - durata ${DUR} s$([ -n "$CLIENTE" ] && printf ' - Cliente: %s' "$(html_esc "$CLIENTE")")$([ -n "$TECNICO" ] && printf ' - Tecnico: %s' "$(html_esc "$TECNICO")")</small></div>
<div class="wrap"><div class="sem"><div class="dot"></div><div><div style="font-size:18px;font-weight:700">Stato generale: $SEM</div><div class="m">$(html_esc "$SEM_TXT")</div></div>
<div class="kpi"><div><b style="color:#e74c3c">$N_CRIT</b>critici</div><div><b style="color:#d4ac0d">$N_WARN</b>avvisi</div><div><b style="color:#27ae60">$N_OK</b>ok</div></div></div>
EOF
    declare -F extra_html >/dev/null && extra_html
    for i in "${!R_CAT[@]}"; do
        cat="${R_CAT[$i]}"
        case "$seen" in *"|$cat|"*) continue ;; esac
        seen="$seen|$cat|"
        printf '<h2>%s</h2>\n' "$(html_esc "$cat")"
        for st in CRIT WARN OK INFO NA; do
            for j in "${!R_CAT[@]}"; do
                [ "${R_CAT[$j]}" = "$cat" ] && [ "${R_ST[$j]}" = "$st" ] || continue
                case "$st" in OK) col="#2ecc71"; lab="OK";; WARN) col="#f1c40f"; lab="Attenzione";; CRIT) col="#e74c3c"; lab="Critico";; INFO) col="#38d6ff"; lab="Info";; *) col="#8fa3c7"; lab="N/D";; esac
                printf '<div class="row"><div><span class="badge" style="background:%s">%s</span></div><div><div class="t">%s</div><div class="m">%s</div>' "$col" "$lab" "$(html_esc "${R_TIT[$j]}")" "$(html_esc "${R_MSG[$j]}")"
                [ -n "${R_DET[$j]}" ] && printf '<div class="d">%s</div>' "$(html_esc "${R_DET[$j]}")"
                [ -n "${R_ACT[$j]}" ] && printf '<div class="a">&#9654; %s</div>' "$(html_esc "${R_ACT[$j]}")"
                printf '</div></div>\n'
            done
        done
    done
    printf '<div class="foot">%s v%s - vm technology - %s</div></div></body></html>\n' "$TOOL" "$VERSION" "$(html_esc "$FOOT")"
}

# finish: calcola il semaforo, scrive i report, pubblica via web se richiesto ed esce
finish() {
    DUR=$(( $(date +%s) - START_TS ))
    SEM="VERDE"; [ "$N_WARN" -gt 0 ] && SEM="GIALLO"; [ "$N_CRIT" -gt 0 ] && SEM="ROSSO"
    case "$SEM" in VERDE) SEM_TXT="$TXT_VERDE";; GIALLO) SEM_TXT="$TXT_GIALLO";; *) SEM_TXT="$TXT_ROSSO";; esac
    local code=0 sc; [ "$SEM" = "GIALLO" ] && code=1; [ "$SEM" = "ROSSO" ] && code=2
    [ "${EXIT_MIN:-0}" -gt "$code" ] && code="$EXIT_MIN"
    if [ "$JSON_ONLY" -eq 1 ]; then make_json; exit "$code"; fi
    mkdir -p "$OUT_DIR" 2>/dev/null || { echo "Impossibile creare la cartella $OUT_DIR" >&2; exit 3; }
    local base="$OUT_DIR/${PREFIX}_${HOST}_${STAMP}"
    make_json > "$base.json" && make_html > "$base.html" || { echo "Errore nella scrittura del report in $OUT_DIR" >&2; exit 3; }
    cp -f "$base.html" "$OUT_DIR/index.html" 2>/dev/null
    if [ "$QUIET" -eq 0 ]; then
        case "$SEM" in VERDE) sc="$C_OK";; GIALLO) sc="$C_WARN";; *) sc="$C_CRIT";; esac
        printf '\n%sStato generale: %s%s%s - %d critici, %d avvisi, %d ok (%d s)\n' "$C_B" "$sc" "$SEM" "$C_0" "$N_CRIT" "$N_WARN" "$N_OK" "$DUR"
        printf 'Report: %s\n        %s\n' "$base.html" "$base.json"
    fi
    if [ "$SERVE" -eq 1 ]; then
        local py=""; have python3 && py=python3; [ -z "$py" ] && have python && py=python
        if [ -z "$py" ]; then echo "Per --serve serve python3 (non trovato). Il report resta in $OUT_DIR." >&2; exit "$code"; fi
        echo; echo "Report disponibile su http://${SERVE_BIND}:${SERVE_PORT}/  (Ctrl+C per terminare)"
        [ "$SERVE_BIND" != "127.0.0.1" ] && echo "ATTENZIONE: il report e' visibile a chiunque raggiunga questo indirizzo."
        cd "$OUT_DIR" && exec "$py" -m http.server "$SERVE_PORT" --bind "$SERVE_BIND"
    fi
    exit "$code"
}
# --- fine parte comune ---------------------------------------------------------------------------

# --- lettura del profilo (CHIAVE=VALORE; il file non viene eseguito) ---------------------------
KEYS=" HOSTNAME TIMEZONE AGGIORNA PACCHETTI UTENTE_ADMIN CHIAVE_SSH SUDO_SENZA_PASSWORD SSH_ROOT SSH_PASSWORD FIREWALL PORTE_APERTE AGGIORNAMENTI_AUTO FAIL2BAN GUEST_AGENT SINCRONIZZA_ORA "
declare -A CFG
set_cfg() {
    local line="$1" src="$2" k v
    k="${line%%=*}"; v="${line#*=}"
    k="${k//[[:space:]]/}"; v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
    case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
    case "$KEYS" in *" $k "*) CFG[$k]="$v" ;; *) echo "Voce sconosciuta in $src: $k" >&2; exit 3 ;; esac
}
while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*|[[:space:]]*'#'*) continue ;; esac
    [[ "$line" == *=* ]] || { [[ "$line" =~ ^[[:space:]]*$ ]] && continue; echo "Riga non valida nel profilo: $line" >&2; exit 3; }
    set_cfg "$line" "$PROFILE"
done < "$PROFILE"
for o in "${OVERRIDES[@]}"; do [[ "$o" == *=* ]] || { echo "--set vuole CHIAVE=VALORE: $o" >&2; exit 3; }; set_cfg "$o" "--set"; done
cfg() { printf '%s' "${CFG[$1]:-}"; }
yes_() { case "$(cfg "$1" | tr 'A-Z' 'a-z')" in si|yes|1|true|on) return 0 ;; *) return 1 ;; esac; }
no_()  { case "$(cfg "$1" | tr 'A-Z' 'a-z')" in no|0|false|off) return 0 ;; *) return 1 ;; esac; }

# --- controlli sui valori ----------------------------------------------------------------------
v="$(cfg HOSTNAME)"; [ -n "$v" ] && ! [[ "$v" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] && { echo "HOSTNAME non valido: $v" >&2; exit 3; }
v="$(cfg UTENTE_ADMIN)"; [ -n "$v" ] && ! [[ "$v" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && { echo "UTENTE_ADMIN non valido: $v" >&2; exit 3; }
[ "$(cfg UTENTE_ADMIN)" = "root" ] && { echo "UTENTE_ADMIN non puo' essere root." >&2; exit 3; }
v="$(cfg TIMEZONE)"; [ -n "$v" ] && ! [[ "$v" =~ ^[A-Za-z0-9_+/-]+$ ]] && { echo "TIMEZONE non valido: $v" >&2; exit 3; }
v="$(cfg SSH_ROOT)"; case "$v" in ''|no|chiave|si) ;; *) echo "SSH_ROOT deve essere no, chiave o si (trovato: $v)" >&2; exit 3 ;; esac
v="$(cfg SSH_PASSWORD)"; case "$v" in ''|no|si) ;; *) echo "SSH_PASSWORD deve essere no o si (trovato: $v)" >&2; exit 3 ;; esac
v="$(cfg PACCHETTI)"; [ -n "$v" ] && ! [[ "$v" =~ ^[A-Za-z0-9.+_\ -]+$ ]] && { echo "PACCHETTI contiene caratteri non ammessi." >&2; exit 3; }
PORTS_OPEN=()
for p in $(cfg PORTE_APERTE); do
    [[ "$p" =~ ^[0-9]{1,5}(/(tcp|udp))?$ ]] || { echo "PORTE_APERTE: valore non valido '$p' (es. 80/tcp 443/tcp 51820/udp)" >&2; exit 3; }
    [[ "$p" == */* ]] || p="$p/tcp"; PORTS_OPEN+=("$p")
done
SSH_KEY=""
v="$(cfg CHIAVE_SSH)"
if [ -n "$v" ]; then
    if [ -r "$v" ]; then SSH_KEY="$(grep -m1 -E '^(ssh-|ecdsa-|sk-)' "$v")"; else SSH_KEY="$v"; fi
    [[ "$SSH_KEY" =~ ^(ssh-(rsa|ed25519|dss)|ecdsa-sha2-[a-z0-9-]+|sk-[a-z0-9@.-]+)\ [A-Za-z0-9+/=]+ ]] || { echo "CHIAVE_SSH non e' una chiave pubblica valida (ne' un file che la contiene)." >&2; exit 3; }
fi
if [ "$APPLY" -eq 1 ] && [ "$IS_ROOT" -eq 0 ]; then echo "Per applicare le modifiche serve root (sudo)." >&2; exit 3; fi
[ -z "$PKG" ] && { echo "Gestore di pacchetti non riconosciuto: distribuzione non supportata." >&2; exit 3; }

IN_CONTAINER=0
if [ -f /.dockerenv ] || [ -f /run/.containerenv ] || grep -qaE '(docker|lxc|kubepods|containerd)' /proc/1/cgroup 2>/dev/null; then IN_CONTAINER=1; fi
ADMIN="$(cfg UTENTE_ADMIN)"; N_TODO=0; LOG=""
if [ "$APPLY" -eq 1 ]; then
    mkdir -p "$OUT_DIR" 2>/dev/null || { echo "Impossibile creare la cartella $OUT_DIR" >&2; exit 3; }
    LOG="$OUT_DIR/setup_${HOST}_${STAMP}.log"; : > "$LOG" || { echo "Impossibile scrivere il log $LOG" >&2; exit 3; }
    if [ "$ASSUME_YES" -eq 0 ]; then
        [ -t 0 ] || { echo "Per applicare senza terminale interattivo aggiungere --si." >&2; exit 3; }
        printf 'Applico il profilo %s a %s (%s). Procedo? [s/N] ' "$PROFILE" "$HOST" "$OS_NAME"; read -r ans
        case "$ans" in s|S|si|SI|y|Y) ;; *) echo "Annullato."; exit 0 ;; esac
    fi
fi
say "${C_B}$TOOL $VERSION${C_0} - profilo $PROFILE - $([ $APPLY -eq 1 ] && echo "APPLICAZIONE" || echo "solo piano (nessuna modifica)")"

# --- strumenti ---------------------------------------------------------------------------------
run() { { printf '\n$ %s\n' "$*"; "$@"; local rc=$?; printf '[uscita %d]\n' "$rc"; return $rc; } >>"$LOG" 2>&1; }
logtail() { tail -n 6 "$LOG" 2>/dev/null | grep -v '^\[uscita' ; }
todo() { N_TODO=$((N_TODO+1)); add "$1" "$2" INFO "Da fare: $3" "${4:-}"; }
pkg_installed() { case "$PKG" in apt) dpkg -s "$1" 2>/dev/null | grep -q '^Status:.* installed' ;; dnf|yum|zypper) rpm -q "$1" >/dev/null 2>&1 ;; pacman) pacman -Qi "$1" >/dev/null 2>&1 ;; apk) apk info -e "$1" >/dev/null 2>&1 ;; esac; }
PKG_REFRESHED=0
pkg_refresh() {
    [ "$PKG_REFRESHED" -eq 1 ] && return 0; PKG_REFRESHED=1
    case "$PKG" in apt) run apt-get update ;; pacman) run pacman -Sy --noconfirm ;; apk) run apk update ;; zypper) run zypper -n refresh ;; *) return 0 ;; esac
}
pkg_install() {
    pkg_refresh
    case "$PKG" in
        apt) DEBIAN_FRONTEND=noninteractive run apt-get install -y -o Dpkg::Options::=--force-confold "$@" ;;
        dnf) run dnf -y install "$@" ;; yum) run yum -y install "$@" ;;
        zypper) run zypper -n install "$@" ;; pacman) run pacman -S --noconfirm --needed "$@" ;; apk) run apk add "$@" ;;
    esac
}
pkg_upgrade() {
    pkg_refresh
    case "$PKG" in
        apt) DEBIAN_FRONTEND=noninteractive run apt-get -y -o Dpkg::Options::=--force-confold upgrade ;;
        dnf) run dnf -y upgrade ;; yum) run yum -y update ;;
        zypper) run zypper -n update ;; pacman) run pacman -Syu --noconfirm ;; apk) run apk upgrade ;;
    esac
}
# svc_enable NOME...: abilita e avvia il primo servizio esistente. 0 ok, 1 errore, 2 nessun gestore di servizi attivo
svc_enable() {
    local s
    if [ "$HAS_SYSTEMD" -eq 1 ]; then
        for s in "$@"; do if systemctl list-unit-files "$s.service" "$s" 2>/dev/null | grep -q "^$s"; then run systemctl enable --now "$s"; return $?; fi; done
        return 1
    elif have rc-update && [ -d /run/openrc ]; then
        for s in "$@"; do if [ -e "/etc/init.d/$s" ]; then run rc-update add "$s" default; run rc-service "$s" start; return $?; fi; done
        return 1
    fi
    return 2
}
svc_msg() { case "$1" in 0) echo "attivo" ;; 2) echo "installato; servizi non gestibili in questo ambiente (nessun systemd/OpenRC attivo): si avviera' al prossimo avvio o va avviato a mano" ;; *) echo "installato ma avvio non riuscito" ;; esac; }
is_rhel_like() { case " $OS_ID $OS_LIKE " in *" rhel "*|*" centos "*|*" rocky "*|*" almalinux "*) return 0 ;; esac; return 1; }
home_of() { getent passwd "$1" 2>/dev/null | cut -d: -f6; }
# valid_key_line RIGA: vero se la riga contiene una chiave pubblica con formato valido
# (tipo di chiave seguito da base64; eventuali opzioni di authorized_keys prima del tipo sono ammesse)
valid_key_line() {
    local re='(^|[[:space:]])(ssh-(rsa|ed25519|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com|(ssh-(rsa|ed25519)|ecdsa-sha2-nistp(256|384|521))-cert-v01@openssh\.com)[[:space:]]+[A-Za-z0-9+/]{40,}={0,3}([[:space:]]|$)'
    [[ "$1" =~ $re ]]
}
# authorized_keys_valid FILE: vero se il file contiene almeno una riga con una chiave valida
authorized_keys_valid() {
    local f="$1" line
    [ -r "$f" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        valid_key_line "$line" && return 0
    done < "$f"
    return 1
}
# key_file_problems FILE CARTELLA UTENTE: stampa i problemi di permessi/proprieta' (uno per riga, vuoto se a posto)
key_file_problems() {
    local f="$1" d="$2" u="$3" pm ow
    pm="$(stat -c %a "$d" 2>/dev/null)"; ow="$(stat -c %U "$d" 2>/dev/null)"
    [ -n "$pm" ] && [ "$pm" != "700" ] && printf 'permessi di %s: %s (attesi 700)\n' "$d" "$pm"
    [ -n "$ow" ] && [ "$ow" != "$u" ] && printf 'proprietario di %s: %s (atteso %s)\n' "$d" "$ow" "$u"
    pm="$(stat -c %a "$f" 2>/dev/null)"; ow="$(stat -c %U "$f" 2>/dev/null)"
    [ -n "$pm" ] && [ "$pm" != "600" ] && printf 'permessi di %s: %s (attesi 600)\n' "$f" "$pm"
    [ -n "$ow" ] && [ "$ow" != "$u" ] && printf 'proprietario di %s: %s (atteso %s)\n' "$f" "$ow" "$u"
    return 0
}
# key_check UTENTE: imposta K_VALID (1 se authorized_keys contiene una chiave valida), K_EXISTS (1 se il file
# esiste, anche senza chiavi valide) e K_PROBLEMS (problemi di permessi/proprieta', vuoto se a posto)
K_VALID=0; K_EXISTS=0; K_PROBLEMS=""
key_check() {
    local h f
    K_VALID=0; K_EXISTS=0; K_PROBLEMS=""
    h="$(home_of "$1")"; [ -n "$h" ] || return 1
    f="$h/.ssh/authorized_keys"
    [ -e "$f" ] || return 1
    K_EXISTS=1
    authorized_keys_valid "$f" || return 1
    K_VALID=1
    K_PROBLEMS="$(key_file_problems "$f" "$h/.ssh" "$1")"
    return 0
}
# has_key UTENTE: vero solo se l'utente puo' davvero entrare con una chiave (chiave valida, permessi e proprieta' a posto)
has_key() {
    key_check "$1" && [ -z "$K_PROBLEMS" ]
}
# key_usable UTENTE: vero se UTENTE potra' entrare con una chiave dopo questa esecuzione.
# Chiave valida ma permessi/proprieta' errati: nel piano li segnala come da correggere, in applicazione li
# corregge (700/600 e proprietario, in modo idempotente). File presente senza chiavi valide: lo segnala.
key_usable() {
    local u="$1" h
    key_check "$u"
    if [ "$K_VALID" -eq 0 ]; then
        [ "$K_EXISTS" -eq 1 ] && add "SSH" "Chiave SSH di $u" WARN "authorized_keys esiste ma non contiene nessuna chiave con formato valido: non conta come accesso con chiave" "" "Caricare una chiave pubblica valida (ssh-ed25519, ssh-rsa o ecdsa-... seguita da base64)"
        return 1
    fi
    [ -z "$K_PROBLEMS" ] && return 0
    if [ "$APPLY" -eq 0 ]; then
        N_TODO=$((N_TODO+1))
        add "SSH" "Chiave SSH di $u" WARN "Chiave valida ma permessi/proprieta' da correggere: verranno impostati cartella .ssh 700, authorized_keys 600, proprietario $u" "$K_PROBLEMS"
        return 0
    fi
    h="$(home_of "$u")"
    # chmod 700 su una cartella conserva il bit setgid ereditato da una home setgid (Alpine: home 2755,
    # .ssh 2700): va tolto esplicitamente, altrimenti resta 2700 e la chiave risulta non correggibile
    run chmod 700 "$h/.ssh"; run chmod g-s "$h/.ssh"; run chmod 600 "$h/.ssh/authorized_keys"; run chown "$u:" "$h/.ssh" "$h/.ssh/authorized_keys"
    have restorecon && restorecon -R "$h/.ssh" >/dev/null 2>&1
    key_check "$u"
    if [ "$K_VALID" -eq 1 ] && [ -z "$K_PROBLEMS" ]; then add "SSH" "Chiave SSH di $u" OK "Permessi e proprieta' corretti (cartella .ssh 700, authorized_keys 600, proprietario $u)"; return 0; fi
    add "SSH" "Chiave SSH di $u" WARN "Permessi/proprieta' non correggibili: sshd potrebbe rifiutare la chiave" "$K_PROBLEMS"
    return 1
}
# ufw_policy_deny: legge l'output di "ufw status verbose" da stdin; vero se la policy in ingresso e' deny
ufw_policy_deny() {
    grep -qiE '^Default:[[:space:]]*deny[[:space:]]*\(incoming\)'
}
# backup_file FILE: copia con timestamp (FILE.vmsetup-<data-ora>, come per sshd_config) da fare prima di
# modificare FILE; stampa il percorso della copia (vuoto se FILE non esiste); codice 1 se la copia non riesce
backup_file() {
    local f="$1" bak
    [ -e "$f" ] || return 0
    bak="$f.vmsetup-$STAMP"
    [ -e "$bak" ] && bak="$bak-$$"
    cp -p "$f" "$bak" || return 1
    printf '%s' "$bak"
}
sshd_bin() { command -v sshd 2>/dev/null || { [ -x /usr/sbin/sshd ] && echo /usr/sbin/sshd; }; }
sshd_eff() { local b; b="$(sshd_bin)"; [ -n "$b" ] && [ "$IS_ROOT" -eq 1 ] && "$b" -T 2>/dev/null | awk -v k="$1" 'tolower($1)==k {print tolower($2); exit}'; }

# --- passi -------------------------------------------------------------------------------------
step_hostname() {
    local want; want="$(cfg HOSTNAME)"; [ -z "$want" ] && return
    if [ "$HOST" = "$want" ]; then add "Sistema" "Nome host" OK "Gia' impostato: $want"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Sistema" "Nome host" "$HOST -> $want (prima, backup con timestamp di /etc/hosts)"; return; fi
    local ok=1
    if [ "$HAS_SYSTEMD" -eq 1 ] && have hostnamectl; then run hostnamectl set-hostname "$want" || ok=0
    else { echo "$want" > /etc/hostname && run hostname "$want"; } || ok=0; fi
    if [ "$ok" -eq 1 ]; then
        local hosts_bak="" hosts_warn=""
        if grep -q '^127\.0\.1\.1[[:space:]]' /etc/hosts 2>/dev/null; then
            hosts_bak="$(backup_file /etc/hosts)" || hosts_warn="backup di /etc/hosts non riuscito: riga 127.0.1.1 non aggiornata"
            [ -z "$hosts_warn" ] && run sed -i "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1\t$want/" /etc/hosts
        fi
        if [ -n "$hosts_warn" ]; then add "Sistema" "Nome host" WARN "Impostato: $want (era $HOST), ma $hosts_warn" "" "Aggiornare a mano la riga 127.0.1.1 in /etc/hosts"
        else add "Sistema" "Nome host" OK "Impostato: $want (era $HOST)" "$([ -n "$hosts_bak" ] && printf 'Backup di /etc/hosts: %s' "$hosts_bak")"; fi
    else add "Sistema" "Nome host" CRIT "Impostazione non riuscita" "$(logtail)"; fi
}
step_timezone() {
    local want cur; want="$(cfg TIMEZONE)"; [ -z "$want" ] && return
    cur="$(readlink /etc/localtime 2>/dev/null | sed 's|.*zoneinfo/||')"; [ -z "$cur" ] && [ -r /etc/timezone ] && cur="$(cat /etc/timezone)"
    if [ "$cur" = "$want" ]; then add "Sistema" "Fuso orario" OK "Gia' impostato: $want"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Sistema" "Fuso orario" "${cur:-non impostato} -> $want"; return; fi
    [ -e "/usr/share/zoneinfo/$want" ] || pkg_install tzdata
    if [ ! -e "/usr/share/zoneinfo/$want" ]; then add "Sistema" "Fuso orario" CRIT "Fuso orario sconosciuto: $want" "" "Controllare il nome, es. Europe/Rome"; return; fi
    if { [ "$HAS_SYSTEMD" -eq 1 ] && have timedatectl && run timedatectl set-timezone "$want"; } || run ln -sf "/usr/share/zoneinfo/$want" /etc/localtime; then
        [ -e /etc/timezone ] && echo "$want" > /etc/timezone
        add "Sistema" "Fuso orario" OK "Impostato: $want"
    else add "Sistema" "Fuso orario" CRIT "Impostazione non riuscita" "$(logtail)"; fi
}
step_ntp() {
    yes_ SINCRONIZZA_ORA || return
    if have timedatectl && timedatectl show -p NTP --value 2>/dev/null | grep -q yes; then add "Sistema" "Sincronizzazione orario" OK "Gia' attiva"; return; fi
    if pgrep -x chronyd >/dev/null 2>&1 || pgrep -x ntpd >/dev/null 2>&1; then add "Sistema" "Sincronizzazione orario" OK "Gia' attiva ($(pgrep -x chronyd >/dev/null 2>&1 && echo chrony || echo ntpd))"; return; fi
    if [ "$HAS_SYSTEMD" -eq 0 ] && { pkg_installed chrony || pkg_installed ntp; }; then add "Sistema" "Sincronizzazione orario" OK "Servizio installato (non in esecuzione in questo ambiente)"; return; fi
    if [ "$IN_CONTAINER" -eq 1 ]; then add "Sistema" "Sincronizzazione orario" NA "In un container l'orario e' quello dell'host"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Sistema" "Sincronizzazione orario" "attivare la sincronizzazione (systemd-timesyncd o chrony)"; return; fi
    if [ "$HAS_SYSTEMD" -eq 1 ] && run timedatectl set-ntp true; then add "Sistema" "Sincronizzazione orario" OK "Attivata"; return; fi
    pkg_install chrony; svc_enable chronyd chrony; local rc=$?
    if [ "$rc" -eq 0 ]; then add "Sistema" "Sincronizzazione orario" OK "chrony installato e attivo"; else add "Sistema" "Sincronizzazione orario" WARN "chrony: $(svc_msg $rc)" "$(logtail)"; fi
}
step_update() {
    yes_ AGGIORNA || return
    if [ "$APPLY" -eq 0 ]; then todo "Pacchetti" "Aggiornamento del sistema" "installare tutti gli aggiornamenti disponibili"; return; fi
    say "  ... aggiornamento del sistema in corso (puo' richiedere qualche minuto)"
    if pkg_upgrade; then
        local rb=""; [ -f /var/run/reboot-required ] && rb=" - riavvio richiesto"
        add "Pacchetti" "Aggiornamento del sistema" OK "Sistema aggiornato$rb"
    else add "Pacchetti" "Aggiornamento del sistema" CRIT "Aggiornamento non riuscito" "$(logtail)" "Vedere il log"; fi
}
step_packages() {
    local list miss="" fail="" p; list="$(cfg PACCHETTI)"; [ -z "$list" ] && return
    for p in $list; do pkg_installed "$p" || miss="$miss $p"; done
    miss="${miss# }"
    if [ -z "$miss" ]; then add "Pacchetti" "Pacchetti di base" OK "Gia' installati: $list"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Pacchetti" "Pacchetti di base" "installare $miss"; return; fi
    for p in $miss; do pkg_install "$p" || fail="$fail $p"; done
    if [ -z "$fail" ]; then add "Pacchetti" "Pacchetti di base" OK "Installati: $miss"
    else add "Pacchetti" "Pacchetti di base" WARN "Non installati:$fail" "" "Il nome del pacchetto puo' essere diverso su questa distribuzione"; fi
}
step_admin() {
    [ -z "$ADMIN" ] && return
    local grp="wheel" shell="/bin/sh" h nopass=0 sf="/etc/sudoers.d/90-vm-server-setup" want_rule
    getent group sudo >/dev/null 2>&1 && grp="sudo"; [ "$PKG" = "apt" ] && grp="sudo"
    [ -x /bin/bash ] && shell="/bin/bash"; yes_ SUDO_SENZA_PASSWORD && nopass=1
    if [ "$nopass" -eq 1 ]; then want_rule="$ADMIN ALL=(ALL:ALL) NOPASSWD: ALL"; else want_rule="$ADMIN ALL=(ALL:ALL) ALL"; fi
    # utente
    if getent passwd "$ADMIN" >/dev/null 2>&1; then add "Utente amministratore" "Utente $ADMIN" OK "Esiste gia'"
    elif [ "$APPLY" -eq 0 ]; then todo "Utente amministratore" "Utente $ADMIN" "creare l'utente e aggiungerlo al gruppo $grp"
    else
        if have useradd; then run useradd -m -s "$shell" "$ADMIN"; else run adduser -D -s "$shell" "$ADMIN" && { echo "$ADMIN:*" | chpasswd -e >>"$LOG" 2>&1; }; fi
        if getent passwd "$ADMIN" >/dev/null 2>&1; then add "Utente amministratore" "Utente $ADMIN" OK "Creato"
        else add "Utente amministratore" "Utente $ADMIN" CRIT "Creazione non riuscita" "$(logtail)"; return; fi
    fi
    # sudo
    local sudo_ok=0
    if have sudo && [ "$IS_ROOT" -eq 1 ] && [ -r "$sf" ] && grep -qxF "$want_rule" "$sf" && id -nG "$ADMIN" 2>/dev/null | tr ' ' '\n' | grep -qx "$grp"; then sudo_ok=1; fi
    if [ "$sudo_ok" -eq 1 ]; then add "Utente amministratore" "Permessi sudo" OK "Gia' configurati$([ $nopass -eq 1 ] && echo ' (senza password)')"
    elif [ "$APPLY" -eq 0 ]; then todo "Utente amministratore" "Permessi sudo" "sudo per $ADMIN$([ $nopass -eq 1 ] && echo ' senza password')"
    else
        have sudo || pkg_install sudo
        getent group "$grp" >/dev/null 2>&1 || { if have groupadd; then run groupadd "$grp"; else run addgroup "$grp"; fi; }
        if have usermod; then run usermod -aG "$grp" "$ADMIN"; else run addgroup "$ADMIN" "$grp"; fi
        mkdir -p /etc/sudoers.d; printf '%s\n' "$want_rule" > "$sf.tmp"; chmod 440 "$sf.tmp"
        if have visudo && ! run visudo -cf "$sf.tmp"; then rm -f "$sf.tmp"; add "Utente amministratore" "Permessi sudo" CRIT "Regola sudo non valida, non applicata" "$(logtail)"
        elif ! have sudo; then rm -f "$sf.tmp"; add "Utente amministratore" "Permessi sudo" CRIT "sudo non installabile" "$(logtail)"
        else mv -f "$sf.tmp" "$sf"; add "Utente amministratore" "Permessi sudo" OK "Configurati$([ $nopass -eq 1 ] && echo ' (senza password)')"
            if [ "$nopass" -eq 0 ] && passwd -S "$ADMIN" 2>/dev/null | awk 'BEGIN{r=1} {r=!($2 ~ /^(L|LK|NP)$/)} END{exit r}'; then
                if [ -t 0 ] && [ "$ASSUME_YES" -eq 0 ]; then echo "Imposta la password di $ADMIN (serve per sudo):"; passwd "$ADMIN" || add "Utente amministratore" "Password" WARN "Password non impostata" "" "Eseguire: passwd $ADMIN"
                else add "Utente amministratore" "Password" WARN "$ADMIN non ha una password: sudo la chiedera'" "" "Eseguire: passwd $ADMIN (oppure SUDO_SENZA_PASSWORD=si nel profilo)"; fi
            fi
        fi
    fi
    # chiave SSH
    [ -z "$SSH_KEY" ] && return
    h="$(home_of "$ADMIN")"
    if [ -n "$h" ] && [ "$IS_ROOT" -eq 1 ] && grep -qF "$(printf '%s' "$SSH_KEY" | awk '{print $2}')" "$h/.ssh/authorized_keys" 2>/dev/null; then add "Utente amministratore" "Chiave SSH" OK "Gia' presente per $ADMIN"
    elif [ "$APPLY" -eq 0 ]; then todo "Utente amministratore" "Chiave SSH" "aggiungere la chiave pubblica a $ADMIN"
    elif [ -z "$h" ]; then add "Utente amministratore" "Chiave SSH" CRIT "Cartella home di $ADMIN non trovata"
    else
        if mkdir -p "$h/.ssh" && printf '%s\n' "$SSH_KEY" >> "$h/.ssh/authorized_keys" && chmod 700 "$h/.ssh" && chmod g-s "$h/.ssh" && chmod 600 "$h/.ssh/authorized_keys" && chown -R "$ADMIN:" "$h/.ssh"; then
            have restorecon && restorecon -R "$h/.ssh" >/dev/null 2>&1
            add "Utente amministratore" "Chiave SSH" OK "Aggiunta a $h/.ssh/authorized_keys"
        else add "Utente amministratore" "Chiave SSH" CRIT "Scrittura della chiave non riuscita"; fi
    fi
}
step_ssh() {
    local wr wp; wr="$(cfg SSH_ROOT)"; wp="$(cfg SSH_PASSWORD)"; [ -z "$wr$wp" ] && return
    local main="/etc/ssh/sshd_config" dropin="/etc/ssh/sshd_config.d/00-vm-server-setup.conf" b lines="" cur_r cur_p
    b="$(sshd_bin)"
    local vendor=0; [ ! -f "$main" ] && [ -f /usr/etc/ssh/sshd_config ] && vendor=1   # openSUSE recenti: configurazione di base in /usr/etc
    if [ -z "$b" ] || { [ ! -f "$main" ] && [ "$vendor" -eq 0 ]; }; then
        if [ "$APPLY" -eq 0 ]; then add "SSH" "Server SSH" NA "Server SSH non installato: le voci SSH del profilo verranno saltate" "" "Aggiungere openssh-server a PACCHETTI se serve"
        else add "SSH" "Server SSH" WARN "Server SSH non installato: voci SSH saltate" "" "Aggiungere openssh-server a PACCHETTI"; fi
        return
    fi
    case "$wr" in no) wr="no" ;; chiave) wr="prohibit-password" ;; si) wr="yes" ;; esac
    case "$wp" in si) wp="yes" ;; esac
    # per non restare chiusi fuori: chi potra' ancora entrare? Conta solo una chiave valida e utilizzabile
    # (formato valido, permessi 700/600 e proprietario corretti o correggibili: vedi key_usable)
    local key_user=0 other_admin=0 u seen=""
    for u in "$ADMIN" "${SUDO_USER:-}"; do
        [ -z "$u" ] || [ "$u" = "root" ] && continue
        case " $seen " in *" $u "*) continue ;; esac; seen="$seen $u"
        if getent passwd "$u" >/dev/null 2>&1 || { [ "$u" = "$ADMIN" ] && [ "$APPLY" -eq 0 ]; }; then other_admin=1; fi
        if key_usable "$u" || { [ "$u" = "$ADMIN" ] && [ -n "$SSH_KEY" ] && [ "$APPLY" -eq 0 ]; }; then key_user=1; fi
    done
    if [ "$wr" = "no" ] && [ "$other_admin" -eq 0 ]; then
        add "SSH" "Accesso di root" WARN "Non disattivato: non c'e' un altro utente amministratore con cui entrare" "" "Indicare UTENTE_ADMIN nel profilo"; wr=""
    fi
    if [ "$wp" = "no" ]; then
        local root_key=0 eff_r; eff_r="${wr:-$(sshd_eff permitrootlogin)}"
        if [ "$eff_r" != "no" ] && key_usable root; then root_key=1; fi
        if [ "$key_user" -eq 0 ] && [ "$root_key" -eq 0 ]; then
            add "SSH" "Accesso con password" WARN "Non disattivato: nessun utente ha una chiave SSH valida e utilizzabile, si resterebbe chiusi fuori" "" "Indicare CHIAVE_SSH nel profilo o caricare prima una chiave valida"; wp=""
        fi
    fi
    [ -z "$wr$wp" ] && return
    cur_r="$(sshd_eff permitrootlogin)"; [ "$cur_r" = "without-password" ] && cur_r="prohibit-password"; cur_p="$(sshd_eff passwordauthentication)"
    local need=0
    if [ -n "$wr" ]; then lines="${lines}PermitRootLogin $wr"$'\n'; if [ "$cur_r" = "$wr" ]; then add "SSH" "Accesso di root" OK "Gia' impostato: PermitRootLogin $wr"; else need=1; fi; fi
    if [ -n "$wp" ]; then lines="${lines}PasswordAuthentication $wp"$'\n'; [ "$wp" = "no" ] && lines="${lines}KbdInteractiveAuthentication no"$'\n'
        if [ "$cur_p" = "$wp" ]; then add "SSH" "Accesso con password" OK "Gia' impostato: PasswordAuthentication $wp"; else need=1; fi; fi
    [ "$need" -eq 0 ] && return
    if [ "$APPLY" -eq 0 ]; then
        [ -n "$wr" ] && [ "$cur_r" != "$wr" ] && todo "SSH" "Accesso di root" "PermitRootLogin ${cur_r:-?} -> $wr"
        [ -n "$wp" ] && [ "$cur_p" != "$wp" ] && todo "SSH" "Accesso con password" "PasswordAuthentication ${cur_p:-?} -> $wp"
        return
    fi
    local bak="$main.vmsetup-$STAMP" used
    [ "$vendor" -eq 0 ] && cp -p "$main" "$bak"
    ls /etc/ssh/ssh_host_*_key >/dev/null 2>&1 || run ssh-keygen -A   # senza chiavi host la verifica della configurazione fallisce
    if [ "$vendor" -eq 1 ] || grep -qiE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' "$main"; then
        mkdir -p /etc/ssh/sshd_config.d; printf '# Scritto da VM Server Setup %s\n%s' "$START_ISO" "$lines" > "$dropin"; chmod 644 "$dropin"; used="$dropin"
    else
        # nessun Include: le direttive vanno in testa al file, perche' in sshd vale la prima occorrenza
        { printf '# >>> VM Server Setup\n%s# <<< VM Server Setup\n' "$lines"; sed '/^# >>> VM Server Setup$/,/^# <<< VM Server Setup$/d' "$bak"; } > "$main"; used="$main"
    fi
    [ -d /run/sshd ] || mkdir -p /run/sshd 2>/dev/null
    if ! run "$b" -t; then
        [ "$vendor" -eq 0 ] && cp -p "$bak" "$main"; [ "$used" = "$dropin" ] && rm -f "$dropin"
        add "SSH" "Configurazione" CRIT "La nuova configurazione non e' valida: ripristinata quella precedente" "$(logtail)"; return
    fi
    if [ "$HAS_SYSTEMD" -eq 1 ]; then run systemctl try-reload-or-restart ssh; run systemctl try-reload-or-restart sshd
    elif have rc-service && [ -d /run/openrc ]; then run rc-service sshd reload
    elif [ -r /run/sshd.pid ]; then run kill -HUP "$(cat /run/sshd.pid)"; fi
    cur_r="$(sshd_eff permitrootlogin)"; [ "$cur_r" = "without-password" ] && cur_r="prohibit-password"; cur_p="$(sshd_eff passwordauthentication)"
    if [ -n "$wr" ]; then if [ "$cur_r" = "$wr" ]; then add "SSH" "Accesso di root" OK "Impostato: PermitRootLogin $wr"; else add "SSH" "Accesso di root" CRIT "Scritto ma non effettivo (vale ancora: ${cur_r:-?})" "File: $used" "Un altro file di configurazione ha la precedenza: controllare $main e sshd_config.d"; fi; fi
    if [ -n "$wp" ]; then if [ "$cur_p" = "$wp" ]; then add "SSH" "Accesso con password" OK "Impostato: PasswordAuthentication $wp"; else add "SSH" "Accesso con password" CRIT "Scritto ma non effettivo (vale ancora: ${cur_p:-?})" "File: $used" "Un altro file di configurazione ha la precedenza: controllare $main e sshd_config.d"; fi; fi
    add "SSH" "Prima di chiudere questa sessione" INFO "Aprire un secondo terminale e verificare di riuscire a entrare via SSH" "$([ "$vendor" -eq 0 ] && echo "Copia della configurazione precedente: $bak")"
}
step_firewall() {
    yes_ FIREWALL || return
    local fw="" sshp p ports=() cur missing=""
    sshp="$(sshd_eff port)"; [ -z "$sshp" ] && sshp=22
    ports=("$sshp/tcp"); for p in "${PORTS_OPEN[@]}"; do [ "$p" = "$sshp/tcp" ] || ports+=("$p"); done
    if have firewall-cmd; then fw="firewalld"; elif have ufw; then fw="ufw"; else case "$PKG" in dnf|yum|zypper) fw="firewalld" ;; *) fw="ufw" ;; esac; fi
    if [ "$IN_CONTAINER" -eq 1 ]; then add "Firewall" "Firewall ($fw)" NA "In un container il firewall va gestito sull'host: voce saltata"; return; fi
    if [ "$fw" = "ufw" ]; then
        local policy_ok=0 existing="Regole ufw preesistenti: non leggibili in questa esecuzione (serve root e ufw installato); verranno salvate prima di applicare"
        if have ufw && [ "$IS_ROOT" -eq 1 ]; then
            cur="$(ufw status 2>/dev/null)"
            existing="Regole ufw preesistenti: $(printf '%s\n' "$cur" | awk '/ALLOW|DENY|REJECT|LIMIT/ {gsub(/[[:space:]]+/, " "); printf "%s%s", sep, $0; sep="; "} END {if (!sep) printf "nessuna"}') (restano attive: lo script aggiunge porte e policy, non rimuove regole)"
            ufw status verbose 2>/dev/null | ufw_policy_deny && policy_ok=1
            if grep -q '^Status: active' <<<"$cur"; then for p in "${ports[@]}"; do grep -qE "^${p}[[:space:]]+ALLOW" <<<"$cur" || missing="$missing $p"; done; [ "$policy_ok" -eq 0 ] && missing="$missing policy-deny"; [ -z "$missing" ] && { add "Firewall" "Firewall (ufw)" OK "Gia' attivo, policy predefinita in ingresso deny, porte ${ports[*]}" "$existing"; return; }; fi
        fi
        if [ "$APPLY" -eq 0 ]; then todo "Firewall" "Firewall (ufw)" "salvare lo stato attuale di ufw in un file ufw-status-prima-<data-ora>.txt nella cartella di output, aprire ${ports[*]}, impostare la policy predefinita in ingresso su deny (ufw default deny incoming) e attivare ufw: tutto il resto in ingresso non coperto da regole preesistenti viene bloccato" "$existing"; return; fi
        have ufw || pkg_install ufw
        have ufw || { add "Firewall" "Firewall (ufw)" CRIT "ufw non installabile" "$(logtail)"; return; }
        # backup dello stato prima di cambiare policy e regole; poi porte, policy deny e attivazione, in quest'ordine
        local fw_bak="$OUT_DIR/ufw-status-prima-$STAMP.txt"
        { printf '# Stato di ufw prima delle modifiche di VM Server Setup - %s\n' "$START_ISO"; ufw status verbose 2>&1; } > "$fw_bak" 2>/dev/null || fw_bak=""
        local ok=1; for p in "${ports[@]}"; do run ufw allow "$p" || ok=0; done
        [ "$ok" -eq 1 ] && { run ufw default deny incoming || ok=0; }
        if [ "$ok" -eq 1 ] && run ufw --force enable; then add "Firewall" "Firewall (ufw)" OK "Attivo; policy predefinita in ingresso: deny; porte aperte: ${ports[*]}" "$([ -n "$fw_bak" ] && printf 'Stato precedente salvato in %s' "$fw_bak")"
        else add "Firewall" "Firewall (ufw)" CRIT "Attivazione non riuscita" "$(logtail)"; fi
    else
        local zone="" tgt="" existing="Regole firewalld preesistenti: non leggibili in questa esecuzione (firewalld non attivo o non installato); verranno salvate prima di applicare"
        if have firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
            cur=" $(firewall-cmd --list-ports 2>/dev/null) "; local svcs; svcs=" $(firewall-cmd --list-services 2>/dev/null) "
            zone="$(firewall-cmd --get-default-zone 2>/dev/null)"; [ -z "$zone" ] && zone="public"
            tgt="$(firewall-cmd --zone="$zone" --get-target 2>/dev/null)"
            existing="Regole firewalld preesistenti nella zona $zone: servizi ${svcs:- nessuno}; porte${cur:- nessuna}; target ${tgt:-default} (restano attive: lo script aggiunge porte e target, non rimuove regole)"
            for p in "${ports[@]}"; do case "$cur" in *" $p "*) continue ;; esac; [ "$p" = "22/tcp" ] && [[ "$svcs" == *" ssh "* ]] && continue; missing="$missing $p"; done
            [ "$tgt" = "ACCEPT" ] && missing="$missing policy-deny"
            [ -z "$missing" ] && { add "Firewall" "Firewall (firewalld)" OK "Gia' attivo con le porte ${ports[*]} (zona $zone, target ${tgt:-default}: il traffico in ingresso non elencato viene bloccato)" "$existing"; return; }
        fi
        if [ "$APPLY" -eq 0 ]; then todo "Firewall" "Firewall (firewalld)" "salvare lo stato attuale di firewalld in un file firewalld-stato-prima-<data-ora>.txt nella cartella di output, aprire ${ports[*]} nella zona predefinita, impostarne il target su DROP (policy predefinita in ingresso: blocco) e attivare firewalld" "$existing"; return; fi
        have firewall-cmd || pkg_install firewalld
        have firewall-cmd || { add "Firewall" "Firewall (firewalld)" CRIT "firewalld non installabile" "$(logtail)"; return; }
        if [ "$HAS_SYSTEMD" -eq 0 ]; then add "Firewall" "Firewall (firewalld)" WARN "Installato ma non avviabile: systemd non attivo"; return; fi
        zone="$(firewall-offline-cmd --get-default-zone 2>/dev/null)"; [ -z "$zone" ] && zone="public"
        local fw_bak="$OUT_DIR/firewalld-stato-prima-$STAMP.txt"
        { printf '# Stato di firewalld prima delle modifiche di VM Server Setup - %s\nZona predefinita: %s\n' "$START_ISO" "$zone"; firewall-cmd --list-all-zones 2>/dev/null || firewall-offline-cmd --zone="$zone" --list-all 2>&1; } > "$fw_bak" 2>/dev/null || fw_bak=""
        # le porte vengono aperte nella configurazione permanente prima di avviare, cosi' SSH non cade; poi target DROP e avvio
        local ok=1; for p in "${ports[@]}"; do run firewall-offline-cmd --zone="$zone" --add-port="$p" || ok=0; done
        if [ "$ok" -eq 1 ] && ! run firewall-offline-cmd --zone="$zone" --set-target=DROP; then
            # versioni senza --set-target offline: va bene solo se il target attuale blocca gia' il traffico non elencato
            case "$(firewall-offline-cmd --zone="$zone" --get-target 2>/dev/null)" in default|DROP|REJECT|%%REJECT%%) ;; *) ok=0 ;; esac
        fi
        if [ "$ok" -eq 1 ] && run systemctl enable --now firewalld && run firewall-cmd --reload; then add "Firewall" "Firewall (firewalld)" OK "Attivo; zona $zone con target DROP (policy predefinita in ingresso: blocco); porte aperte: ${ports[*]}" "$([ -n "$fw_bak" ] && printf 'Stato precedente salvato in %s' "$fw_bak")"
        else add "Firewall" "Firewall (firewalld)" CRIT "Attivazione non riuscita" "$(logtail)"; fi
    fi
}
step_autoupdate() {
    yes_ AGGIORNAMENTI_AUTO || return
    local t="Aggiornamenti automatici"
    case "$PKG" in
    apt)
        local f="/etc/apt/apt.conf.d/20auto-upgrades" bak=""
        if pkg_installed unattended-upgrades && grep -qs 'Unattended-Upgrade "1"' "$f" && grep -qs 'Update-Package-Lists "1"' "$f"; then add "Aggiornamenti" "$t" OK "Gia' attivi (unattended-upgrades, aggiornamenti di sicurezza)"; return; fi
        if [ "$APPLY" -eq 0 ]; then todo "Aggiornamenti" "$t" "installare e attivare unattended-upgrades (aggiornamenti di sicurezza; backup con timestamp di $f prima di scriverlo, se esiste)"; return; fi
        pkg_install unattended-upgrades || { add "Aggiornamenti" "$t" CRIT "Attivazione non riuscita" "$(logtail)"; return; }
        bak="$(backup_file "$f")" || { add "Aggiornamenti" "$t" CRIT "Backup di $f non riuscito: file non modificato"; return; }
        if printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > "$f"; then add "Aggiornamenti" "$t" OK "Attivati con unattended-upgrades (aggiornamenti di sicurezza, ogni giorno)" "$([ -n "$bak" ] && printf 'Backup del file precedente: %s' "$bak")"
        else add "Aggiornamenti" "$t" CRIT "Attivazione non riuscita" "$(logtail)"; fi ;;
    dnf|yum)
        local conf="" timer="" c
        find_dnf_auto() { conf=""; timer=""; for c in /etc/dnf/automatic.conf /etc/dnf/dnf5-plugins/automatic.conf; do [ -f "$c" ] && conf="$c"; done
            [ "$HAS_SYSTEMD" -eq 1 ] && timer="$(systemctl list-unit-files 2>/dev/null | awk '$1 ~ /^dnf5?-automatic\.timer$/ {print $1; exit}')"; }
        find_dnf_auto
        if [ -n "$conf" ] && grep -qE '^[[:space:]]*apply_updates[[:space:]]*=[[:space:]]*yes' "$conf" && [ -n "$timer" ] && systemctl is-enabled "$timer" >/dev/null 2>&1; then add "Aggiornamenti" "$t" OK "Gia' attivi (dnf-automatic)"; return; fi
        if [ "$APPLY" -eq 0 ]; then todo "Aggiornamenti" "$t" "installare e attivare dnf-automatic (aggiornamenti di sicurezza; backup con timestamp di automatic.conf prima di modificarlo, se esiste)"; return; fi
        pkg_install dnf-automatic || pkg_install dnf5-plugin-automatic; find_dnf_auto
        local bak=""
        if [ -n "$conf" ]; then bak="$(backup_file "$conf")" || { add "Aggiornamenti" "$t" CRIT "Backup di $conf non riuscito: file non modificato"; return; }; fi
        if [ -z "$conf" ] && [ -d /etc/dnf/dnf5-plugins ]; then conf="/etc/dnf/dnf5-plugins/automatic.conf"; : > "$conf"; fi
        if [ -z "$conf" ]; then add "Aggiornamenti" "$t" CRIT "dnf-automatic non installabile" "$(logtail)"; return; fi
        if grep -q '^\[commands\]' "$conf"; then
            sed -i -E 's/^[[:space:]]*#?[[:space:]]*apply_updates[[:space:]]*=.*/apply_updates = yes/; s/^[[:space:]]*#?[[:space:]]*upgrade_type[[:space:]]*=.*/upgrade_type = security/' "$conf"
            grep -qE '^apply_updates' "$conf" || sed -i '/^\[commands\]/a apply_updates = yes' "$conf"
            grep -qE '^upgrade_type' "$conf" || sed -i '/^\[commands\]/a upgrade_type = security' "$conf"
        else printf '[commands]\napply_updates = yes\nupgrade_type = security\n' >> "$conf"; fi
        if [ "$HAS_SYSTEMD" -eq 0 ]; then add "Aggiornamenti" "$t" WARN "Configurati in $conf, ma il timer non e' attivabile: systemd non attivo" "$([ -n "$bak" ] && printf 'Backup del file precedente: %s' "$bak")" "Al primo avvio: systemctl enable --now dnf-automatic.timer"; return; fi
        if [ -n "$timer" ] && run systemctl enable --now "$timer"; then add "Aggiornamenti" "$t" OK "Attivati con $timer (solo aggiornamenti di sicurezza)" "$([ -n "$bak" ] && printf 'Backup del file precedente: %s' "$bak")"
        else add "Aggiornamenti" "$t" CRIT "Timer non attivato" "$(logtail)"; fi ;;
    *)  add "Aggiornamenti" "$t" NA "Non gestiti da questo strumento su $OS_NAME" "" "$([ "$PKG" = "pacman" ] && echo "Su Arch gli aggiornamenti non presidiati sono sconsigliati" || echo "Configurare a mano lo strumento della distribuzione")" ;;
    esac
}
step_fail2ban() {
    yes_ FAIL2BAN || return
    local jail="/etc/fail2ban/jail.d/vm-server-setup.local"
    if [ "$IN_CONTAINER" -eq 1 ]; then add "Sicurezza" "fail2ban" NA "In un container non puo' agire sul firewall: voce saltata"; return; fi
    if pkg_installed fail2ban && [ -f "$jail" ] && { [ "$HAS_SYSTEMD" -eq 0 ] || systemctl is-active fail2ban >/dev/null 2>&1; }; then add "Sicurezza" "fail2ban" OK "Gia' installato e attivo su SSH"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Sicurezza" "fail2ban" "installare fail2ban e proteggere SSH (backup con timestamp della jail $jail prima di scriverla, se esiste)"; return; fi
    if ! pkg_installed fail2ban; then
        is_rhel_like && ! pkg_installed epel-release && pkg_install epel-release
        pkg_install fail2ban || { add "Sicurezza" "fail2ban" CRIT "Installazione non riuscita" "$(logtail)"; return; }
    fi
    mkdir -p /etc/fail2ban/jail.d
    local bak bak_det=""; bak="$(backup_file "$jail")" || { add "Sicurezza" "fail2ban" CRIT "Backup di $jail non riuscito: jail non modificata"; return; }
    [ -n "$bak" ] && bak_det="Backup della jail precedente: $bak"
    { printf '# Scritto da VM Server Setup\n[sshd]\nenabled = true\nmaxretry = 5\nfindtime = 10m\nbantime = 1h\n'
      if [ ! -f /var/log/auth.log ] && [ ! -f /var/log/secure ] && [ "$HAS_SYSTEMD" -eq 1 ]; then printf 'backend = systemd\n'; fi; } > "$jail"
    if grep -q 'backend = systemd' "$jail" && [ "$PKG" = "apt" ]; then pkg_installed python3-systemd || pkg_install python3-systemd; fi
    svc_enable fail2ban; local rc=$?
    [ "$rc" -eq 0 ] && [ "$HAS_SYSTEMD" -eq 1 ] && run systemctl restart fail2ban
    if [ "$rc" -eq 0 ]; then add "Sicurezza" "fail2ban" OK "Attivo su SSH: 5 tentativi falliti in 10 minuti = blocco di 1 ora" "$bak_det"
    else add "Sicurezza" "fail2ban" WARN "fail2ban: $(svc_msg $rc)" "$bak_det
$(logtail)"; fi
}
step_guest_agent() {
    yes_ GUEST_AGENT || return
    if [ "$IN_CONTAINER" -eq 1 ]; then add "Virtualizzazione" "QEMU guest agent" NA "Non serve in un container"; return; fi
    if pkg_installed qemu-guest-agent; then add "Virtualizzazione" "QEMU guest agent" OK "Gia' installato"; return; fi
    if [ "$APPLY" -eq 0 ]; then todo "Virtualizzazione" "QEMU guest agent" "installare qemu-guest-agent"; return; fi
    if pkg_install qemu-guest-agent; then
        svc_enable qemu-guest-agent >/dev/null 2>&1
        add "Virtualizzazione" "QEMU guest agent" OK "Installato" "" "In Proxmox attivare anche l'opzione 'QEMU Guest Agent' della VM e riavviarla"
    else add "Virtualizzazione" "QEMU guest agent" CRIT "Installazione non riuscita" "$(logtail)"; fi
}

add "Profilo" "Sistema" INFO "$OS_NAME - gestore pacchetti $PKG$([ $HAS_SYSTEMD -eq 0 ] && echo ' - systemd non attivo')$([ $IN_CONTAINER -eq 1 ] && echo ' - container')"
[ "$IS_ROOT" -eq 0 ] && add "Profilo" "Permessi" INFO "Eseguito senza root: lo stato attuale di SSH, sudo e firewall non e' leggibile, il piano puo' elencare voci gia' a posto"
step_hostname; step_timezone; step_ntp; step_update; step_packages; step_admin; step_ssh; step_firewall; step_autoupdate; step_fail2ban; step_guest_agent

if [ "$APPLY" -eq 1 ]; then
    TXT_VERDE="Profilo applicato senza problemi."; TXT_GIALLO="Profilo applicato, con alcune voci da completare a mano: vedere le voci gialle."; TXT_ROSSO="Alcune voci non sono riuscite: vedere le voci rosse e il log."
    [ -f /var/run/reboot-required ] && add "Profilo" "Riavvio" WARN "Il sistema chiede un riavvio per completare gli aggiornamenti" "" "Riavviare quando possibile"
    say ""; say "Log dei comandi: $LOG"
else
    TXT_VERDE="Piano: $N_TODO modifiche previste. Nessuna modifica e' stata fatta: per eseguirle rilanciare con --applica."
    TXT_GIALLO="Piano: $N_TODO modifiche previste, alcune voci richiedono attenzione. Nessuna modifica e' stata fatta."; TXT_ROSSO="$TXT_GIALLO"
    [ "$N_TODO" -eq 0 ] && TXT_VERDE="Il sistema rispetta gia' il profilo: niente da fare."
fi
extra_json() { printf '  "profilo": "%s",\n  "modalita": "%s",\n  "modifiche_previste": %d,\n' "$(json_esc "$PROFILE")" "$([ $APPLY -eq 1 ] && echo applicazione || echo piano)" "$N_TODO"; }
# nel piano il codice 1 segnala che ci sono modifiche da fare, anche senza avvisi
[ "$APPLY" -eq 0 ] && [ "$N_TODO" -gt 0 ] && EXIT_MIN=1
finish
