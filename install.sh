#!/usr/bin/env bash
# =============================================================================
#  Minecraft Devs - Game Panel Installer (Linux)
#  Panels: Pterodactyl, Pterodactyl Wings, Pelican, Pelican Wings,
#          Crafty Controller, PufferPanel, AMP
#  OS:     Ubuntu 22.04/24.04/26.04, Debian 11/12, Rocky/AlmaLinux 8/9
#
#  Usage:
#    sudo bash install.sh                      interactive menu
#    sudo bash install.sh --panels pterodactyl,wings --domain panel.example.com \
#         --email me@example.com --ssl --firewall --fail2ban --docker \
#         --java 17,21 --swap 2 --backups --yes          no questions asked
#    sudo mcdevs-panel                         menu: status, users, updates, backups (after first install)
#    sudo mcdevs-panel status                  show which panels are installed and running
#    sudo mcdevs-panel user add|delete|password|email|2fa|list [panel]
#    sudo mcdevs-panel plugin list|install|update|disable|uninstall [id]   Pelican plugins
#    sudo mcdevs-panel uninstall <panel>       remove one panel (asks you to type its name; backs up first)
#    sudo mcdevs-panel uninstall script        remove this installer / mcdevs-panel command (panels keep running)
#    sudo mcdevs-panel update <panel|wings|all>   update a panel, a Wings daemon, or everything
#    sudo mcdevs-panel migrate-v2              move an installed Pterodactyl 1.x panel to 2.x (backs up, keeps 1.x for rollback)
#    sudo mcdevs-panel backup                  run a backup now
#    sudo mcdevs-panel self-update             fetch the newest version of this script
#    sudo mcdevs-panel game list|start|stop|restart|logs|console|update|backup|restore|addmod NAME
#
#  VPS packages:
#    sudo bash install.sh --package quick  --game paper --accept-eula     one game server, firewall, SSH security
#    sudo bash install.sh --package secure --game rust                    + restart on crash/reboot, nightly backups
#    sudo bash install.sh --package panel  --domain panel.example.com --email me@example.com    Pterodactyl + Wings + SSL
#    --game ID            paper folia purpur spigot bukkit fabric forge neoforge velocity bungeecord rust palworld fivem valheim cs2
#    --name N             name of the server (default: the game)   --game-version V   --ram GB
#    --accept-eula        Minecraft EULA   --gslt T  (CS2)   --fivem-key K   (or env MCDEVS_GSLT / MCDEVS_FIVEM_KEY)
#    --mods URL,URL       plugin/mod jars to add (Minecraft)       --ssh-keys-only   turn SSH password login off
#
#  Flags (all optional, anything missing is asked in the menu unless --yes):
#    --panels LIST        pterodactyl,wings,pelican,pelican-wings,crafty,pufferpanel,amp
#    --domain D           domain for the first web panel (empty = server IP)
#    --domain-NAME D      domain for one panel, e.g. --domain-pelican pelican.example.com
#    --ip A               this server's IPv4 to use in links (default: asked from a list, --yes = public IP)
#    --port P             web port of the first web panel (default 80; Crafty 8443, PufferPanel 8080 without domain)
#    --port-NAME P        web port of one panel, e.g. --port-pelican 8081 (with SSL the port stays 80/443)
#    --wings-port P       Wings API port, default 8080
#    --sftp-port P        Wings SFTP port, default 2022
#    --email E            master admin email (also used for Let's Encrypt)
#    --admin-user U       master admin username (default: admin)
#    --admin-first N / --admin-last N   master admin first/last name (Pterodactyl)
#                         password: prompted (empty = generated) or env MCDEVS_ADMIN_PASS
#    --webserver W        nginx (default), apache or caddy. Apache/Caddy: Ubuntu/Debian only
#    --ssl / --no-ssl     free SSL (Let's Encrypt; Caddy does it itself). Needs a domain pointed at this server
#    --firewall / --no-firewall      UFW (Debian/Ubuntu) or firewalld (Rocky/Alma)
#    --fail2ban / --no-fail2ban
#    --docker / --no-docker          Docker is always installed when Wings is selected
#    --java LIST          8,17,21,25 (empty or "none" = skip)
#    --swap GB            create a swap file (0 = skip)
#    --backups / --no-backups        daily DB + config backup, 7 days kept
#    --game-ports RANGE   game port range to open, default 25565-25665
#    --yes                accept defaults, never ask
# =============================================================================
set -Eeuo pipefail

BRAND="Minecraft Devs"
SCRIPT_VERSION="1.1.0"   # not VERSION: /etc/os-release sets that
LOG="/var/log/mcdevs-panel-install.log"
CRED="/root/mcdevs-panel-credentials.txt"
BACKUP_DIR="/var/backups/mcdevs"
PHP_VER="8.3"
SELF_PATH="/usr/local/sbin/mcdevs-panel"
# real path of this script, resolved once at start (before any cd). Empty/non-file when started as: bash <(curl ...)
SELF_SRC=$(readlink -f -- "${BASH_SOURCE[0]:-}" 2>/dev/null || true)

# ---------- colours / output (messages kept in one place) ----------
if [[ -t 1 ]]; then C0=$'\e[0m'; CR=$'\e[31m'; CG=$'\e[32m'; CY=$'\e[33m'; CB=$'\e[36m'; CW=$'\e[1m'; else C0=""; CR=""; CG=""; CY=""; CB=""; CW=""; fi
info() { printf '%s[..]%s %s\n' "$CB" "$C0" "$*"; }
ok()   { printf '%s[ok]%s %s\n' "$CG" "$C0" "$*"; }
warn() { printf '%s[!!]%s %s\n' "$CY" "$C0" "$*"; }
die()  { printf '%s[xx]%s %s\n' "$CR" "$C0" "$*" >&2; trap - ERR; exit 1; }
trap 'die "Failed at line $LINENO: $BASH_COMMAND (log: $LOG)"' ERR

banner() {
  printf '%s' "$CB"
  cat <<EOF
  __  __ _                       __ _     ____
 |  \/  (_)_ __   ___  ___ _ __ / _| |_  |  _ \  _____   _____
 | |\/| | | '_ \ / _ \/ __| '__| |_| __| | | | |/ _ \ \ / / __|
 | |  | | | | | |  __/ (__| |  |  _| |_  | |_| |  __/\ V /\__ \\
 |_|  |_|_|_| |_|\___|\___|_|  |_|  \__| |____/ \___| \_/ |___/
EOF
  printf '%s  %s - Game Panel Installer v%s%s\n\n' "$C0$CW" "$BRAND" "$SCRIPT_VERSION" "$C0"
}

# ---------- prompts (read from the terminal so "curl | bash" works) ----------
YES=0
ask() { # ask VAR "question" "default"
  local _ask_v=$1 _ask_p=$2 _ask_d=${3:-} _ask_a=""
  if (( YES )) || [[ ! -r /dev/tty ]]; then printf -v "$_ask_v" '%s' "$_ask_d"; return 0; fi
  printf '%s [%s]: ' "$_ask_p" "$_ask_d" >/dev/tty
  read -r _ask_a </dev/tty || true
  printf -v "$_ask_v" '%s' "${_ask_a:-$_ask_d}"
}
want() { # want VAR "question" y|n  -> sets VAR to 1/0 unless a flag already set it
  local -n _want_r=$1
  [[ -n $_want_r ]] && return 0
  local _want_a; ask _want_a "$2 (y/n)" "$3"
  [[ $_want_a =~ ^[Yy] ]] && _want_r=1 || _want_r=0
}
ask_secret() { # ask_secret VAR "question"  -> hidden input, asked twice; empty = ""
  local _s_v=$1 _s_a="" _s_b=""
  if (( YES )) || [[ ! -r /dev/tty ]]; then printf -v "$_s_v" '%s' ""; return 0; fi
  printf '%s (empty = generate one): ' "$2" >/dev/tty; read -rs _s_a </dev/tty || true; printf '\n' >/dev/tty
  if [[ -n $_s_a ]]; then
    printf 'Repeat it: ' >/dev/tty; read -rs _s_b </dev/tty || true; printf '\n' >/dev/tty
    [[ $_s_a == "$_s_b" ]] || die "The two passwords do not match."
  fi
  printf -v "$_s_v" '%s' "$_s_a"
}
rand_hex() { openssl rand -hex 16; }
rand_pass() { openssl rand -base64 18 | tr -d '/+=\n'; }
cred() { printf '%s\n' "$*" >> "$CRED"; chmod 600 "$CRED"; }

# ---------- defaults / flag parsing ----------
NO_PANELS=0; PANELS=""; ADMIN_EMAIL=""; OPT_SSL=""; OPT_FW=""; OPT_F2B=""; OPT_DOCKER=""; OPT_BACKUP=""
OPT_JAVA="__ask__"; OPT_SWAP="__ask__"; GAME_PORTS=""; SUBCMD="install"; SUBARG=""; SUBARG2=""; SUBARG3=""
MASTER_USER=""; MASTER_FIRST=""; MASTER_LAST=""; MASTER_PASS=${MCDEVS_ADMIN_PASS:-}; MASTER_GENERATED=0
SELF_URL="https://raw.githubusercontent.com/Vasilew69/panel-installer/main/install.sh"
declare -A DOMAIN=() URL=() PORT=() CLAIM=() DEFAULT_TAKEN=()
OPT_IP=""; PUBLIC_IP=""; WINGS_PORT=""; SFTP_PORT=""; HAD_PANELS=0

parse_args() {
  case ${1:-} in
    update|migrate-v2|backup|status|manage|user|plugin|uninstall|self-update|game|games-backup) SUBCMD=$1; SUBARG=${2:-}; SUBARG2=${3:-}; SUBARG3=${4:-}; [[ " $* " != *" --yes "* ]] || YES=1; return 0 ;;
  esac
  while (( $# )); do
    local k=$1 v=""; shift
    if [[ $k == --*=* ]]; then v=${k#*=}; k=${k%%=*}; fi
    case $k in
      --panels|--domain|--domain-*|--email|--java|--swap|--game-ports|--admin-user|--admin-first|--admin-last|--webserver|--ip|--port|--port-*|--wings-port|--sftp-port|--package|--game|--name|--game-version|--ram|--gslt|--fivem-key|--mods)
        if [[ -z $v && $# -gt 0 && ${1:0:2} != -- ]]; then v=$1; shift; fi ;;
    esac
    case $k in
      --package)      PACKAGE=$v ;;
      --game)         GAME=$v ;;
      --name)         GNAME=$v ;;
      --game-version) GVER=$v ;;
      --ram)          GRAM=$v ;;
      --accept-eula)  EULA=1 ;;
      --gslt)         GSLT=$v ;;
      --fivem-key)    FIVEM_KEY=$v ;;
      --mods)         MODS=$v ;;
      --ssh-keys-only) SSH_KEYS_ONLY=1 ;;
      --webserver)    WEBSERVER=$v ;;
      --panels)       PANELS=${v//,/ }; if [[ $PANELS == none ]]; then PANELS=""; NO_PANELS=1; fi ;;
      --domain)       DOMAIN[__first]=$v ;;
      --domain-*)     DOMAIN[${k#--domain-}]=$v ;;
      --email)        ADMIN_EMAIL=$v ;;
      --ip)           OPT_IP=$v ;;
      --port)         PORT[__first]=$v ;;
      --port-*)       PORT[${k#--port-}]=$v ;;
      --wings-port)   WINGS_PORT=$v ;;
      --sftp-port)    SFTP_PORT=$v ;;
      --admin-user)   MASTER_USER=$v ;;
      --admin-first)  MASTER_FIRST=$v ;;
      --admin-last)   MASTER_LAST=$v ;;
      --java)         OPT_JAVA=${v//,/ }; [[ $OPT_JAVA == none ]] && OPT_JAVA="" ;;
      --swap)         OPT_SWAP=$v ;;
      --game-ports)   GAME_PORTS=$v ;;
      --ssl) OPT_SSL=1 ;;       --no-ssl) OPT_SSL=0 ;;
      --firewall) OPT_FW=1 ;;   --no-firewall) OPT_FW=0 ;;
      --fail2ban) OPT_F2B=1 ;;  --no-fail2ban) OPT_F2B=0 ;;
      --docker) OPT_DOCKER=1 ;; --no-docker) OPT_DOCKER=0 ;;
      --backups) OPT_BACKUP=1 ;; --no-backups) OPT_BACKUP=0 ;;
      --yes|-y) YES=1 ;;
      -h|--help) sed -n '2,/^set -E/{/^#/p}' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
      *) die "Unknown option: $k (try --help)" ;;
    esac
  done
}

# ---------- OS detection ----------
FAMILY=""; OSID=""; OSVER=""; CODENAME=""; ARCH=""; WEBUSER=""; FPM_SVC=""; FPM_SOCK=""; REDIS_SVC=""; MARIA_SVC="mariadb"
detect_os() {
  [[ $EUID -eq 0 ]] || die "Run as root: sudo bash $0"
  [[ -r /etc/os-release ]] || die "Cannot detect the OS (no /etc/os-release)."
  # shellcheck disable=SC1091
  . /etc/os-release
  OSID=${ID:-}; OSVER=${VERSION_ID%%.*}; CODENAME=${VERSION_CODENAME:-}
  case $(uname -m) in x86_64|amd64) ARCH=amd64 ;; aarch64|arm64) ARCH=arm64 ;; *) die "Unsupported CPU: $(uname -m)" ;; esac
  case $OSID in
    ubuntu) FAMILY=debian; [[ $VERSION_ID == 22.04 || $VERSION_ID == 24.04 || $VERSION_ID == 26.04 ]] || warn "Ubuntu $VERSION_ID is untested (22.04/24.04/26.04 are supported)." ;;
    debian) FAMILY=debian; [[ $OSVER == 11 || $OSVER == 12 ]] || warn "Debian $OSVER is untested (11/12 are supported)." ;;
    rocky|almalinux|rhel|centos) FAMILY=rhel; [[ $OSVER == 8 || $OSVER == 9 ]] || die "Only Rocky/AlmaLinux 8 and 9 are supported." ;;
    *) die "Unsupported OS: $OSID. Supported: Ubuntu 22.04/24.04/26.04, Debian 11/12, Rocky/AlmaLinux 8/9." ;;
  esac
  if [[ $FAMILY == debian ]]; then
    WEBUSER=www-data; FPM_SVC="php${PHP_VER}-fpm"; FPM_SOCK="/run/php/php${PHP_VER}-fpm.sock"; REDIS_SVC=redis-server
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
  else
    WEBUSER=nginx; FPM_SVC=php-fpm; FPM_SOCK="/run/php-fpm/www.sock"; REDIS_SVC=redis
  fi
}

pkg_update()  { if [[ $FAMILY == debian ]]; then apt-get update -qq; else dnf -y -q makecache; fi; }
pkg_install() { if [[ $FAMILY == debian ]]; then apt-get install -y -qq "$@"; else dnf install -y -q "$@"; fi; }
svc_on()      { systemctl enable --now "$@" >/dev/null 2>&1 || systemctl enable "$@" >/dev/null 2>&1; }
has()         { [[ " $PANELS " == *" $1 "* ]]; }
is_web_panel(){ has pterodactyl || has pelican; }

# ---------- interactive menu ----------
LABELS=(
  "pterodactyl|Pterodactyl Panel  - web panel (Nginx/Apache/Caddy, PHP, MariaDB, Redis)"
  "wings|Pterodactyl Wings  - node daemon (Docker)"
  "pelican|Pelican Panel      - Pterodactyl successor (Nginx/Apache/Caddy, PHP, MariaDB, Redis)"
  "pelican-wings|Pelican Wings      - node daemon for Pelican (Docker)"
  "crafty|Crafty Controller  - Minecraft panel (Python, no Docker)"
  "pufferpanel|PufferPanel      - lightweight panel"
  "amp|AMP (CubeCoders)  - needs a paid licence key"
)
choose_panels() {
  if [[ -n $PANELS || $NO_PANELS == 1 ]]; then return 0; fi
  (( YES )) && die "--yes needs --panels (e.g. --panels pterodactyl,wings)."
  [[ -r /dev/tty ]] || die "No terminal available. Use --panels."
  local i=1 e
  echo "Which panels do you want to install? (type numbers, e.g. 1 2)" >/dev/tty
  for e in "${LABELS[@]}"; do printf '  %d) %s\n' "$i" "${e#*|}" >/dev/tty; i=$((i+1)); done
  local sel; ask sel "Your choice" "1 2"
  local n; for n in ${sel//,/ }; do
    [[ $n =~ ^[1-7]$ ]] || die "Invalid choice: $n"
    PANELS+="${LABELS[n-1]%%|*} "
  done
  PANELS=${PANELS% }
}

validate_panels() {
  local p
  for p in $PANELS; do
    case $p in pterodactyl|wings|pelican|pelican-wings|crafty|pufferpanel|amp) ;; *) die "Unknown panel: $p" ;; esac
  done
  [[ -n $PANELS || $NO_PANELS == 1 ]] || die "No panel selected."
  for p in $PANELS; do
    is_inst "$p" && die "$p is already installed here. Use 'mcdevs-panel' to manage or update it (a re-install would reset its keys and database)."
  done
  if has pterodactyl && [[ $OSID == ubuntu && ${OSVER:-0} -ge 26 ]]; then
    warn "Ubuntu ${OSVER}: Pterodactyl supports PHP 8.2/8.3 only and this OS ships PHP 8.5. Pelican (PHP 8.4/8.5) is the supported choice here."
  fi
  if has wings && has pelican-wings; then die "Pterodactyl Wings and Pelican Wings use the same program and service. Pick one per server."; fi
  if [[ $(systemd-detect-virt 2>/dev/null || true) =~ ^(openvz|lxc)$ ]] && { has wings || has pelican-wings; }; then
    warn "This looks like an OpenVZ/LXC VPS. Docker (needed by Wings) usually does not work there."
  fi
}

collect_master() { # the first (master) admin account of Pterodactyl / PufferPanel
  echo "Master admin account (full access to the panel)"
  [[ -n $MASTER_USER ]] || ask MASTER_USER "  Username" "admin"
  if has pterodactyl; then   # Pterodactyl's p:user:make needs a first and last name
    [[ -n $MASTER_FIRST ]] || ask MASTER_FIRST "  First name" "Admin"
    [[ -n $MASTER_LAST ]]  || ask MASTER_LAST  "  Last name" "User"
  fi
  if [[ -z $MASTER_PASS ]]; then ask_secret MASTER_PASS "  Password (min 8 characters)"; fi
  if [[ -z $MASTER_PASS ]]; then MASTER_PASS=$(rand_pass); MASTER_GENERATED=1; fi
  [[ $MASTER_USER =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || die "Username may only use letters, digits, . _ - (max 64)."
  [[ $MASTER_FIRST$MASTER_LAST != *[\"\\\$\`]* ]] || die "Names cannot contain quotes, backslashes, \$ or backticks."
  (( ${#MASTER_PASS} >= 8 )) || die "The password must be at least 8 characters."
}

# ---------- server IP ----------
detect_public_ip() {
  [[ -n $PUBLIC_IP ]] && return 0
  PUBLIC_IP=$(curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || wget -4qO- --timeout=8 https://api.ipify.org 2>/dev/null || true)
  [[ $PUBLIC_IP =~ ^[0-9]+(\.[0-9]+){3}$ ]] || PUBLIC_IP=""
}
list_ips() { # prints "IP|description", public IP first. Docker/Wings virtual networks are left out.
  local nics; nics=$(ip -4 -o addr show scope global 2>/dev/null \
    | awk '$2 !~ /^(lo$|docker|br-|veth|virbr|pterodactyl|pelican)/ { split($4, a, "/"); print a[1] " " $2 }') || true
  if [[ -n $PUBLIC_IP ]] && ! grep -q "^${PUBLIC_IP//./\\.} " <<<"$nics"; then
    echo "${PUBLIC_IP}|public IP (NAT/floating, not on a network card)"
  fi
  local a dev kind
  while read -r a dev; do
    [[ -n $a ]] || continue
    kind="public"; [[ $a =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.) ]] && kind="private"
    [[ $a == "$PUBLIC_IP" ]] && echo "0 ${a}|${kind} IP on ${dev}" || echo "1 ${a}|${kind} IP on ${dev}"
  done <<<"$nics" | sort -s -k1,1n | cut -d' ' -f2-
}
choose_ip() { # sets SERVER_IP from --ip or from a numbered list of the addresses of this VPS
  detect_public_ip
  if [[ -n $OPT_IP ]]; then
    [[ $OPT_IP =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "--ip must be an IPv4 address."
    SERVER_IP=$OPT_IP; return 0
  fi
  local ips=() line i n
  while IFS= read -r line; do [[ -n $line ]] && ips+=("$line"); done < <(list_ips)
  if (( ! ${#ips[@]} )); then get_ip; return 0; fi
  if (( YES )) || [[ ! -r /dev/tty ]]; then SERVER_IP=${ips[0]%%|*}; return 0; fi
  echo "Which IP address should the panels use?" >/dev/tty
  for i in "${!ips[@]}"; do printf '  %d) %-15s  %s\n' "$((i+1))" "${ips[i]%%|*}" "${ips[i]#*|}" >/dev/tty; done
  ask n "Your choice" "1"
  [[ $n =~ ^[1-9][0-9]*$ ]] && (( n <= ${#ips[@]} )) || die "Invalid choice: $n"
  SERVER_IP=${ips[n-1]%%|*}
}

# ---------- ports ----------
port_sfx() { [[ $1 == 80 ]] || printf ':%s' "$1"; } # URL suffix
port_busy() { # port_busy PORT [PROCESS_THAT_MAY_HOLD_IT]
  local out; out=$(ss -ltnHp "sport = :$1" 2>/dev/null) || return 1
  [[ -n ${2:-} ]] && out=$(grep -v "\"$2\"" <<<"$out" || true)
  [[ -n $out ]]
}
ip_site_exists() { # ip_site_exists PORT -> an earlier install already answers on the bare IP at this port
  case $(ws) in
    apache) local f; for f in /etc/apache2/sites-available/mcdevs-*.conf; do
              [[ -f $f ]] && grep -q "<VirtualHost \*:$1>" "$f" && ! grep -q '^ *ServerName ' "$f" && return 0; done; return 1 ;;
    caddy)  grep -qs "^:$1 {" /etc/caddy/conf.d/mcdevs-*.caddy ;;
    *)      grep -qsE "listen $1 default_server;" /etc/nginx/conf.d/mcdevs-*.conf ;;
  esac
}
port_problem() { # port_problem PORT KIND(own|web-ip|web-domain) -> prints why the port cannot be used, nothing if it can
  local p=$1 kind=$2
  if ! [[ $p =~ ^[1-9][0-9]{0,4}$ ]] || (( p > 65535 )); then echo "not a port number (1-65535)"; return 0; fi
  if [[ $p == "$(ssh_port)" ]]; then echo "used by SSH"; return 0; fi
  if [[ $p == 3306 || $p == 6379 ]]; then echo "used by the database / Redis"; return 0; fi
  if [[ $kind == own ]]; then
    if [[ $p == 443 && -n ${CLAIM[443]:-} ]]; then echo "443 is used by the web server (HTTPS)"
    elif [[ -n ${CLAIM[$p]:-} ]]; then echo "already chosen for another service"
    elif port_busy "$p"; then echo "already in use on this server"; fi
  else
    if [[ $p == 443 ]]; then echo "443 is kept for HTTPS"
    elif [[ ${CLAIM[$p]:-} == own ]]; then echo "already chosen for another service"
    elif [[ $kind == web-ip && ${CLAIM[$p]:-} == web-ip ]]; then echo "another panel already uses the bare IP on this port"
    elif [[ $kind == web-ip ]] && ip_site_exists "$p"; then echo "an installed panel already uses the bare IP on this port"
    elif port_busy "$p" "$(web_svc)"; then echo "already in use on this server"; fi
  fi
  return 0
}
claim_port() { # claim_port PORT KIND LABEL -> for ports that are not asked (fixed or given by flag)
  local why; why=$(port_problem "$1" "$2")
  [[ -z $why ]] || die "Port $1 for $3: ${why}."
  [[ ${CLAIM[$1]:-} == web-ip ]] || CLAIM[$1]=$2
}
ask_port() { # ask_port VAR "label" DEFAULT KIND  -> VAR may already hold a value from a flag
  local -n _port_r=$1
  local _port_a=$_port_r _port_why
  while true; do
    [[ -n $_port_a ]] || ask _port_a "Port for $2" "$3"
    _port_why=$(port_problem "$_port_a" "$4")
    [[ -z $_port_why ]] && break
    if [[ -n $_port_r ]] || (( YES )) || [[ ! -r /dev/tty ]]; then die "Port $_port_a for $2: ${_port_why}."; fi
    warn "Port $_port_a: ${_port_why}. Pick another one."; _port_a=""
  done
  _port_r=$_port_a
  [[ ${CLAIM[$_port_a]:-} == web-ip ]] || CLAIM[$_port_a]=$4
}
collect_ports() {
  local p def kind v first=1
  for p in "${!PORT[@]}"; do
    case $p in __first|pterodactyl|pelican|pufferpanel|crafty) ;; *) die "--port-$p is not a web panel. For Wings use --wings-port / --sftp-port." ;; esac
  done
  # a web server takes 443 as well (Apache even without SSL)
  if is_web_panel || [[ -n ${DOMAIN[pufferpanel]:-}${DOMAIN[crafty]:-}${DOMAIN[amp]:-} ]]; then CLAIM[443]=web; fi
  # ports nobody is asked about
  has amp && claim_port 8080 own "AMP (set by its own installer)"
  if has pufferpanel; then
    claim_port 5657 own "PufferPanel SFTP"
    [[ -n ${DOMAIN[pufferpanel]:-} ]] && claim_port 8080 own "PufferPanel (internal, behind the web server)"
  fi
  if has crafty && [[ -n ${DOMAIN[crafty]:-} ]]; then claim_port 8443 own "Crafty (internal, behind the web server)"; fi
  for p in pterodactyl pelican pufferpanel crafty; do
    has "$p" || continue
    v=${PORT[$p]:-}
    if [[ -z $v && $first == 1 ]]; then v=${PORT[__first]:-}; fi
    first=0
    if [[ -n ${DOMAIN[$p]:-} ]]; then
      kind=web-domain; def=80
      if [[ $OPT_SSL == 1 ]]; then   # Let's Encrypt checks the domain on port 80
        [[ -z $v || $v == 80 ]] || die "SSL for $p needs ports 80/443. Use --no-ssl or leave out the port."
        v=80
      fi
    else
      case $p in
        crafty)      kind=own; def=8443 ;;
        pufferpanel) kind=own; def=8080 ;;
        *)           kind=web-ip; def=80 ;;
      esac
    fi
    ask_port v "$p (web)" "$def" "$kind"
    PORT[$p]=$v
  done
  if has wings || has pelican-wings; then
    ask_port WINGS_PORT "the Wings API (Daemon Port)" 8080 own
    ask_port SFTP_PORT "Wings SFTP" 2022 own
  fi
}

collect_answers() {
  local p first_done=0 d
  choose_ip
  # domain per web-ish panel
  for p in pterodactyl pelican pufferpanel crafty amp; do
    has "$p" || continue
    if [[ -z ${DOMAIN[$p]+x} ]]; then
      if [[ -n ${DOMAIN[__first]+x} && $first_done -eq 0 ]]; then DOMAIN[$p]=${DOMAIN[__first]}
      else ask d "Domain for $p (empty = use the server IP / its own port)" ""; DOMAIN[$p]=$d; fi
    fi
    first_done=1
  done
  local any_domain=n; for p in "${!DOMAIN[@]}"; do [[ -n ${DOMAIN[$p]} ]] && any_domain=y; done
  [[ -n $ADMIN_EMAIL ]] || ask ADMIN_EMAIL "Admin email (panel admin + SSL notices)" "admin@example.com"
  if has pterodactyl || has pufferpanel; then collect_master; fi
  if is_web_panel || [[ $any_domain == y ]]; then
    [[ -n $WEBSERVER ]] || { (( YES )) && WEBSERVER=nginx || ask WEBSERVER "Web server (nginx apache caddy)" "nginx"; }
    WEBSERVER=${WEBSERVER:-nginx}
    [[ $WEBSERVER =~ ^(nginx|apache|caddy)$ ]] || die "--webserver must be nginx, apache or caddy."
    [[ $WEBSERVER == nginx || $FAMILY == debian ]] || die "Apache and Caddy are only supported on Ubuntu/Debian here. Use nginx on Rocky/AlmaLinux."
    want OPT_SSL "Get free SSL (Let's Encrypt) for the domain? needs a domain pointed here" "$any_domain"
  else OPT_SSL=0; fi
  collect_ports
  want OPT_FW      "Set up the firewall"                                   y
  want OPT_F2B     "Install Fail2ban (blocks SSH brute force)"             y
  if has wings || has pelican-wings; then OPT_DOCKER=1; else want OPT_DOCKER "Install Docker (for Minecraft/other game containers)" n; fi
  if [[ $OPT_JAVA == __ask__ ]]; then ask OPT_JAVA "Java versions to install (8 17 21 25, empty = none)" "21 25"; OPT_JAVA=${OPT_JAVA//,/ }; [[ $OPT_JAVA == none ]] && OPT_JAVA=""; fi
  if [[ $OPT_SWAP == __ask__ ]]; then ask OPT_SWAP "Swap file size in GB (0 = none)" "2"; fi
  want OPT_BACKUP  "Daily automatic backups (databases + configs)"         y
  if [[ $OPT_FW == 1 && -z $GAME_PORTS ]]; then ask GAME_PORTS "Game port range to open (tcp+udp)" "25565-25665"; fi
  GAME_PORTS=${GAME_PORTS:-25565-25665}
  [[ $OPT_SWAP =~ ^[0-9]+$ ]] || die "--swap must be a number of GB."
  local j; for j in $OPT_JAVA; do [[ $j =~ ^(8|17|21|25)$ ]] || die "Unsupported Java version: $j (use 8, 17, 21, 25)"; done
  TZ_NAME=$(timedatectl show -p Timezone --value 2>/dev/null || echo UTC); TZ_NAME=${TZ_NAME:-UTC}
}

panel_summary() { # "Pterodactyl + Wings", "Pelican + Pelican Wings", others by name
  local out=() p
  for p in $PANELS; do
    case $p in
      pterodactyl) has wings && out+=("Pterodactyl + Wings") || out+=("Pterodactyl") ;;
      wings)       has pterodactyl || out+=("Wings") ;;
      pelican)     has pelican-wings && out+=("Pelican + Pelican Wings") || out+=("Pelican") ;;
      pelican-wings) has pelican || out+=("Pelican Wings") ;;
      crafty) out+=("Crafty Controller") ;; pufferpanel) out+=("PufferPanel") ;; amp) out+=("AMP") ;;
    esac
  done
  local IFS=','; echo "${out[*]}" | sed 's/,/, /g'
}

confirm_plan() {
  echo
  echo "${CW}Plan${C0}"
  echo "  OS:         $OSID $OSVER ($ARCH)"
  echo "  Panels:     $(panel_summary)"
  echo "  Server IP:  $SERVER_IP"
  local p; for p in "${!DOMAIN[@]}"; do [[ $p == __first ]] || echo "  Domain $p: ${DOMAIN[$p]:-<server IP>}"; done
  for p in $PANELS; do if [[ -n ${PORT[$p]:-} ]]; then echo "  Port $p: ${PORT[$p]}"; fi; done
  if has wings || has pelican-wings; then echo "  Wings API port: $WINGS_PORT | SFTP port: $SFTP_PORT"; fi
  echo "  SSL: $([[ $OPT_SSL == 1 ]] && echo yes || echo no) | Firewall: $([[ $OPT_FW == 1 ]] && echo yes || echo no) | Fail2ban: $([[ $OPT_F2B == 1 ]] && echo yes || echo no) | Docker: $([[ $OPT_DOCKER == 1 ]] && echo yes || echo no)"
  echo "  Java: ${OPT_JAVA:-none} | Swap: ${OPT_SWAP}G | Backups: $([[ $OPT_BACKUP == 1 ]] && echo yes || echo no)"
  [[ -z $MASTER_USER ]] || echo "  Master admin: ${MASTER_USER}${MASTER_FIRST:+ ($MASTER_FIRST $MASTER_LAST)} <${ADMIN_EMAIL}>"
  echo
  local a; ask a "Start the installation? (y/n)" "y"
  [[ $a =~ ^[Yy] ]] || die "Cancelled."
}

# ---------- base system ----------
SERVER_IP=""
get_ip() { [[ -n $SERVER_IP ]] || SERVER_IP=$(curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}'); }

install_base() {
  info "Updating packages and installing base tools"
  pkg_update
  if [[ $FAMILY == debian ]]; then
    pkg_install curl wget tar unzip git ca-certificates gnupg openssl lsb-release cron software-properties-common 2>/dev/null \
      || pkg_install curl wget tar unzip git ca-certificates gnupg openssl lsb-release cron
  else
    pkg_install epel-release
    # Rocky/Alma ship curl-minimal, which conflicts with the curl package: only install curl when there is none
    command -v curl >/dev/null 2>&1 || pkg_install curl
    pkg_install wget tar unzip git ca-certificates gnupg2 openssl cronie policycoreutils-python-utils
    svc_on crond
  fi
  get_ip
  ok "Base tools ready (server IP: $SERVER_IP)"
}

setup_swap() {
  (( OPT_SWAP > 0 )) || return 0
  if swapon --show --noheadings | grep -q .; then ok "Swap already exists, skipping"; return 0; fi
  info "Creating ${OPT_SWAP}G swap file"
  fallocate -l "${OPT_SWAP}G" /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=$((OPT_SWAP*1024)) status=none
  chmod 600 /swapfile; mkswap /swapfile >/dev/null; swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  ok "Swap enabled"
}

install_docker() {
  command -v docker >/dev/null 2>&1 && { svc_on docker; ok "Docker already installed"; return 0; }
  info "Installing Docker"
  if [[ $FAMILY == debian ]]; then
    curl -fsSL https://get.docker.com | sh >/dev/null || { warn "get.docker.com failed. Using the distro docker.io package instead."; pkg_install docker.io; }
  else
    pkg_install dnf-plugins-core
    dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo
    pkg_install docker-ce docker-ce-cli containerd.io docker-compose-plugin
  fi
  svc_on docker; ok "Docker installed"
}

install_java() {
  [[ -n $OPT_JAVA ]] || return 0
  info "Installing Java: $OPT_JAVA"
  local v
  if [[ $FAMILY == debian ]]; then
    install -d -m 755 /etc/apt/keyrings
    curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public -o /etc/apt/keyrings/adoptium.asc
    echo "deb [signed-by=/etc/apt/keyrings/adoptium.asc] https://packages.adoptium.net/artifactory/deb ${CODENAME} main" > /etc/apt/sources.list.d/adoptium.list
    if ! pkg_update; then
      warn "Adoptium has no repo for '${CODENAME}'. Using the distro OpenJDK packages."
      rm -f /etc/apt/sources.list.d/adoptium.list; pkg_update || true
    fi
    for v in $OPT_JAVA; do
      pkg_install "temurin-${v}-jdk" 2>/dev/null || pkg_install "openjdk-${v}-jdk-headless" || warn "Java ${v} is not available on ${OSID} ${OSVER}."
    done
  else
    for v in $OPT_JAVA; do
      if [[ $v == 8 ]]; then pkg_install java-1.8.0-openjdk-headless; else pkg_install "java-${v}-openjdk-headless"; fi
    done
  fi
  ok "Java installed. Switch default with: update-alternatives --config java"
}

# ---------- security ----------
FW_PORTS=()
fw_add() { FW_PORTS+=("$@"); }
ssh_port() {
  # no early "exit" in awk: it would SIGPIPE sshd and trip "pipefail"; sshd -T may also print nothing
  local p; p=$(sshd -T 2>/dev/null | awk '/^port /{print $2}') || true
  p=${p%%$'\n'*}
  [[ $p =~ ^[0-9]+$ ]] || p=22
  echo "$p"
}

setup_firewall() {
  [[ $OPT_FW == 1 ]] || return 0
  info "Configuring firewall"
  local sp; sp=$(ssh_port); local pr
  if [[ $FAMILY == debian ]]; then
    pkg_install ufw
    (( HAD_PANELS )) || ufw --force reset >/dev/null   # a reset would close the ports of panels installed earlier
    ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null
    ufw allow "${sp}/tcp" >/dev/null
    for pr in "${FW_PORTS[@]}"; do ufw allow "$pr" >/dev/null; done
    if [[ $GAME_PORTS != none ]]; then ufw allow "${GAME_PORTS/-/:}/tcp" >/dev/null; ufw allow "${GAME_PORTS/-/:}/udp" >/dev/null; fi
    ufw --force enable >/dev/null
  else
    pkg_install firewalld; svc_on firewalld
    firewall-cmd -q --permanent --add-port="${sp}/tcp"
    for pr in "${FW_PORTS[@]}"; do firewall-cmd -q --permanent --add-port="$pr"; done
    if [[ $GAME_PORTS != none ]]; then firewall-cmd -q --permanent --add-port="${GAME_PORTS}/tcp"; firewall-cmd -q --permanent --add-port="${GAME_PORTS}/udp"; fi
    firewall-cmd -q --reload
  fi
  ok "Firewall on (SSH ${sp}, ports: ${FW_PORTS[*]:-none}, game ${GAME_PORTS})"
  warn "Docker-published ports can bypass UFW. Wings/Docker game ports are managed from the panel."
}

setup_fail2ban() {
  [[ $OPT_F2B == 1 ]] || return 0
  info "Installing Fail2ban"
  pkg_install fail2ban
  local act=""; [[ $FAMILY == rhel ]] && act=$'banaction = firewallcmd-rich-rules\nbanaction_allports = firewallcmd-rich-rules'
  cat > /etc/fail2ban/jail.d/mcdevs.local <<EOF
# ${BRAND}: ban IPs after 5 failed SSH logins for 1 hour
[DEFAULT]
bantime = 1h
findtime = 10m
maxretry = 5
${act}

[sshd]
enabled = true
backend = systemd
port = $(ssh_port)
EOF
  svc_on fail2ban; systemctl restart fail2ban
  ok "Fail2ban active"
}

# ---------- web stack (Nginx / PHP / MariaDB / Redis / Composer) ----------
WEB_READY=0
install_nginx() {
  command -v nginx >/dev/null 2>&1 || { info "Installing Nginx"; pkg_install nginx; }
  rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf 2>/dev/null || true
  svc_on nginx
}

install_php_stack() {
  (( WEB_READY )) && return 0
  info "Installing PHP ${PHP_VER}, MariaDB, Redis, $(ws), Composer (takes a few minutes)"
  install_webserver
  if [[ $FAMILY == debian ]]; then
    php_candidate() { apt-cache policy "php${1}-fpm" 2>/dev/null | grep -q 'Candidate: [0-9]'; }
    if ! php_candidate "$PHP_VER"; then
      install -d -m 755 /etc/apt/keyrings
      if [[ $OSID == ubuntu ]]; then
        add-apt-repository -y ppa:ondrej/php >/dev/null 2>&1 || warn "Could not add the ondrej/php PPA."
      else
        curl -fsSL https://packages.sury.org/php/apt.gpg -o /etc/apt/keyrings/sury-php.gpg || warn "Could not fetch the Sury PHP key."
        echo "deb [signed-by=/etc/apt/keyrings/sury-php.gpg] https://packages.sury.org/php/ ${CODENAME} main" > /etc/apt/sources.list.d/sury-php.list
      fi
      pkg_update || true
    fi
    if ! php_candidate "$PHP_VER"; then
      # Newer/unsupported release (e.g. Ubuntu 26.04): the PHP repos have no PHP 8.3 for it. Use the PHP the distro ships.
      local dv; dv=$(apt-cache depends php-fpm 2>/dev/null | grep -o 'php[0-9]\.[0-9]*-fpm' | head -1 | sed 's/^php//; s/-fpm$//')
      [[ -n $dv ]] || die "No PHP 8.2+ package found for ${OSID} ${OSVER}. Use Ubuntu 22.04/24.04 or Debian 11/12."
      warn "PHP ${PHP_VER} is not available on ${OSID} ${OSVER}. Using the distro PHP ${dv} instead (panel compatibility not guaranteed, Pterodactyl 2.x needs PHP 8.3+, Pelican 8.2+)."
      PHP_VER=$dv; FPM_SVC="php${PHP_VER}-fpm"; FPM_SOCK="/run/php/php${PHP_VER}-fpm.sock"
    fi
    local ext; local pk=()
    for ext in cli fpm common gd mysql mbstring bcmath xml curl zip intl sqlite3; do pk+=("php${PHP_VER}-${ext}"); done
    pkg_install "${pk[@]}" mariadb-server redis-server
  else
    pkg_install "https://rpms.remirepo.net/enterprise/remi-release-${OSVER}.rpm"
    dnf -y -q module reset php; dnf -y -q module enable "php:remi-${PHP_VER}"
    pkg_install php-cli php-fpm php-common php-gd php-mysqlnd php-mbstring php-bcmath php-xml php-pecl-zip php-intl php-process php-opcache mariadb-server redis
    sed -i 's/^user = .*/user = nginx/; s/^group = .*/group = nginx/; s|^listen = .*|listen = /run/php-fpm/www.sock|; s/^;\?listen.owner = .*/listen.owner = nginx/; s/^;\?listen.group = .*/listen.group = nginx/; s/^;\?listen.mode = .*/listen.mode = 0660/' /etc/php-fpm.d/www.conf
    if [[ $(getenforce 2>/dev/null || echo Disabled) == Enforcing ]]; then
      setsebool -P httpd_can_network_connect 1 httpd_can_network_connect_db 1 httpd_execmem 1 >/dev/null 2>&1 || true
    fi
  fi
  if [[ $(ws) != nginx && $FAMILY == debian ]]; then   # nginx passes these limits itself (PHP_VALUE); Apache/Caddy rely on PHP-FPM
    printf 'upload_max_filesize = 100M\npost_max_size = 100M\n' > "/etc/php/${PHP_VER}/fpm/conf.d/99-mcdevs-uploads.ini"
  fi
  svc_on "$MARIA_SVC" "$REDIS_SVC" "$FPM_SVC"
  if ! command -v composer >/dev/null 2>&1; then
    curl -fsSL https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer >/dev/null
  fi
  WEB_READY=1
  ok "Web stack ready"
}

db_create() { # db_create NAME USER  -> prints a new password
  local db=$1 user=$2 pass; pass=$(rand_hex)
  mysql -u root >/dev/null <<SQL
CREATE DATABASE IF NOT EXISTS \`${db}\`;
CREATE USER IF NOT EXISTS '${user}'@'127.0.0.1' IDENTIFIED BY '${pass}';
ALTER USER '${user}'@'127.0.0.1' IDENTIFIED BY '${pass}';
GRANT ALL PRIVILEGES ON \`${db}\`.* TO '${user}'@'127.0.0.1' WITH GRANT OPTION;
FLUSH PRIVILEGES;
SQL
  printf '%s' "$pass"
}

nginx_conf_path() { echo "/etc/nginx/conf.d/mcdevs-$1.conf"; }
LISTEN_DIR=""
take_listen() { # take_listen DOMAIN PORT -> sets LISTEN_DIR
  if [[ -n $1 ]]; then LISTEN_DIR="listen $2;"; return 0; fi
  [[ -z ${DEFAULT_TAKEN[$2]:-} ]] || die "Only one panel can use the bare server IP on port $2. Give the others a domain or another port."
  DEFAULT_TAKEN[$2]=1; LISTEN_DIR="listen $2 default_server;"
}

# Newest STABLE release tag of a GitHub repo (skips -beta/-rc). GitHub's "latest" badge is set by hand and can lag:
# Pterodactyl kept it on 1.15.3 after 2.0.0 was out. MAJOR (optional, e.g. 1) limits the search to that major version.
latest_tag() { # REPO [MAJOR]
  curl -fsSL "https://api.github.com/repos/$1/releases?per_page=100" 2>/dev/null \
    | grep -o '"tag_name": *"[^"]*"' | sed 's/.*"\(v[^"]*\)"$/\1/' \
    | grep -E "^v${2:-[0-9]+}\.[0-9]+\.[0-9]+$" | sort -V | tail -1 || true
}
release_url() { # REPO ASSET [MAJOR] - download URL of the newest stable release; falls back to GitHub "latest" if the API is unreachable
  local tag; tag=$(latest_tag "$1" "${3:-}")
  if [[ -n $tag ]]; then echo "https://github.com/$1/releases/download/${tag}/$2"; else echo "https://github.com/$1/releases/latest/download/$2"; fi
}
# Major version of an installed Pterodactyl panel (reads config/app.php), empty if unknown.
ptero_major() { sed -n "s/.*'version' => '\([0-9]*\)\..*/\1/p" "$1/config/app.php" 2>/dev/null | head -1; }

nginx_vhost_php() { # NAME ROOT DOMAIN
  local name=$1 root=$2 dom=$3 lis; take_listen "$dom" "${PORT[$1]:-80}"; lis=$LISTEN_DIR
  cat > "$(nginx_conf_path "$name")" <<'EOF'
# Managed by Minecraft Devs panel installer
server {
    @@LISTEN@@
    server_name @@SERVER_NAME@@;
    root @@ROOT@@/public;
    index index.php;
    access_log off;
    error_log /var/log/nginx/@@NAME@@.error.log error;
    client_max_body_size 100m;
    client_body_timeout 120s;
    sendfile off;

    location / { try_files $uri $uri/ /index.php?$query_string; }
@@ASSETS@@
    location ~ \.php$ {
        fastcgi_split_path_info ^(.+\.php)(/.+)$;
        fastcgi_pass unix:@@FPM_SOCK@@;
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param PHP_VALUE "upload_max_filesize = 100M \n post_max_size=100M";
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_intercept_errors off;
        fastcgi_buffer_size 16k;
        fastcgi_buffers 4 16k;
        fastcgi_connect_timeout 300;
        fastcgi_send_timeout 300;
        fastcgi_read_timeout 300;
    }

    location ~ /\.ht { deny all; }
}
EOF
  # Pterodactyl 2.x publishes theme/extension files in public/assets: serve them as plain files, never through PHP.
  local assets=""; [[ $name == pterodactyl ]] && assets=$'\n    location ^~ /assets/ {\n        location ~ /\\\\. { deny all; }\n        try_files $uri =404;\n    }\n'
  sed -i "s|@@ASSETS@@|${assets//$'\n'/\\n}|; s|@@LISTEN@@|${lis}|; s|@@SERVER_NAME@@|${dom:-_}|; s|@@ROOT@@|${root}|; s|@@NAME@@|${name}|; s|@@FPM_SOCK@@|${FPM_SOCK}|" "$(nginx_conf_path "$name")"
  nginx -t >/dev/null 2>&1 || { nginx -t; die "Nginx config test failed for $name"; }
  systemctl reload nginx
}

nginx_vhost_proxy() { # NAME DOMAIN UPSTREAM [extra]
  local name=$1 dom=$2 up=$3 extra=${4:-} port=${PORT[$1]:-80} host='$host'
  [[ $port == 80 ]] || host='$http_host'   # keep the port in the Host header
  cat > "$(nginx_conf_path "$name")" <<'EOF'
# Managed by Minecraft Devs panel installer
server {
    listen @@PORT@@;
    server_name @@SERVER_NAME@@;
    client_max_body_size 1024m;
    location / {
        proxy_pass @@UPSTREAM@@;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host @@HOST@@;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 3600s;
        @@EXTRA@@
    }
}
EOF
  sed -i "s|@@PORT@@|${port}|; s|@@HOST@@|${host}|; s|@@SERVER_NAME@@|${dom}|; s|@@UPSTREAM@@|${up}|; s|@@EXTRA@@|${extra}|" "$(nginx_conf_path "$name")"
  nginx -t >/dev/null 2>&1 || { nginx -t; die "Nginx config test failed for $name"; }
  systemctl reload nginx
}

# ---------- web server choice (nginx | apache | caddy) ----------
# nginx works on every supported OS. Apache and Caddy are Ubuntu/Debian only. Apache talks to the same PHP-FPM as nginx
# (proxy_fcgi); Caddy gets its own free certificates automatically, so it never uses certbot.
WEBSERVER=""
WEBSERVER_READY=0
ws()       { echo "${WEBSERVER:-nginx}"; }
web_svc()  { case $(ws) in apache) echo apache2 ;; caddy) echo caddy ;; *) echo nginx ;; esac; }
web_conf_path() { # NAME
  case $(ws) in
    apache) echo "/etc/apache2/sites-available/mcdevs-$1.conf" ;;
    caddy)  echo "/etc/caddy/conf.d/mcdevs-$1.caddy" ;;
    *)      nginx_conf_path "$1" ;;
  esac
}
detect_webserver() { # which web server hosts the panels this script already installed (empty = none yet)
  [[ -n $WEBSERVER ]] && return 0
  if compgen -G "/etc/caddy/conf.d/mcdevs-*.caddy" >/dev/null; then WEBSERVER=caddy
  elif compgen -G "/etc/apache2/sites-available/mcdevs-*.conf" >/dev/null; then WEBSERVER=apache
  elif compgen -G "/etc/nginx/conf.d/mcdevs-*.conf" >/dev/null; then WEBSERVER=nginx
  fi
  return 0
}
web_test() { # true if the web server accepts its config
  case $(ws) in
    apache) apachectl configtest >/dev/null 2>&1 ;;
    caddy)  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 ;;
    *)      nginx -t >/dev/null 2>&1 ;;
  esac
}
web_test_show() {
  case $(ws) in
    apache) apachectl configtest || true ;;
    caddy)  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile || true ;;
    *)      nginx -t || true ;;
  esac
}
web_reload() { if [[ $(ws) == caddy ]]; then systemctl restart caddy; else systemctl reload "$(web_svc)"; fi; }   # Caddy: admin API is off, so no live reload
web_apply() { # NAME -> test the config and reload; a config that does not pass stops the install
  web_test || { web_test_show; die "$(web_svc) config test failed for $1"; }
  web_reload
}

install_webserver() {
  (( WEBSERVER_READY )) && return 0
  case $(ws) in
    nginx) install_nginx ;;
    apache)
      [[ $FAMILY == debian ]] || die "Apache is only supported on Ubuntu/Debian here. Use --webserver nginx on Rocky/AlmaLinux."
      command -v apache2 >/dev/null 2>&1 || { info "Installing Apache"; pkg_install apache2; }
      a2enmod proxy proxy_fcgi proxy_http proxy_wstunnel rewrite headers setenvif ssl >/dev/null
      a2dissite 000-default >/dev/null 2>&1 || true
      svc_on apache2 ;;
    caddy)
      [[ $FAMILY == debian ]] || die "Caddy is only supported on Ubuntu/Debian here. Use --webserver nginx on Rocky/AlmaLinux."
      if ! command -v caddy >/dev/null 2>&1; then
        info "Installing Caddy"
        pkg_install debian-keyring debian-archive-keyring apt-transport-https curl gnupg
        curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
        curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
        pkg_update; pkg_install caddy
      fi
      mkdir -p /etc/caddy/conf.d
      # One file per panel in conf.d, pulled in by the main Caddyfile. The admin API is switched off: by default it listens on
      # 127.0.0.1:2019 without authentication, so any local user could reconfigure the web server. Config changes use restart instead.
      if ! grep -qs 'conf.d/\*.caddy' /etc/caddy/Caddyfile \
         || { ! grep -qs '^[[:space:]]*admin[[:space:]]' /etc/caddy/Caddyfile && [[ $(grep -cvE '^[[:space:]]*(#|$)' /etc/caddy/Caddyfile) -le 1 ]]; }; then
        [[ -f /etc/caddy/Caddyfile ]] && cp -n /etc/caddy/Caddyfile /etc/caddy/Caddyfile.orig-mcdevs
        printf '{\n\tadmin off\n}\nimport /etc/caddy/conf.d/*.caddy\n' > /etc/caddy/Caddyfile
      elif ! grep -qs '^[[:space:]]*admin[[:space:]]' /etc/caddy/Caddyfile; then
        warn "Your Caddyfile is customised: add  admin off  to its global options block (Caddy's admin API on 127.0.0.1:2019 has no authentication)."
      fi
      usermod -aG "$WEBUSER" caddy   # lets Caddy read PHP-FPM's socket (group www-data, mode 0660)
      svc_on caddy; systemctl restart caddy ;;
  esac
  WEBSERVER_READY=1
}

# Fill @@KEY@@ placeholders without sed: values here contain backslashes and slashes, and sed would mangle them.
fill() { # fill TEMPLATE KEY VALUE [KEY VALUE ...]
  local t=$1; shift
  shopt -u patsub_replacement 2>/dev/null || true
  while (( $# )); do t=${t//"@@$1@@"/$2}; shift 2; done
  printf '%s\n' "$t"
}

apache_listen() { # Apache only listens on 80/443 by itself; one shared file per extra port
  [[ $1 == 80 ]] && return 0
  echo "Listen $1" > "/etc/apache2/conf-available/mcdevs-listen-$1.conf"
  a2enconf "mcdevs-listen-$1" >/dev/null
}

apache_vhost_php() { # NAME ROOT DOMAIN
  local name=$1 root=$2 dom=$3 assets="" sn="" port=${PORT[$1]:-80}; take_listen "$dom" "$port"
  apache_listen "$port"
  [[ -n $dom ]] && sn="ServerName $dom"
  if [[ $name == pterodactyl ]]; then assets=$(cat <<'EOF'
    <Directory "@@ROOT@@/public/assets">
        AllowOverride None
        <FilesMatch "\.php$">
            SetHandler None
        </FilesMatch>
        <FilesMatch "^\.">
            Require all denied
        </FilesMatch>
    </Directory>
EOF
); fi
  local tpl; tpl=$(cat <<'EOF'
# Managed by Minecraft Devs panel installer
<VirtualHost *:@@PORT@@>
    @@SERVERNAME@@
    DocumentRoot "@@ROOT@@/public"
    DirectoryIndex index.php
    AllowEncodedSlashes On
    LimitRequestBody 104857600
    ProxyTimeout 300
    ErrorLog ${APACHE_LOG_DIR}/@@NAME@@.error.log
    <Directory "@@ROOT@@/public">
        AllowOverride All
        Require all granted
        <FilesMatch "\.php$">
            SetHandler "proxy:unix:@@FPM_SOCK@@|fcgi://localhost"
        </FilesMatch>
    </Directory>
@@ASSETS@@
</VirtualHost>
EOF
)
  fill "$tpl" PORT "$port" ASSETS "$(fill "$assets" ROOT "$root")" SERVERNAME "$sn" ROOT "$root" NAME "$name" FPM_SOCK "$FPM_SOCK" > "$(web_conf_path "$name")"
  a2ensite "mcdevs-$name" >/dev/null
  web_apply "$name"
}

apache_vhost_proxy() { # NAME DOMAIN UPSTREAM [extra]
  local name=$1 dom=$2 up=$3 extra=${4:-} ssl="" ws_up port=${PORT[$1]:-80}
  apache_listen "$port"
  [[ $up == https://* ]] && ssl=$'SSLProxyEngine On\n    SSLProxyVerify none\n    SSLProxyCheckPeerCN off\n    SSLProxyCheckPeerName off'
  ws_up=${up/#https:/wss:}; ws_up=${ws_up/#http:/ws:}
  local tpl; tpl=$(cat <<'EOF'
# Managed by Minecraft Devs panel installer
<VirtualHost *:@@PORT@@>
    ServerName @@SERVERNAME@@
    ProxyPreserveHost On
    ProxyRequests Off
    ProxyTimeout 3600
    LimitRequestBody 0
    @@SSLPROXY@@
    RequestHeader set X-Forwarded-Proto expr=%{REQUEST_SCHEME}
    RequestHeader set X-Real-IP expr=%{REMOTE_ADDR}
    RequestHeader set X-Forwarded-For expr=%{REMOTE_ADDR}
    RewriteEngine On
    RewriteCond %{HTTP:Upgrade} =websocket [NC]
    RewriteRule ^/?(.*) @@WSUP@@/$1 [P,L]
    ProxyPass / @@UPSTREAM@@/
    ProxyPassReverse / @@UPSTREAM@@/
</VirtualHost>
EOF
)
  fill "$tpl" PORT "$port" SERVERNAME "$dom" SSLPROXY "$ssl" WSUP "$ws_up" UPSTREAM "$up" > "$(web_conf_path "$name")"
  a2ensite "mcdevs-$name" >/dev/null
  web_apply "$name"
}

caddy_addr() { # DOMAIN PORT -> the Caddy site address. A bare domain makes Caddy get a certificate by itself, so only use it when SSL was asked for and DNS already points here.
  if [[ -z $1 ]]; then echo ":$2"
  elif [[ $OPT_SSL == 1 && $2 == 80 ]] && dns_ok "$1"; then echo "$1"
  else echo "http://$1$(port_sfx "$2")"; fi
}

caddy_vhost_php() { # NAME ROOT DOMAIN
  local name=$1 root=$2 dom=$3 assets="" match="" port=${PORT[$1]:-80}; take_listen "$dom" "$port"
  if [[ $name == pterodactyl ]]; then
    assets=$'    @assets-dotfiles path_regexp ^/assets/(.*/)?\\.\n    respond @assets-dotfiles 403\n    @php not path /assets/*'; match="@php "
  fi
  local tpl; tpl=$(cat <<'EOF'
# Managed by Minecraft Devs panel installer
@@ADDR@@ {
    root * @@ROOT@@/public
    file_server
@@ASSETS@@
    php_fastcgi @@MATCH@@unix/@@FPM_SOCK@@ {
        root @@ROOT@@/public
        index index.php
        env HTTP_PROXY ""
        read_timeout 300s
        dial_timeout 300s
        write_timeout 300s
    }
    header X-Content-Type-Options "nosniff"
    request_body {
        max_size 100m
    }
    respond /.ht* 403
}
EOF
)
  fill "$tpl" ADDR "$(caddy_addr "$dom" "$port")" ROOT "$root" ASSETS "$assets" MATCH "$match" FPM_SOCK "$FPM_SOCK" > "$(web_conf_path "$name")"
  web_apply "$name"
}

caddy_vhost_proxy() { # NAME DOMAIN UPSTREAM [extra]
  local name=$1 dom=$2 up=$3 extra=${4:-} tr=""
  [[ $up == https://* ]] && tr=$'        transport http {\n            tls_insecure_skip_verify\n        }'
  local tpl; tpl=$(cat <<'EOF'
# Managed by Minecraft Devs panel installer
@@ADDR@@ {
    request_body {
        max_size 1GB
    }
    reverse_proxy @@UPSTREAM@@ {
        header_up X-Real-IP {remote_host}
@@TRANSPORT@@
    }
}
EOF
)
  fill "$tpl" ADDR "$(caddy_addr "$dom" "${PORT[$name]:-80}")" UPSTREAM "$up" TRANSPORT "$tr" > "$(web_conf_path "$name")"
  web_apply "$name"
}

selinux_port() { # Rocky/Alma: the web server may only listen on ports labelled http_port_t
  [[ $FAMILY == rhel && $1 != 80 && $(getenforce 2>/dev/null || echo Disabled) == Enforcing ]] || return 0
  semanage port -a -t http_port_t -p tcp "$1" 2>/dev/null || semanage port -m -t http_port_t -p tcp "$1" \
    || warn "SELinux: could not allow port $1 for the web server."
}
fw_web() { # open the web port(s) of a panel
  if [[ ${PORT[$1]:-80} == 80 ]]; then fw_add 80/tcp 443/tcp; else fw_add "${PORT[$1]}/tcp"; fi
}

web_vhost_php() { # NAME ROOT DOMAIN
  install_webserver
  selinux_port "${PORT[$1]:-80}"
  case $(ws) in apache) apache_vhost_php "$@" ;; caddy) caddy_vhost_php "$@" ;; *) nginx_vhost_php "$@" ;; esac
}
web_vhost_proxy() { # NAME DOMAIN UPSTREAM [extra]
  install_webserver
  selinux_port "${PORT[$1]:-80}"
  case $(ws) in apache) apache_vhost_proxy "$@" ;; caddy) caddy_vhost_proxy "$@" ;; *) nginx_vhost_proxy "$@" ;; esac
}

dns_ok() { # dns_ok DOMAIN
  local ip; ip=$(getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}')
  [[ -n $ip && ( $ip == "$SERVER_IP" || $ip == "$PUBLIC_IP" ) ]]
}

CERTBOT_READY=0
ensure_certbot() {
  (( CERTBOT_READY )) && return 0
  pkg_install certbot "python3-certbot-$(ws)"
  echo "17 3 * * * root certbot renew -q --deploy-hook \"systemctl reload $(web_svc)\"" > /etc/cron.d/mcdevs-certbot
  CERTBOT_READY=1
}

setup_ssl() { # setup_ssl NAME DOMAIN -> sets URL[NAME]
  local name=$1 dom=$2
  local sfx; sfx=$(port_sfx "${PORT[$name]:-80}")
  if [[ -z $dom ]]; then URL[$name]="http://${SERVER_IP}${sfx}"; return 0; fi
  URL[$name]="http://${dom}${sfx}"
  [[ $OPT_SSL == 1 ]] || return 0
  if ! dns_ok "$dom"; then
    warn "$dom does not point to this server (${SERVER_IP}) yet. Skipping SSL for it."
    if [[ $(ws) == caddy ]]; then warn "Fix DNS, then change 'http://$dom' to '$dom' in $(web_conf_path "$name") and run: systemctl reload caddy"
    else warn "Fix DNS, then run: certbot --$(ws) -d $dom -m $ADMIN_EMAIL --agree-tos --redirect"; fi
    return 0
  fi
  if [[ $(ws) == caddy ]]; then   # Caddy gets and renews the certificate on its own (ports 80 and 443 must be reachable)
    URL[$name]="https://${dom}"; ok "Caddy will issue the SSL certificate for $dom by itself"; return 0
  fi
  ensure_certbot
  if certbot --"$(ws)" -d "$dom" -m "$ADMIN_EMAIL" --agree-tos --no-eff-email --redirect --non-interactive >/dev/null 2>&1; then
    URL[$name]="https://${dom}"; ok "SSL issued for $dom"
  else
    warn "Let's Encrypt failed for $dom. Panel stays on http. Retry later with certbot."
  fi
}

php_dir_perms() { # DIR
  local d=$1
  chown -R "${WEBUSER}:${WEBUSER}" "$d"
  if [[ $FAMILY == rhel && $(getenforce 2>/dev/null || echo Disabled) == Enforcing ]]; then
    semanage fcontext -a -t httpd_sys_rw_content_t "${d}(/.*)?" 2>/dev/null || true
    restorecon -R "$d" || true
  fi
}

# Queue worker unit. Pterodactyl's own docs call it pteroq.service, so that is its name (Pelican: pelican-queue).
php_queue_unit() { # UNIT DIR
  local unit=$1 dir=$2
  cat > "/etc/systemd/system/${unit}.service" <<EOF
# ${unit} queue worker (managed by ${BRAND} installer)
[Unit]
Description=${unit} Queue Worker
After=${REDIS_SVC}.service

[Service]
User=${WEBUSER}
Group=${WEBUSER}
Restart=always
ExecStart=/usr/bin/php ${dir}/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; svc_on "$unit"
}
php_cron_and_queue() { # NAME DIR UNIT
  local name=$1 dir=$2 unit=${3:-$1-queue}
  echo "* * * * * ${WEBUSER} php ${dir}/artisan schedule:run >> /dev/null 2>&1" > "/etc/cron.d/mcdevs-${name}"
  php_queue_unit "$unit" "$dir"
}
queue_unit() { # KIND -> unit name of the queue worker that is installed (pteroq, or pteroq-queue from older installer runs)
  local k=$1 u
  if [[ $k == pterodactyl ]]; then
    for u in pteroq pteroq-queue; do [[ -f /etc/systemd/system/$u.service ]] && { echo "$u"; return 0; }; done
    echo pteroq
  else echo "${k}-queue"; fi
}

# ---------- panels ----------
install_pterodactyl() {
  local dir=/var/www/pterodactyl dom=${DOMAIN[pterodactyl]:-} dbpass adminpass
  info "Installing Pterodactyl Panel"
  install_php_stack
  dbpass=$(db_create panel pterodactyl)
  mkdir -p "$dir"; cd "$dir"
  curl -fsSL "$(release_url pterodactyl/panel panel.tar.gz)" | tar -xz   # newest stable (2.x)
  chmod -R 755 storage/* bootstrap/cache/
  [[ -f .env ]] || cp .env.example .env
  chown -R "${WEBUSER}:${WEBUSER}" "$dir"; chmod 600 .env   # composer/artisan run as the web user, never as root
  composer_in "$dir" install --no-dev --optimize-autoloader --no-interaction -q
  artisan pterodactyl key:generate --force -q
  web_vhost_php pterodactyl "$dir" "$dom"
  setup_ssl pterodactyl "$dom"
  artisan pterodactyl p:environment:setup --no-interaction --author="$ADMIN_EMAIL" --url="${URL[pterodactyl]}" --timezone="$TZ_NAME" \
    --cache=redis --session=redis --queue=redis --redis-host=127.0.0.1 --redis-pass=null --redis-port=6379 --settings-ui=true --telemetry=false >/dev/null   # v2 asks about anonymous telemetry; off by default, owner can enable it in the panel
  # written straight into .env (what p:environment:database does) so the DB password never appears in a process list
  set_env "$dir/.env" DB_HOST 127.0.0.1; set_env "$dir/.env" DB_PORT 3306; set_env "$dir/.env" DB_DATABASE panel
  set_env "$dir/.env" DB_USERNAME pterodactyl; set_env "$dir/.env" DB_PASSWORD "$dbpass"
  artisan pterodactyl migrate --seed --force >/dev/null
  adminpass=$MASTER_PASS
  create_user_php pterodactyl "$ADMIN_EMAIL" "$MASTER_USER" "$MASTER_FIRST" "$MASTER_LAST" "$adminpass" 1
  php_dir_perms "$dir"
  php_cron_and_queue pterodactyl "$dir" pteroq
  cred "== Pterodactyl Panel =="; cred "URL: ${URL[pterodactyl]}"; cred "Master admin: ${MASTER_USER} (${MASTER_FIRST} ${MASTER_LAST}, ${ADMIN_EMAIL})  password: $( ((MASTER_GENERATED)) && echo "$adminpass" || echo "the one you typed" )"; cred "DB: panel / pterodactyl / ${dbpass}"
  fw_web pterodactyl
  ok "Pterodactyl Panel ready: ${URL[pterodactyl]}"
}

install_pelican() {
  local dir=/var/www/pelican dom=${DOMAIN[pelican]:-} dbpass
  info "Installing Pelican Panel"
  install_php_stack
  dbpass=$(db_create pelican pelican)
  mkdir -p "$dir"; cd "$dir"
  curl -fsSL "$(release_url pelican-dev/panel panel.tar.gz)" | tar -xz
  chmod -R 755 storage/* bootstrap/cache/
  [[ -f .env ]] || cp .env.example .env
  chown -R "${WEBUSER}:${WEBUSER}" "$dir"; chmod 600 .env   # composer/artisan run as the web user, never as root
  composer_in "$dir" install --no-dev --optimize-autoloader --no-interaction -q
  artisan pelican key:generate --force -q
  web_vhost_php pelican "$dir" "$dom"
  setup_ssl pelican "$dom"
  php_dir_perms "$dir"
  php_cron_and_queue pelican "$dir"
  cred "== Pelican Panel =="; cred "Finish setup in the browser: ${URL[pelican]}/installer  (the installer creates the master admin; use email ${ADMIN_EMAIL}). Add more users later with: mcdevs-panel user add pelican";cred "DB (choose MariaDB/MySQL in the installer): host 127.0.0.1 port 3306 db pelican user pelican pass ${dbpass}"
  fw_web pelican
  ok "Pelican files ready. Open ${URL[pelican]}/installer to finish (create the admin there)."
}

install_wings_generic() { # NAME CONFDIR REPO
  local name=$1 confdir=$2 repo=$3
  info "Installing ${name}"
  install_docker
  mkdir -p "$confdir"
  curl -fsSL -o /usr/local/bin/wings "$(release_url "$repo" "wings_linux_${ARCH}")"
  chmod u+x /usr/local/bin/wings
  cat > "/etc/systemd/system/wings.service" <<EOF
# ${name} (managed by ${BRAND} installer)
[Unit]
Description=${name} Daemon
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
User=root
WorkingDirectory=${confdir}
LimitNOFILE=4096
PIDFile=/var/run/wings/daemon.pid
ExecStart=/usr/local/bin/wings
Restart=on-failure
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; systemctl enable wings >/dev/null 2>&1
  fw_add "${WINGS_PORT}/tcp" "${SFTP_PORT}/tcp"
  cred "== ${name} =="; cred "In the panel's node settings use: FQDN = ${SERVER_IP} (or a domain pointed at it), Daemon Port = ${WINGS_PORT}, SFTP Port = ${SFTP_PORT}"
  cred "Not started yet: create a Node in the panel, then run the auto-deploy command it shows, or paste config.yml into ${confdir}/config.yml, then: systemctl start wings"
  ok "${name} installed. Create the node in the panel, add config.yml, then: systemctl start wings"
}
install_wings()        { install_wings_generic "Pterodactyl Wings" /etc/pterodactyl pterodactyl/wings; }
install_pelican_wings(){ install_wings_generic "Pelican Wings" /etc/pelican pelican-dev/wings; }

crafty_set_port() { # HOME PYTHON PORT  (Crafty writes config.json on its first start)
  local f="$1/crafty-4/app/config/config.json" t=0
  while [[ ! -s $f && $t -lt 90 ]]; do sleep 2; t=$((t+2)); done
  local old
  old=$(sed -n 's/.*"https_port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$f" 2>/dev/null)
  # restart only after Crafty finished starting (database and first login come before the web server)
  while ! port_busy "${old:-8443}" && ((t < 240)); do sleep 2; t=$((t+2)); done
  if runuser -u crafty -- "$2" -c 'import json,sys
f,p=sys.argv[1],int(sys.argv[2])
d=json.load(open(f)); old=":%s"%d.get("https_port",8443); d["https_port"]=p
if d.get("base_url","").endswith(old): d["base_url"]=d["base_url"][:-len(old)]+":%d"%p
json.dump(d,open(f,"w"),indent=2)' "$f" "$3"; then systemctl restart crafty
  else die "Could not set Crafty's port: change https_port in $f, then: systemctl restart crafty"; fi
}
pufferpanel_set_port() { # PORT
  local f=/etc/pufferpanel/config.json
  command -v python3 >/dev/null 2>&1 || pkg_install python3
  python3 -I -c 'import json,sys
f,p=sys.argv[1],sys.argv[2]
d=json.load(open(f))
d.setdefault("web",{})["host"]="0.0.0.0:"+p
u="http://localhost:"+p
d.setdefault("panel",{}).setdefault("settings",{})["masterUrl"]=u
d.setdefault("daemon",{}).setdefault("auth",{})["url"]=u
json.dump(d,open(f,"w"),indent=2)' "$f" "$1" && systemctl restart pufferpanel \
    || die "Could not set PufferPanel's port: change web.host in $f, then: systemctl restart pufferpanel"
}

install_crafty() {
  local home=/var/opt/minecraft/crafty dom=${DOMAIN[crafty]:-} py=python3
  info "Installing Crafty Controller"
  if [[ $FAMILY == debian ]]; then pkg_install python3 python3-dev python3-pip python3-venv git gcc
  else pkg_install python3.11 python3.11-devel python3.11-pip git gcc; py=python3.11; fi
  id crafty >/dev/null 2>&1 || useradd -r -m -d "$home" -s /bin/bash crafty
  [[ -d $home/crafty-4/.git ]] || runuser -u crafty -- git clone --depth 1 https://gitlab.com/crafty-controller/crafty-4.git "$home/crafty-4"
  runuser -u crafty -- "$py" -m venv "$home/.venv"
  runuser -u crafty -- "$home/.venv/bin/pip" install --no-cache-dir -q -r "$home/crafty-4/requirements.txt"
  cat > /etc/systemd/system/crafty.service <<EOF
# Crafty Controller (managed by ${BRAND} installer)
[Unit]
Description=Crafty Controller
After=network.target

[Service]
Type=simple
User=crafty
WorkingDirectory=${home}/crafty-4
ExecStart=${home}/.venv/bin/python3 ${home}/crafty-4/main.py -d
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; svc_on crafty
  local f="$home/crafty-4/app/config/default-creds.txt" t=0
  while [[ ! -f $f && $t -lt 90 ]]; do sleep 2; t=$((t+2)); done
  cred "== Crafty Controller =="
  if [[ -n $dom ]]; then
    web_vhost_proxy crafty "$dom" "https://127.0.0.1:8443" "proxy_ssl_verify off;"; setup_ssl crafty "$dom"
    fw_web crafty
  else
    local port=${PORT[crafty]:-8443}
    [[ $port == 8443 ]] || crafty_set_port "$home" "$py" "$port"
    URL[crafty]="https://${SERVER_IP}:${port}"; fw_add "${port}/tcp"
  fi
  cred "URL: ${URL[crafty]}  (without a domain the self-signed certificate warning is normal)"
  cred "First login: see ${f} (change the password right away)"
  ok "Crafty Controller ready: ${URL[crafty]}"
}

install_pufferpanel() {
  local dom=${DOMAIN[pufferpanel]:-} pass; info "Installing PufferPanel"
  if [[ $FAMILY == debian ]]; then
    curl -fsSL https://packagecloud.io/install/repositories/pufferpanel/pufferpanel/script.deb.sh | bash >/dev/null
  else
    curl -fsSL https://packagecloud.io/install/repositories/pufferpanel/pufferpanel/script.rpm.sh | bash >/dev/null
  fi
  pkg_install pufferpanel
  svc_on pufferpanel
  if [[ -z $dom && ${PORT[pufferpanel]:-8080} != 8080 ]]; then pufferpanel_set_port "${PORT[pufferpanel]}"; fi
  pass=$MASTER_PASS
  pufferpanel user add --email "$ADMIN_EMAIL" --name "$MASTER_USER" --password "$pass" --admin >/dev/null 2>&1 \
    || warn "Could not create the master user automatically. Run: pufferpanel user add (it asks for the details)"
  cred "== PufferPanel =="
  if [[ -n $dom ]]; then
    web_vhost_proxy pufferpanel "$dom" "http://127.0.0.1:8080"; setup_ssl pufferpanel "$dom"; fw_web pufferpanel; fw_add 5657/tcp
  else
    URL[pufferpanel]="http://${SERVER_IP}:${PORT[pufferpanel]:-8080}"; fw_add "${PORT[pufferpanel]:-8080}/tcp" 5657/tcp
  fi
  cred "URL: ${URL[pufferpanel]}"; cred "Master admin: ${MASTER_USER} (${ADMIN_EMAIL})  password: $( ((MASTER_GENERATED)) && echo "$pass" || echo "the one you typed" )"
  ok "PufferPanel ready: ${URL[pufferpanel]}"
}

install_amp() {
  info "Installing AMP (CubeCoders). It asks for your licence key and admin details."
  if (( YES )) || [[ ! -r /dev/tty ]]; then
    warn "AMP's installer is interactive. Run it yourself after this script finishes:  bash <(curl -fsSL getamp.sh)"
    cred "== AMP =="; cred "Not installed (interactive). Run: bash <(curl -fsSL getamp.sh)"
    return 0
  fi
  bash <(curl -fsSL getamp.sh) </dev/tty
  fw_add 8080/tcp
  cred "== AMP =="; cred "URL: http://${SERVER_IP}:8080 (login created during AMP setup)"
  ok "AMP installer finished"
}

# ---------- backups + update command ----------
install_backup_job() {
  [[ $OPT_BACKUP == 1 ]] || return 0
  mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
  echo "30 3 * * * root ${SELF_PATH} backup >> /var/log/mcdevs-panel-backup.log 2>&1" > /etc/cron.d/mcdevs-backup
  echo "0 4 * * * root ${SELF_PATH} games-backup >> /var/log/mcdevs-panel-backup.log 2>&1" >> /etc/cron.d/mcdevs-backup
  ok "Daily backups -> ${BACKUP_DIR}: panel databases 03:30, game worlds 04:00 (7 kept)"
}

# Runs in a subshell so the restrictive umask never leaks into the rest of the installer.
do_backup() { ( umask 077; _do_backup ); }
_do_backup() {
  mkdir -p "$BACKUP_DIR" && chmod 700 "$BACKUP_DIR" || { warn "Backup failed: cannot prepare $BACKUP_DIR."; return 1; }
  # Every step is checked by hand (not left to "set -e", which is switched off inside "( ... ) || true"), because
  # uninstall deletes data right after this. Any failure returns 1 and the caller must stop.
  local ts tmp db f out; ts=$(date +%Y%m%d-%H%M%S); out="$BACKUP_DIR/panel-$ts.tar.gz"
  # Temp dir lives inside the root-only backup dir, not /tmp.
  tmp=$(mktemp -d "$BACKUP_DIR/.tmp.XXXXXX") && [[ -n $tmp && -d $tmp ]] || { warn "Backup failed: no temp dir."; return 1; }
  for db in panel pelican; do
    if command -v mysql >/dev/null 2>&1; then
      # Tell "database absent" apart from "could not check": a failed query aborts the backup.
      local found
      if ! found=$(mysql -u root -N -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$db'" 2>/dev/null); then
        rm -rf "$tmp"; warn "Backup failed: could not query MySQL for database $db."; return 1
      fi
      [[ -n $found ]] || continue
      if ! command -v mysqldump >/dev/null 2>&1 || ! mysqldump -u root --single-transaction "$db" > "$tmp/$db.sql" || [[ ! -s $tmp/$db.sql ]]; then
        rm -rf "$tmp"; warn "Backup failed: could not dump database $db."; return 1
      fi
    fi
  done
  for f in /var/www/pterodactyl/.env /var/www/pelican/.env /etc/pterodactyl/config.yml /etc/pelican/config.yml /etc/pufferpanel/config.json; do
    if [[ -f $f ]]; then
      mkdir -p "$tmp/files$(dirname "$f")" && cp "$f" "$tmp/files$f" || { rm -rf "$tmp"; warn "Backup failed: could not copy $f."; return 1; }
    fi
  done
  if ! tar -czf "$out" -C "$tmp" . || ! tar -tzf "$out" >/dev/null 2>&1; then
    rm -rf "$tmp" "$out"; warn "Backup failed: the archive could not be written or read back."; return 1
  fi
  rm -rf "$tmp"; chmod 600 "$out"
  find "$BACKUP_DIR" -name 'panel-*.tar.gz' -mtime +7 -delete
  ok "Backup written: $out"
}

update_php_panel() { # KIND(pterodactyl|pelican) DIR ASSET_REPO QUEUE_SERVICE
  local kind=$1 dir=$2 repo=$3 q=$4
  [[ -d $dir ]] || die "$dir not found. Is it installed?"
  do_backup || die "Backup failed, nothing was changed."
  local major="" url
  if [[ $kind == pterodactyl ]]; then
    # 1.x -> 2.0 is NOT an in-place update (unpacking 2.0 over 1.x leaves the panel offline): stay on the installed major.
    major=$(ptero_major "$dir"); [[ -n $major ]] || die "Cannot read the installed Pterodactyl version from $dir/config/app.php."
    if [[ $major == 1 ]]; then warn "Pterodactyl 2.x is out, but 1.x -> 2.0 is a separate step: run  mcdevs-panel migrate-v2 . Updating within 1.x only now."; fi
  fi
  url=$(release_url "$repo" panel.tar.gz "$major")
  cd "$dir"; artisan "$kind" down || true
  curl -fsSL "$url" | tar -xz
  chmod -R 755 storage/* bootstrap/cache
  chown -R "${WEBUSER}:${WEBUSER}" "$dir"   # everything below runs as the web user, never as root
  composer_in "$dir" install --no-dev --optimize-autoloader --no-interaction -q
  if [[ $kind == pelican ]]; then   # steps from pelican.dev/docs/panel/update
    artisan "$kind" storage:link || true; artisan "$kind" optimize:clear; artisan "$kind" filament:optimize || true
  else                              # steps from docs.pterodactyl.io/docs/panel/updating
    artisan "$kind" view:clear; artisan "$kind" config:clear
  fi
  artisan "$kind" migrate --seed --force
  artisan "$kind" queue:restart; systemctl restart "$q" || true; artisan "$kind" up
}

wings_repo() { # which Wings is installed: Pelican's unit file says "Pelican"
  if grep -qi pelican /etc/systemd/system/wings.service 2>/dev/null; then echo pelican-dev/wings; else echo pterodactyl/wings; fi
}

update_wings() {
  [[ -x /usr/local/bin/wings ]] || die "Wings is not installed."
  local repo tmp; repo=$(wings_repo); tmp=$(mktemp)
  info "Downloading ${repo} for ${ARCH}"
  curl -fsSL -o "$tmp" "$(release_url "$repo" "wings_linux_${ARCH}")"
  systemctl stop wings 2>/dev/null || true
  install -m 755 "$tmp" /usr/local/bin/wings; rm -f "$tmp"
  systemctl start wings 2>/dev/null || warn "Wings did not start (no config.yml yet?). Check: systemctl status wings"
}

update_one() { # NAME
  case $1 in
    pterodactyl)   update_php_panel pterodactyl /var/www/pterodactyl pterodactyl/panel "$(queue_unit pterodactyl)" ;;
    pelican)       update_php_panel pelican /var/www/pelican pelican-dev/panel pelican-queue ;;
    wings|pelican-wings) update_wings ;;
    crafty)        local h=/var/opt/minecraft/crafty; systemctl stop crafty; runuser -u crafty -- git -C "$h/crafty-4" pull -q; runuser -u crafty -- "$h/.venv/bin/pip" install -q -r "$h/crafty-4/requirements.txt"; systemctl start crafty ;;
    pufferpanel)   if [[ $FAMILY == debian ]]; then apt-get update -qq && apt-get install -y -qq --only-upgrade pufferpanel; else dnf upgrade -y -q pufferpanel; fi ;;
    amp)           warn "Update AMP from its own web panel (Instances > Update) or with: ampinstmgr upgradeall"; return 0 ;;
    *) die "Usage: mcdevs-panel update pterodactyl|pelican|wings|pelican-wings|crafty|pufferpanel|all" ;;
  esac
  ok "Updated $1"
}

do_update() {
  if [[ $SUBARG == all ]]; then
    detect_installed
    (( ${#INSTALLED[@]} )) || die "Nothing installed here."
    local p; for p in "${INSTALLED[@]}"; do update_one "$p"; done
  else
    update_one "$SUBARG"
  fi
}

# ---------- Pterodactyl 1.x -> 2.0 migration ----------
# Follows docs.pterodactyl.io/v2/upgrading/upgrading-from-v1. 2.0 goes into a NEW directory next to 1.x, the database is
# migrated, then the two directories are swapped. 1.x stays on disk as /var/www/pterodactyl-1.x so you can roll back.
# Up to the database migration every failure puts 1.x back online. After it, the panel stays in maintenance mode and the
# rollback commands are printed (an automatic DB restore would be too destructive to run unasked).
patch_web_assets() { # adds the 2.0 /assets/ rules to the panel's web server config if they are missing
  local conf bak root=/var/www/pterodactyl; conf=$(web_conf_path pterodactyl)
  if [[ ! -f $conf ]]; then warn "No $conf (panel not set up by this installer): add the /assets/ rules by hand: https://docs.pterodactyl.io/v2/panel/webserver-configuration"; return 0; fi
  case $(ws) in
    nginx)  grep -q 'location \^~ /assets/' "$conf" && return 0 ;;
    apache) grep -q 'public/assets' "$conf" && return 0 ;;
    caddy)  grep -q 'assets-dotfiles' "$conf" && return 0 ;;
  esac
  bak="$BACKUP_DIR/$(basename "$conf").$(date +%Y%m%d-%H%M%S)"; cp "$conf" "$bak" || { warn "Could not back up $conf, not touching it."; return 1; }
  case $(ws) in
    nginx)   # before every server block that runs PHP
      awk '/^[[:space:]]*location ~ \\\.php\$ \{/ { print "    location ^~ /assets/ {"; print "        location ~ /\\. { deny all; }"; print "        try_files $uri =404;"; print "    }"; print "" } { print }' "$bak" > "$conf" ;;
    apache)  # before every </VirtualHost> (certbot's HTTPS copy lives in a separate -le-ssl.conf: patched below)
      awk -v r="$root" '/<\/VirtualHost>/ { print "    <Directory \"" r "/public/assets\">"; print "        AllowOverride None"; print "        <FilesMatch \"\\.php$\">"; print "            SetHandler None"; print "        </FilesMatch>"; print "        <FilesMatch \"^\\.\">"; print "            Require all denied"; print "        </FilesMatch>"; print "    </Directory>" } { print }' "$bak" > "$conf" ;;
    caddy)
      awk '/^[[:space:]]*file_server[[:space:]]*$/ { print; print "    @assets-dotfiles path_regexp ^/assets/(.*/)?\\."; print "    respond @assets-dotfiles 403"; print "    @php not path /assets/*"; next } /^[[:space:]]*php_fastcgi / && !/@php/ { sub(/php_fastcgi /, "php_fastcgi @php ") } { print }' "$bak" > "$conf" ;;
  esac
  if [[ $(ws) == apache ]]; then   # the HTTPS twin certbot created
    local ssl="${conf%.conf}-le-ssl.conf"
    if [[ -f $ssl ]] && ! grep -q 'public/assets' "$ssl"; then
      cp "$ssl" "$bak.ssl"
      awk -v r="$root" '/<\/VirtualHost>/ { print "    <Directory \"" r "/public/assets\">"; print "        AllowOverride None"; print "        <FilesMatch \"\\.php$\">"; print "            SetHandler None"; print "        </FilesMatch>"; print "        <FilesMatch \"^\\.\">"; print "            Require all denied"; print "        </FilesMatch>"; print "    </Directory>" } { print }' "$bak.ssl" > "$ssl"
    fi
  fi
  if web_test; then web_reload; ok "Added the /assets/ rules to $conf"
  else
    cp "$bak" "$conf"; [[ -f $bak.ssl ]] && cp "$bak.ssl" "${conf%.conf}-le-ssl.conf"
    warn "$(web_svc) rejected the /assets/ rules, original config restored. Add them by hand: https://docs.pterodactyl.io/v2/panel/webserver-configuration"; return 1
  fi
}

do_migrate_v2() {
  local old=/var/www/pterodactyl new=/var/www/pterodactyl-2.0 keep=/var/www/pterodactyl-1.x
  local q ts tag db sql a
  [[ -f $old/artisan ]] || die "Pterodactyl is not installed in $old."
  [[ $(ptero_major "$old") == 1 ]] || die "The installed Pterodactyl is not 1.x, nothing to migrate."
  [[ ! -e $new && ! -e $keep ]] || die "$new or $keep is left over from an earlier run. Check it, then remove or rename it and try again."
  tag=$(latest_tag pterodactyl/panel 2); [[ -n $tag ]] || die "Could not find a stable 2.x release on GitHub (offline or rate limited?)."
  command -v php >/dev/null 2>&1 || die "php not found."
  php -r 'exit(version_compare(PHP_VERSION,"8.3.0",">=")?0:1);' \
    || die "Pterodactyl 2.x needs PHP 8.3+ (this server has $(php -r 'echo PHP_VERSION;')). Upgrade PHP first: https://docs.pterodactyl.io/v2/guides/configuration/php-upgrade"
  if ! php -m | grep -qix intl; then   # the 1.x guide never installed it, 2.x needs it
    info "Installing the PHP intl extension"
    if [[ $FAMILY == debian ]]; then pkg_install "php$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')-intl" >/dev/null || true; else pkg_install php-intl >/dev/null || true; fi
    php -m | grep -qix intl || die "Could not install the PHP intl extension. Install it, then run this again."
  fi
  db=$(as_web sed -n 's/^DB_DATABASE=//p' "$old/.env" | head -1 | tr -d "\"'"); db=${db:-panel}   # only the database NAME is read
  [[ $db =~ ^[A-Za-z0-9_]+$ ]] || die "Unexpected DB_DATABASE value in the panel's environment file."
  command -v mysqldump >/dev/null 2>&1 || die "mysqldump not found, cannot back up the database."
  warn "This replaces Pterodactyl 1.x with ${tag}. The panel is offline for a few minutes; game servers keep running."
  warn "1.x is kept in ${keep}. Wings does not need changes (1.13.2+ works with 2.0). Eggs: nests become tags, review them afterwards."
  if (( ! YES )); then ask a "Type migrate to continue" ""; [[ $a == migrate ]] || die "Cancelled."; fi
  do_backup || die "Backup failed, nothing was changed."
  q=$(queue_unit pterodactyl)
  ts=$(date +%Y%m%d-%H%M%S); sql="$BACKUP_DIR/ptero-1x-$ts.sql"

  early() { # failure before the database is touched: remove the half-built 2.0 and bring 1.x back online
    rm -rf "$new"; artisan pterodactyl up || true; systemctl start "$q" || true
    die "$1 Nothing was changed, Pterodactyl 1.x is back online."
  }
  na() { ( cd "$new" && as_web php artisan "$@" ); }   # artisan inside the new 2.0 directory

  info "Maintenance mode on, queue worker stopped"
  artisan pterodactyl down || true; systemctl stop "$q" 2>/dev/null || true
  ( umask 077; mysqldump -u root --single-transaction --routines --triggers "$db" > "$sql" ) && [[ -s $sql ]] || { rm -f "$sql"; early "Database dump failed."; }
  ok "Database dump: $sql   (also keep a copy of $old/.env off the server: it holds your APP_KEY)"

  info "Downloading Pterodactyl ${tag}"
  mkdir "$new" || early "Could not create $new."
  curl -fsSL "https://github.com/pterodactyl/panel/releases/download/${tag}/panel.tar.gz" | tar -xz -C "$new" || early "Download failed."
  [[ $(ptero_major "$new") == 2 ]] || early "The downloaded archive is not a 2.x release."
  # Read as the web user, not root: the old directory is writable by it, so a symlink planted there must not make root copy some other file.
  # Same APP_KEY: never run key:generate on an existing panel.
  rm -f "$new/.env"; ( umask 077; as_web cat "$old/.env" > "$new/.env" ) && [[ -s $new/.env ]] || early "Could not copy the environment file."
  chmod 600 "$new/.env"; chmod -R 755 "$new"/storage/* "$new"/bootstrap/cache
  chown -R "${WEBUSER}:${WEBUSER}" "$new"
  info "Installing PHP dependencies"
  composer_in "$new" install --no-dev --optimize-autoloader --no-interaction -q || early "composer install failed."
  composer_in "$new" check-platform-reqs --no-dev >/dev/null 2>&1 || early "A PHP extension needed by 2.0 is missing (run: composer check-platform-reqs --no-dev in $new)."

  info "Migrating the database"
  na down || true
  if ! na migrate --force; then
    # A missing 1.x migration stops before anything changes; a failure halfway does not. Do not guess: stay offline and say how to go back.
    warn "Database migration failed. If it says a 1.x migration is missing, nothing changed: run 'mcdevs-panel update pterodactyl' (latest 1.x), then try again."
    die "Panel left in maintenance mode. To go back to 1.x: rm -rf $new; mysql -e 'DROP DATABASE $db; CREATE DATABASE $db;'; mysql $db < $sql; then in $old run: php artisan up; systemctl start $q"
  fi
  na db:seed --force >/dev/null 2>&1 || warn "Could not update the default eggs (optional). Run later: php artisan db:seed --force"

  info "Switching to 2.0"
  mv "$old" "$keep" || die "Could not move $old. Panel left in maintenance mode, database already migrated: see the rollback steps in the docs."
  mv "$new" "$old" || { mv "$keep" "$old"; die "Could not move the new panel into place, 1.x restored to $old. Database is already migrated: restore $sql before bringing it online."; }
  patch_web_assets || true
  # A panel set up by hand may have no queue worker (or one the installer does not know): make sure pteroq.service exists.
  if ! systemctl cat "$q" >/dev/null 2>&1; then q=pteroq; php_queue_unit "$q" "$old"; ok "Created $q.service (queue worker)"; fi
  artisan pterodactyl optimize:clear || true
  systemctl restart "$FPM_SVC" 2>/dev/null || warn "Could not restart $FPM_SVC. Restart your PHP-FPM service."
  systemctl start "$q" || warn "Could not start $q."
  artisan pterodactyl up
  ok "Pterodactyl is now ${tag}."
  info "1.x files kept in $keep, DB dump $sql. Roll back with the steps at https://docs.pterodactyl.io/v2/upgrading/upgrading-from-v1#rolling-back"
}

# ---------- detect what is installed ----------
INSTALLED=()
is_inst() { # is_inst NAME
  case $1 in
    pterodactyl)   [[ -f /var/www/pterodactyl/artisan ]] ;;
    pelican)       [[ -f /var/www/pelican/artisan ]] ;;
    wings)         [[ -x /usr/local/bin/wings ]] && ! grep -qi pelican /etc/systemd/system/wings.service 2>/dev/null ;;
    pelican-wings) [[ -x /usr/local/bin/wings ]] && grep -qi pelican /etc/systemd/system/wings.service 2>/dev/null ;;
    crafty)        [[ -d /var/opt/minecraft/crafty/crafty-4 ]] ;;
    pufferpanel)   command -v pufferpanel >/dev/null 2>&1 ;;
    amp)           command -v ampinstmgr >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}
detect_installed() {
  INSTALLED=(); local e n
  for e in "${LABELS[@]}"; do n=${e%%|*}; if is_inst "$n"; then INSTALLED+=("$n"); fi; done
}
svc_state() { # coloured: green = active, red = anything else (inactive, failed, not installed)
  local s; s=$(systemctl is-active "$1" 2>/dev/null || true); s=${s:-unknown}
  if [[ $s == active ]]; then printf '%s%s%s' "$CG" "$s" "$C0"; else printf '%s%s%s' "$CR" "$s" "$C0"; fi
}

show_status() {
  detect_installed
  echo; echo "${CW}Installed on this server${C0}"
  local g; for g in $(game_names); do printf '  %-14s %s\n' "$g" "game:$(svc_state "mcdevs-$g")"; done
  if (( ! ${#INSTALLED[@]} )); then [[ -n $(game_names) ]] || echo "  nothing detected (nothing from this installer)"; return 0; fi
  local p st
  for p in "${INSTALLED[@]}"; do
    case $p in
      pterodactyl)   st="queue:$(svc_state "$(queue_unit pterodactyl)")" ;;
      pelican)       st="queue:$(svc_state pelican-queue)" ;;
      wings|pelican-wings) st="wings:$(svc_state wings)" ;;
      crafty)        st="crafty:$(svc_state crafty)" ;;
      pufferpanel)   st="pufferpanel:$(svc_state pufferpanel)" ;;
      amp)           st="ampinstmgr present" ;;
    esac
    printf '  %-14s %s\n' "$p" "$st"   # %s (not %b) so colour codes inside $st pass through untouched
  done
  echo "  shared:        $(web_svc):$(svc_state "$(web_svc)") db:$(svc_state "$MARIA_SVC") redis:$(svc_state "$REDIS_SVC") docker:$(svc_state docker)"
}

# ---------- user management (commands from docs.pterodactyl.io / pelican.dev artisan pages) ----------
php_dir() { case $1 in pterodactyl) echo /var/www/pterodactyl ;; pelican) echo /var/www/pelican ;; *) return 1 ;; esac; }
# setsid detaches the web-user process from root's terminal, so it cannot push keystrokes into root's shell (TIOCSTI)
as_web() { runuser -u "$WEBUSER" -- setsid --wait "$@"; }
set_env() { # set_env FILE KEY VALUE  -> sets KEY=VALUE in a .env file; the value travels in the environment, never in argv
  # The whole edit runs as the web user (who owns .env), never as root, so a symlink planted in the panel folder cannot
  # make root overwrite another file.
  MC_K=$2 MC_V=$3 as_web sh -c '
    f=$1; t=$(mktemp "$f.XXXXXX") || exit 1
    awk '\''BEGIN{k=ENVIRON["MC_K"]; v=ENVIRON["MC_V"]; d=0}
      index($0, k "=")==1 {print k "=" v; d=1; next} {print}
      END{if(!d) print k "=" v}'\'' "$f" > "$t" && chmod 600 "$t" && mv -f "$t" "$f"' _ "$1"
}
artisan() { local d; d=$(php_dir "$1"); shift; ( cd "$d" && as_web php artisan "$@" ); }

pick_target() { # pick_target PANEL...   -> sets TARGET (uses SUBARG2 if it names one of them)
  local c=() p; for p in "$@"; do is_inst "$p" && c+=("$p"); done
  (( ${#c[@]} )) || die "None of these is installed here: $*"
  if [[ -n $SUBARG2 && " ${c[*]} " == *" $SUBARG2 "* ]]; then TARGET=$SUBARG2
  elif (( ${#c[@]} == 1 )); then TARGET=${c[0]}
  else ask TARGET "Which panel? (${c[*]})" "${c[0]}"; [[ " ${c[*]} " == *" $TARGET "* ]] || die "Invalid panel: $TARGET"; fi
}

# direct DB access through the panel's own Laravel bootstrap. Values travel in the environment, never in the code.
# Neither panel ships an artisan command to change a password or email (confirmed in their docs), so this is the only CLI route.
php_db() { # php_db PANEL ACTION  (MC_IDENT = email/username; MC_VALUE = new value, sent over stdin so it never shows in "ps")
  local d; d=$(php_dir "$1")
  printf '%s' "${MC_VALUE:-}" | as_web env -u MC_VALUE MC_DIR="$d" MC_ACTION="$2" MC_IDENT="${MC_IDENT:-}" php -r '
    chdir(getenv("MC_DIR"));
    require "vendor/autoload.php";
    $app = require "bootstrap/app.php";
    $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
    $db = Illuminate\Support\Facades\DB::table("users");
    $a = getenv("MC_ACTION");
    if ($a === "list") { foreach ($db->orderBy("id")->get(["id","username","email"]) as $u) { echo $u->id . "  " . $u->username . "  " . $u->email . "\n"; } exit(0); }
    $q = Illuminate\Support\Facades\DB::table("users")->where("email", getenv("MC_IDENT"))->orWhere("username", getenv("MC_IDENT"));
    if ($q->count() !== 1) { fwrite(STDERR, "Exactly one user must match that email/username.\n"); exit(2); }
    $v = file_get_contents("php://stdin");
    if ($a === "password") { $q->update(["password" => Illuminate\Support\Facades\Hash::make($v)]); }
    elseif ($a === "email") { $q->update(["email" => $v]); }
    else { exit(3); }
    echo "done\n";'
}

composer_in() { # composer_in DIR ARGS...  runs Composer as the web user (never root) with its own cache dir
  local d=$1; shift
  install -d -o "$WEBUSER" -g "$WEBUSER" /var/cache/mcdevs-composer
  ( cd "$d" && as_web env COMPOSER_HOME=/var/cache/mcdevs-composer composer "$@" )
}

create_user_php() { # create_user_php KIND EMAIL USERNAME FIRST LAST PASSWORD ADMIN(0|1)
  # p:user:make only takes the password as an argument, which "ps" would show. So the account is made with --no-password
  # (the panel gives it a random one nobody knows) and the real password is set straight away over stdin.
  # If that second step fails, the half-made account is deleted again.
  local kind=$1 email=$2 user=$3 first=$4 last=$5 pass=$6 adm=$7
  local args=(p:user:make --no-interaction --email="$email" --username="$user" --no-password --admin="$adm")
  [[ $kind == pterodactyl ]] && args+=(--name-first="$first" --name-last="$last")
  artisan "$kind" "${args[@]}" >/dev/null || return 1
  if ! MC_IDENT=$email MC_VALUE=$pass php_db "$kind" password >/dev/null; then
    artisan "$kind" p:user:delete --user="$email" --no-interaction >/dev/null 2>&1 || true
    return 1
  fi
}

user_add() {
  pick_target pterodactyl pelican pufferpanel
  if [[ $TARGET == pufferpanel ]]; then info "PufferPanel asks for the details itself:"; pufferpanel user add; return 0; fi
  local email user first="" last="" adm pass gen=0 a
  ask email "Email" ""; [[ $email == ?*@?*.?* ]] || die "That is not a valid email."
  ask user "Username" "${email%%@*}"; [[ $user =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || die "Username may only use letters, digits, . _ - (max 64)."
  if [[ $TARGET == pterodactyl ]]; then
    ask first "First name" "User"; ask last "Last name" "Account"
    [[ $first$last != *[\"\\\$\`]* ]] || die "Names cannot contain quotes, backslashes, \$ or backticks."
  fi
  ask a "Administrator with full access? (y/n)" "n"; [[ $a =~ ^[Yy] ]] && adm=1 || adm=0
  ask_secret pass "Password (min 8 characters)"
  if [[ -z $pass ]]; then pass=$(rand_pass); gen=1; fi
  (( ${#pass} >= 8 )) || die "The password must be at least 8 characters."
  if create_user_php "$TARGET" "$email" "$user" "$first" "$last" "$pass" "$adm"; then
    ok "User '$user' created on $TARGET (admin: $([[ $adm == 1 ]] && echo yes || echo no))"
    (( gen )) && echo "  Generated password: $pass   (shown once, copy it now)"
  else
    warn "Automatic creation failed. Starting the panel's own prompt instead:"
    artisan "$TARGET" p:user:make
  fi
}

user_list() { pick_target pterodactyl pelican; MC_IDENT="" php_db "$TARGET" list; }

user_password() {
  pick_target pterodactyl pelican
  local who pass gen=0
  ask who "Email or username of the user" ""; [[ -n $who ]] || die "No user given."
  ask_secret pass "New password (min 8 characters)"
  if [[ -z $pass ]]; then pass=$(rand_pass); gen=1; fi
  (( ${#pass} >= 8 )) || die "The password must be at least 8 characters."
  MC_IDENT=$who MC_VALUE=$pass php_db "$TARGET" password >/dev/null || die "Password not changed."
  ok "Password changed for '$who'"; (( gen )) && echo "  Generated password: $pass   (shown once, copy it now)"
  return 0
}

user_email() {
  pick_target pterodactyl pelican
  local who new
  ask who "Current email or username" ""; ask new "New email" ""
  [[ -n $who && $new == ?*@?*.?* ]] || die "Need a user and a valid new email."
  MC_IDENT=$who MC_VALUE=$new php_db "$TARGET" email >/dev/null || die "Email not changed."
  ok "Email of '$who' is now $new"
}

user_delete() {
  pick_target pterodactyl pelican
  local who; ask who "Email or username to delete" ""; [[ -n $who ]] || die "No user given."
  artisan "$TARGET" p:user:delete --user="$who"
}

user_2fa() {
  pick_target pterodactyl pelican
  local who; ask who "Email of the user to switch 2FA off for" ""; [[ -n $who ]] || die "No email given."
  artisan "$TARGET" p:user:disable2fa --email="$who"
}

do_user() {
  case $SUBARG in
    add) user_add ;; list) user_list ;; password) user_password ;; email) user_email ;;
    delete) user_delete ;; 2fa) user_2fa ;;
    *) die "Usage: mcdevs-panel user add|delete|password|email|2fa|list [pterodactyl|pelican]" ;;
  esac
}

# ---------- uninstall ----------
# Removes ONE panel. Shared software (Nginx, PHP, MariaDB, Redis, Docker, Java, certificates, firewall rules) is left alone
# because other panels or your own sites may use it. Game-server data is kept unless you type DELETE DATA.
rm_unit() { # rm_unit SERVICE  -> stop, disable and delete its systemd unit
  systemctl disable --now "$1" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/$1.service"; systemctl daemon-reload
}
rm_vhost() { # rm_vhost NAME -> removes the web server site, only reloads if the remaining config is still valid
  local f port=""; f=$(web_conf_path "$1")
  [[ -f $f ]] || return 0
  [[ $(ws) == apache ]] && port=$(sed -n 's/^<VirtualHost \*:\([0-9]*\)>.*/\1/p' "$f" | head -1)
  if [[ $(ws) == apache ]]; then   # also drops the HTTPS twin that certbot adds (mcdevs-NAME-le-ssl)
    a2dissite "mcdevs-$1" "mcdevs-$1-le-ssl" >/dev/null 2>&1 || true
    rm -f "$f" "/etc/apache2/sites-available/mcdevs-$1-le-ssl.conf"
    if [[ -n $port && $port != 80 ]] && ! grep -qs "<VirtualHost \*:$port>" /etc/apache2/sites-available/mcdevs-*.conf; then
      a2disconf "mcdevs-listen-$port" >/dev/null 2>&1 || true; rm -f "/etc/apache2/conf-available/mcdevs-listen-$port.conf"
    fi
  else rm -f "$f"; fi
  if web_test; then systemctl reload "$(web_svc)" >/dev/null 2>&1 || true; else warn "$(web_svc) config test failed after removing $1: check it manually."; fi
}
drop_db() { # drop_db DB USER
  command -v mysql >/dev/null 2>&1 || return 0
  mysql -u root >/dev/null 2>&1 <<SQL || warn "Could not drop database $1."
DROP DATABASE IF EXISTS \`$1\`;
DROP USER IF EXISTS '$2'@'127.0.0.1';
FLUSH PRIVILEGES;
SQL
}
do_uninstall() { # mcdevs-panel uninstall <panel>
  pick_target pterodactyl wings pelican pelican-wings crafty pufferpanel amp
  local p=$TARGET a purge=0 data=() d ts; ts=$(date +%Y%m%d-%H%M%S)
  if [[ $p == amp ]]; then
    warn "AMP has its own instance manager and licence, so it is not removed automatically."
    echo "  Stop and delete instances with:  ampinstmgr   (see https://github.com/CubeCoders/AMP/wiki)"; return 0
  fi
  case $p in
    wings)         data=(/var/lib/pterodactyl) ;;
    pelican-wings) data=(/var/lib/pelican) ;;
    pufferpanel)   data=(/var/lib/pufferpanel /etc/pufferpanel) ;;
    crafty)        data=(/var/opt/minecraft/crafty) ;;
  esac
  warn "This removes ${p} from this server."
  case $p in
    pterodactyl|pelican) echo "  Deletes: the panel files, its database, its web server site, cron job and queue service. A backup is taken first." ;;
    wings|pelican-wings) echo "  Deletes: the Wings program, its service and its config. Running game-server containers are NOT touched." ;;
    crafty)              echo "  Deletes: the Crafty service. Its folder (servers, backups) is moved aside, not deleted." ;;
    pufferpanel)         echo "  Deletes: the PufferPanel package and service. Its data and config are kept." ;;
  esac
  ask a "Type the panel name ($p) to confirm" ""
  [[ $a == "$p" ]] || die "Cancelled (nothing was removed)."
  if (( ${#data[@]} )); then
    for d in "${data[@]}"; do [[ -e $d ]] && echo "  Game/panel data found: $d ($(du -sh "$d" 2>/dev/null | cut -f1))"; done
    if (( ! YES )) && [[ -r /dev/tty ]]; then
      ask a "To also DELETE that data type DELETE DATA, otherwise just press Enter to keep it" ""
      [[ $a == "DELETE DATA" ]] && purge=1
    fi
  fi
  do_backup || die "Backup failed, nothing was changed."
  case $p in
    pterodactyl|pelican)
      rm_unit "$(queue_unit "$p")"; [[ $p == pterodactyl ]] && rm_unit pteroq-queue   # older installer runs used pteroq-queue
      rm -f "/etc/cron.d/mcdevs-${p}" /etc/cron.d/mcdevs-pteroq; rm_vhost "$p"
      if [[ $p == pterodactyl ]]; then drop_db panel pterodactyl; else drop_db pelican pelican; fi
      [[ -d /var/www/$p && -f /var/www/$p/artisan ]] && rm -rf "/var/www/${p:?}" ;;
    wings|pelican-wings)
      rm_unit wings; rm -f /usr/local/bin/wings
      [[ $p == wings ]] && rm -rf /etc/pterodactyl || rm -rf /etc/pelican ;;
    crafty)
      rm_unit crafty; rm_vhost crafty
      if (( purge )); then rm -rf /var/opt/minecraft/crafty; else mv /var/opt/minecraft/crafty "/var/opt/minecraft/crafty.removed-$ts"; ok "Crafty folder kept at /var/opt/minecraft/crafty.removed-$ts"; fi ;;
    pufferpanel)
      systemctl disable --now pufferpanel >/dev/null 2>&1 || true
      rm_vhost pufferpanel
      if [[ $FAMILY == debian ]]; then DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq pufferpanel >/dev/null; else dnf remove -y -q pufferpanel >/dev/null; fi ;;
  esac
  if (( purge )); then
    for d in "${data[@]}"; do [[ -e $d && $d != / ]] && rm -rf "$d"; done
    [[ $p == pufferpanel ]] || true
    ok "Data deleted."
  fi
  ok "${p} removed. Left in place: the web server, PHP, MariaDB, Redis, Docker, Java, SSL certificates, firewall rules and /root/mcdevs-panel-credentials.txt."
  [[ $p == wings || $p == pelican-wings ]] && echo "  Game servers started by Wings may still be running as Docker containers: docker ps"
  return 0
}

do_uninstall_script() { # mcdevs-panel uninstall script -> removes this tool only, never the panels
  local a purge=0
  detect_installed
  warn "This removes the ${BRAND} installer: the mcdevs-panel command, its daily backup job and its logs."
  if (( ${#INSTALLED[@]} )); then
    echo "  These stay installed and running: ${INSTALLED[*]}  (to remove one, use 'uninstall <panel>' first)"
    echo "  Daily automatic backups will stop."
  fi
  [[ -z $(game_names) ]] || echo "  Game servers stay installed and running: $(game_names | tr '\n' ' ')(their backups stop too)"
  ask a "Type uninstall to confirm" ""
  [[ $a == uninstall ]] || die "Cancelled (nothing was removed)."
  ask a "To also DELETE all backups and the saved logins ($BACKUP_DIR, $CRED) type DELETE DATA, otherwise press Enter" ""
  [[ $a == "DELETE DATA" ]] && purge=1
  rm -f "$SELF_PATH" /etc/cron.d/mcdevs-backup "$LOG" /var/log/mcdevs-panel-backup.log
  rm -rf /var/cache/mcdevs-composer
  if (( purge )); then rm -rf "${BACKUP_DIR:?}"; rm -f "$CRED"; ok "Backups and saved logins deleted."
  else echo "  Kept: $BACKUP_DIR and $CRED"; fi
  ok "Installer removed. SSL renewal and the panels' own services were left alone."
}

# Pelican's own plugin system (pelican.dev/docs/panel/advanced/plugins). The docs call it "still in development".
# Pterodactyl has no official plugins (its themes/addons come from the third-party Blueprint framework), so it is not offered here.
do_plugin() { # mcdevs-panel plugin list|install|update|disable|uninstall [id]
  is_inst pelican || die "Plugins are only supported for Pelican, and it is not installed here."
  local act=${SUBARG:-list} id=${SUBARG2:-} a
  [[ -z $id || $id =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || die "Invalid plugin id: $id"
  case $act in
    list) artisan pelican p:plugin:list; return 0 ;;
    install|update|disable|uninstall) ;;
    *) die "Usage: mcdevs-panel plugin list|install|update|disable|uninstall [plugin-id]" ;;
  esac
  warn "Plugins are third-party code that runs inside the panel and can read its database and .env. Install only plugins you trust."
  ask a "Take a backup first and continue? (y/n)" "y"; [[ $a =~ ^[Yy] ]] || die "Cancelled."
  do_backup || die "Backup failed, nothing was changed."
  artisan pelican "p:plugin:${act}" ${id:+"$id"}
  pgrep -f 'queue:work' >/dev/null || warn "Install/update/uninstall run as background jobs: make sure the queue worker is running (mcdevs-panel status)."
}

# ---------- menu when something is already installed ----------
manage_menu() {
  local c
  while true; do
    show_status
    cat <<EOF

${CW}What do you want to do?${C0}
  1) Add a user
  2) Change a user's password
  3) Change a user's email
  4) Delete a user
  5) Turn off a user's 2FA
  6) List users
  7) Update a panel / Wings
  8) Back up now (panel databases + game worlds)
  g) Game servers (start, stop, logs, backup, restore)
  9) Install another panel
  p) Pelican plugins
  m) Migrate Pterodactyl 1.x to 2.x
  u) Uninstall a panel
  x) Uninstall this script (mcdevs-panel)
  0) Quit
EOF
    ask c "Choice" "0"
    SUBARG2=""
    case $c in
      1) SUBARG=add; ( do_user ) || true ;;
      2) SUBARG=password; ( do_user ) || true ;;
      3) SUBARG=email; ( do_user ) || true ;;
      4) SUBARG=delete; ( do_user ) || true ;;
      5) SUBARG=2fa; ( do_user ) || true ;;
      6) SUBARG=list; ( do_user ) || true ;;
      7) ask SUBARG "Update which? (${INSTALLED[*]} all)" "all"; ( do_update ) || true ;;
      8) ( do_backup ) || true; ( games_backup all ) || true ;;
      g|G) ask SUBARG "Action (list start stop restart logs console update backup restore addmod)" "list"
           [[ $SUBARG == list ]] || ask SUBARG2 "Server name" "$(game_names | head -1)"
           case $SUBARG in console|restore|addmod) ask SUBARG3 "Command / backup file / jar link" "" ;; esac
           ( do_game ) || true ;;
      9) return 1 ;;
      p|P) ask SUBARG "Action (list install update disable uninstall)" "list"; ( do_plugin ) || true ;;
      m|M) ( do_migrate_v2 ) || true ;;
      u|U) SUBARG=""; ( do_uninstall ) || true ;;
      x|X) ( do_uninstall_script ) && return 0 ;;
      *) return 0 ;;
    esac
    (( YES )) && return 0
    [[ -r /dev/tty ]] || return 0
    echo
  done
}

install_self() { # make 'mcdevs-panel' available even when started with: bash <(curl ...)
  if [[ -n $SELF_SRC && -f $SELF_SRC && $SELF_SRC != "$SELF_PATH" ]]; then install -m 755 "$SELF_SRC" "$SELF_PATH" 2>/dev/null && return 0; fi
  [[ -x $SELF_PATH ]] || { curl -fsSL "$SELF_URL" -o "$SELF_PATH" 2>/dev/null && chmod 755 "$SELF_PATH" || warn "Could not install the mcdevs-panel command."; }
}

self_update() {
  local tmp; tmp=$(mktemp)
  curl -fsSL "$SELF_URL" -o "$tmp"; bash -n "$tmp" || die "Downloaded script has a syntax error, keeping the old one."
  install -m 755 "$tmp" "$SELF_PATH"; rm -f "$tmp"; ok "mcdevs-panel updated"
}

# ---------- summary ----------
summary() {
  echo
  printf '%s%s - install finished%s\n' "$CG$CW" "$BRAND" "$C0"
  echo "------------------------------------------------------------"
  local p; for p in $PANELS; do
    case $p in
      pterodactyl) echo "Pterodactyl Panel : ${URL[pterodactyl]}" ;;
      pelican)     echo "Pelican Panel     : ${URL[pelican]}/installer  (finish setup here)" ;;
      wings|pelican-wings) echo "Wings             : installed. Node settings: ${SERVER_IP}, Daemon Port ${WINGS_PORT}, SFTP Port ${SFTP_PORT}; start it after adding config.yml" ;;
      crafty)      echo "Crafty Controller : ${URL[crafty]}" ;;
      pufferpanel) echo "PufferPanel       : ${URL[pufferpanel]}" ;;
      amp)         echo "AMP               : see AMP installer output" ;;
    esac
  done
  echo "------------------------------------------------------------"
  echo "Logins and DB passwords: $CRED  (root only, delete after saving them)"
  echo "Install log:             $LOG"
  [[ -x $SELF_PATH ]] && echo "Manage later:            mcdevs-panel   (users, updates, backups, status)"
  return 0
}

# ---------- VPS packages + game servers ----------
# quick  = one game server, firewall, open ports, SSH security
# secure = quick + restart on crash/reboot, scheduled backups, basic config
# panel  = Pterodactyl + Wings + SSL, node set up, handover guide
PACKAGE=""; GAME=""; GNAME=""; GVER=""; GRAM=""; EULA=0; GSLT=${MCDEVS_GSLT:-}; FIVEM_KEY=${MCDEVS_FIVEM_KEY:-}
GPASS=${MCDEVS_SERVER_PASS:-}; MODS=""; SSH_KEYS_ONLY=""
GAME_USER=""   # set per server by game_user: one server's user cannot touch another's files
GAME_HOMES=/opt/mcdevs/home
GAME_HOME=""
GAME_ROOT=/opt/mcdevs/servers
GAME_CONF=/etc/mcdevs/games
GAME_BACKUPS="$BACKUP_DIR/games"
STEAMCMD_DIR=""
HANDOVER=/root/mcdevs-handover.md
UA="mcdevs-installer/$SCRIPT_VERSION"
GAMES="paper folia purpur spigot bukkit fabric forge neoforge velocity bungeecord rust palworld fivem valheim cs2"

is_mc()    { [[ " paper folia purpur spigot bukkit fabric forge neoforge velocity bungeecord " == *" $1 "* ]]; }
is_proxy() { [[ $1 == velocity || $1 == bungeecord ]]; }
is_steam() { [[ " rust palworld valheim cs2 " == *" $1 "* ]]; }
game_names() { local f; for f in "$GAME_CONF"/*.conf; do [[ -f $f ]] && basename "$f" .conf; done; return 0; }
dl() { curl -fsSL --retry 3 -A "$UA" "$@"; }
jget() { dl "$1" | python3 -I -c "import json,sys;d=json.load(sys.stdin);print($2)"; }
game_user() { GAME_USER="mcg-$1"; GAME_HOME="$GAME_HOMES/$1"; STEAMCMD_DIR="$GAME_HOME/steamcmd"; }
as_game() { ( cd "${GDIR:-/}" && runuser -u "$GAME_USER" -- setsid --wait env HOME="$GAME_HOME" "$@" ); }
# root never writes inside a server folder (a link planted there would be followed): these two write as its user
gdl()  { local out=$1; shift; as_game curl -fsSL --retry 3 -A "$UA" -o "$out" "$@"; }   # gdl FILE URL
gput() { as_game bash -c 'umask 027; cat > "$1"' _ "$1"; }                               # ... | gput FILE

game_ports() { # GAME -> firewall ports it needs. RCON ports are never opened.
  case $1 in
    velocity)   echo "25565/tcp" ;;
    bungeecord) echo "25577/tcp" ;;   # BungeeCord's own default
    rust)       echo "28015/udp 28017/udp" ;;
    palworld)   echo "8211/udp" ;;
    valheim)    echo "2456/udp 2457/udp" ;;
    cs2)        echo "27015/tcp 27015/udp" ;;
    fivem)      echo "30120/tcp 30120/udp" ;;
    *)          echo "25565/tcp" ;;
  esac
}
game_ram_gb() { case $1 in palworld) echo 16 ;; rust) echo 12 ;; cs2|fivem|valheim) echo 4 ;; *) echo 2 ;; esac; }
game_disk_gb() { case $1 in cs2) echo 65 ;; rust) echo 20 ;; palworld|fivem) echo 12 ;; valheim) echo 5 ;; spigot|bukkit) echo 4 ;; *) echo 3 ;; esac; }

game_check() { # validate the choice BEFORE anything is installed
  local n i; if [[ -z $GAME ]]; then
    (( YES )) && die "--yes needs --game ($GAMES)."
    [[ -r /dev/tty ]] || die "No terminal. Use --game."
    echo "Which game server?" >/dev/tty; i=1; for n in $GAMES; do printf '  %2d) %s\n' "$i" "$n" >/dev/tty; i=$((i+1)); done
    ask n "Your choice" "1"; [[ $n =~ ^[1-9][0-9]?$ ]] || die "Invalid choice: $n"; GAME=$(cut -d' ' -f"$n" <<<"$GAMES")
  fi
  [[ " $GAMES " == *" $GAME "* ]] || die "Unknown game: $GAME. Supported: $GAMES"
  GNAME=${GNAME:-$GAME}
  [[ $GNAME =~ ^[a-z0-9][a-z0-9_-]{0,27}$ ]] || die "--name: lowercase letters, digits, - and _ only (max 28)."
  [[ ! -e $GAME_CONF/$GNAME.conf ]] || die "A server called '$GNAME' already exists. Pick another --name."
  [[ -z $GVER || $GVER =~ ^[A-Za-z0-9._-]{1,32}$ ]] || die "Invalid --game-version."
  if { is_steam "$GAME" || [[ $GAME == fivem ]]; } && [[ $ARCH != amd64 ]]; then die "$GAME only runs on x86_64 (this server is $ARCH)."; fi
  # also compare with installed servers: one that is stopped or still booting is not listening yet
  local p o; for o in $(game_names); do
    for p in $(game_ports "$GAME"); do
      [[ " $(game_ports "$(sed -n 's/^GAME=//p' "$GAME_CONF/$o.conf")") " != *" $p "* ]] || die "Server '$o' already uses port $p (one server per default port for now)."
    done
  done
  for p in $(game_ports "$GAME"); do
    ! port_busy "${p%/*}" || die "Port ${p%/*} is already in use. $GAME needs it (one server per default port for now)."
  done
  local free ram; free=$(df -BG --output=avail /opt 2>/dev/null | tail -1 | tr -dc '0-9')
  [[ -z $free ]] || (( free >= $(game_disk_gb "$GAME") )) || die "$GAME needs about $(game_disk_gb "$GAME") GB free on /opt, only ${free} GB is free."
  ram=$(awk '/^MemTotal/{printf "%d", ($2+524288)/1048576}' /proc/meminfo)
  (( ram >= $(game_ram_gb "$GAME") )) || warn "This server has ${ram} GB RAM, $GAME wants about $(game_ram_gb "$GAME") GB. It may crash or lag."
  if is_mc "$GAME" && ! is_proxy "$GAME"; then
    if (( ! EULA )); then
      (( YES )) && die "Minecraft needs --accept-eula (https://aka.ms/MinecraftEULA)."
      local a; ask a "Do you accept the Minecraft EULA https://aka.ms/MinecraftEULA ? (y/n)" "n"; [[ $a =~ ^[Yy] ]] || die "The Minecraft EULA must be accepted."; EULA=1
    fi
  fi
  if is_mc "$GAME" && [[ -z $GRAM ]]; then
    local d=$(( ram > 3 ? ram - 2 : 1 )); (( d > 12 )) && d=12; is_proxy "$GAME" && d=1
    ask GRAM "Memory for the server in GB" "$d"
  fi
  [[ -z $GRAM || $GRAM =~ ^[1-9][0-9]{0,2}$ ]] || die "--ram must be a whole number of GB."
  if [[ $GAME == fivem && -z $FIVEM_KEY ]]; then ask FIVEM_KEY "FiveM licence key (keymaster.fivem.net)" ""; [[ -n $FIVEM_KEY ]] || die "FiveM needs a licence key (--fivem-key or MCDEVS_FIVEM_KEY)."; fi
  [[ -z $FIVEM_KEY || $FIVEM_KEY =~ ^[A-Za-z0-9_]+$ ]] || die "The FiveM key has unexpected characters."
  if [[ $GAME == cs2 && -z $GSLT ]]; then ask GSLT "Steam game server login token (steamcommunity.com/dev/managegameservers)" ""; [[ -n $GSLT ]] || die "A public CS2 server needs a token (--gslt or MCDEVS_GSLT)."; fi
  [[ -z $GSLT || $GSLT =~ ^[A-Za-z0-9]+$ ]] || die "The Steam token has unexpected characters."
  if [[ $GAME == valheim || $GAME == rust || $GAME == palworld ]]; then
    [[ -n $GPASS ]] || { [[ $GAME == valheim ]] && ask_secret GPASS "Server password (min 5 characters)" || true; }
    [[ -n $GPASS ]] || GPASS=$(rand_hex | cut -c1-16)   # valheim: join password; rust/palworld: admin password
    [[ $GPASS =~ ^[A-Za-z0-9_.-]{5,64}$ ]] || die "Server password: 5-64 characters, letters, digits, . _ - only."
  fi
}

install_game_java() { # MAJOR -> sets JAVA_BIN. Temurin first (it has Java 25, most distros do not)
  local v=$1
  if [[ $FAMILY == debian ]]; then
    OPT_JAVA=$v; install_java
  else
    printf '[adoptium]\nname=Adoptium\nbaseurl=https://packages.adoptium.net/artifactory/rpm/rhel/$releasever/$basearch\nenabled=1\ngpgcheck=1\ngpgkey=https://packages.adoptium.net/artifactory/api/gpg/key/public\n' > /etc/yum.repos.d/adoptium.repo
    pkg_install "temurin-${v}-jdk"
  fi
  JAVA_BIN=$(ls -d /usr/lib/jvm/*-"${v}"-*/bin/java /usr/lib/jvm/*temurin*"${v}"*/bin/java /usr/lib/jvm/*-"${v}".*/bin/java 2>/dev/null | head -1 || true)
  [[ -x $JAVA_BIN ]] || die "Java $v was not installed. $GAME cannot run without it."
}

mc_java_for() { # MC_VERSION -> Java major that Mojang's manifest asks for
  local u; u=$(dl https://piston-meta.mojang.com/mc/game/version_manifest_v2.json | python3 -I -c 'import json,sys
for v in json.load(sys.stdin)["versions"]:
    if v["id"]==sys.argv[1]: print(v["url"])' "$1")
  [[ -n $u ]] || die "Minecraft version $1 does not exist."
  jget "$u" 'd.get("javaVersion",{}).get("majorVersion",8)'
}
mc_latest() { jget https://piston-meta.mojang.com/mc/game/version_manifest_v2.json 'd["latest"]["release"]'; }

fill_download() { # PROJECT VERSION(optional) -> downloads the newest stable build to server.jar, sets GVER
  local out
  out=$(python3 -I - "$1" "$GVER" "$UA" <<'PY'
import json, sys, urllib.request
proj, want, ua = sys.argv[1:]
def get(u):
    return json.load(urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": ua}), timeout=60))
base = "https://fill.papermc.io/v3/projects/" + proj
versions = [want] if want else [v for group in get(base)["versions"].values() for v in group]
fallback = None
for v in versions[:8]:
    builds = get(base + "/versions/" + v + "/builds")
    if not builds: continue
    stable = [b for b in builds if b["channel"] in ("STABLE", "RECOMMENDED")]
    newest = lambda l: max(l, key=lambda b: b["id"])
    if stable:
        b = newest(stable); break
    fallback = fallback or (v, newest(builds))
else:
    if not fallback: sys.exit("no builds found")
    v, b = fallback
d = b["downloads"]["server:default"]
print(v, b["channel"], d["url"], d["checksums"]["sha256"])
PY
) || die "Could not find a $1 build ${GVER:+for $GVER}."
  local channel url sum; read -r GVER channel url sum <<<"$out"
  [[ $channel == STABLE || $channel == RECOMMENDED ]] || warn "$1 $GVER has no stable build yet, using a $channel build."
  gdl server.jar "$url" || die "Download of the $1 jar failed."
  ( cd "$GDIR" && echo "$sum  server.jar" | sha256sum -c - >/dev/null ) || die "Checksum of the downloaded $1 jar is wrong."
}

install_mc_files() { # fills GDIR with the server, sets GVER, JAVA_BIN, RUNCMD
  local jv=25 v
  pkg_install python3 >/dev/null
  case $GAME in
    velocity) fill_download velocity ;;
    bungeecord) GVER=latest; gdl server.jar https://hub.spigotmc.org/jenkins/job/BungeeCord/lastSuccessfulBuild/artifact/bootstrap/target/BungeeCord.jar ;;
    paper|folia) fill_download "$GAME"; jv=$(mc_java_for "$GVER") ;;
    *) GVER=${GVER:-$(mc_latest)}; jv=$(mc_java_for "$GVER") ;;
  esac
  install_game_java "$jv"
  local mem="-Xms${GRAM}G -Xmx${GRAM}G"
  case $GAME in
    purpur) gdl server.jar "https://api.purpurmc.org/v2/purpur/$GVER/latest/download" ;;
    fabric)
      local loader inst
      loader=$(jget https://meta.fabricmc.net/v2/versions/loader '[x for x in d if x["stable"]][0]["version"]')
      inst=$(jget https://meta.fabricmc.net/v2/versions/installer '[x for x in d if x["stable"]][0]["version"]')
      gdl server.jar "https://meta.fabricmc.net/v2/versions/loader/$GVER/$loader/$inst/server/jar" ;;
    spigot|bukkit)
      info "Building $GAME $GVER with BuildTools (10-20 minutes)"
      local b="$GAME_HOME/buildtools"; as_game mkdir -p "$b"
      ( GDIR=$b; as_game curl -fsSL --retry 3 -A "$UA" -o BuildTools.jar https://hub.spigotmc.org/jenkins/job/BuildTools/lastSuccessfulBuild/artifact/target/BuildTools.jar ) || die "BuildTools download failed."
      local t=spigot; [[ $GAME == bukkit ]] && t=craftbukkit
      ( GDIR=$b; as_game "$JAVA_BIN" -Xmx1G -jar BuildTools.jar --rev "$GVER" --compile "$t" >/var/log/mcdevs-buildtools.log 2>&1 ) || die "BuildTools failed, see /var/log/mcdevs-buildtools.log"
      local jar; jar=$(ls -t "$b/$t-"*.jar | head -1); as_game cp -- "$jar" "$GDIR/server.jar" ;;
    forge|neoforge)
      local url
      if [[ $GAME == forge ]]; then
        v=$(jget https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json "d['promos'].get('$GVER-recommended') or d['promos'].get('$GVER-latest') or ''")
        [[ -n $v ]] || die "Forge has no build for Minecraft $GVER."
        url="https://maven.minecraftforge.net/net/minecraftforge/forge/$GVER-$v/forge-$GVER-$v-installer.jar"
      else
        v=$(dl https://maven.neoforged.net/releases/net/neoforged/neoforge/maven-metadata.xml | python3 -I -c 'import re,sys
mc=sys.argv[1].split(".");
if mc[0]=="1": pre="%s.%s." % (mc[1], mc[2] if len(mc)>2 else "0")
else: pre="%s.%s.%s." % (mc[0], mc[1], mc[2] if len(mc)>2 else "0")
vs=[v for v in re.findall(r"<version>([^<]+)</version>", sys.stdin.read()) if v.startswith(pre)]
vs.sort(key=lambda v:("-" not in v, [int(x) for x in re.findall(r"\d+", v)]))
print(vs[-1] if vs else "")' "$GVER")
        [[ -n $v ]] || die "NeoForge has no build for Minecraft $GVER."
        [[ $v != *-* ]] || warn "NeoForge $v is a beta build (no stable one for $GVER yet)."
        url="https://maven.neoforged.net/releases/net/neoforged/neoforge/$v/neoforge-$v-installer.jar"
      fi
      gdl installer.jar "$url" || die "Download of the $GAME installer failed."
      as_game "$JAVA_BIN" -jar installer.jar --installServer >"/var/log/mcdevs-installer-$GNAME.log" 2>&1 || die "$GAME installer failed, see /var/log/mcdevs-installer-$GNAME.log"
      as_game rm -f installer.jar ;;
  esac
  if [[ -f $GDIR/run.sh ]]; then
    echo "$mem" | gput user_jvm_args.txt
    RUNCMD="export PATH=$(dirname "$JAVA_BIN"):\$PATH; exec bash run.sh nogui"
  else
    local jar=server.jar
    [[ -f $GDIR/server.jar ]] || jar=$(cd "$GDIR" && ls forge-*.jar 2>/dev/null | head -1)
    [[ -n $jar ]] || die "No server jar was produced for $GAME $GVER."
    local nogui=nogui; is_proxy "$GAME" && nogui=""
    RUNCMD="exec $JAVA_BIN $mem -jar $jar $nogui"
  fi
}

mc_config() { # basic config: EULA, and sensible server.properties (Secure only tunes them)
  is_proxy "$GAME" && return 0
  echo "eula=true" | gput eula.txt
  [[ $1 == 1 ]] || return 0
  [[ -f $GDIR/server.properties ]] || printf 'view-distance=8\nsimulation-distance=6\nenable-command-block=false\nmax-players=20\nmotd=%s server\nwhite-list=false\nonline-mode=true\n' "$GNAME" | gput server.properties
}

steam_install() { # APPID -> installs/updates into GDIR (anonymous login)
  if [[ $FAMILY == debian ]]; then pkg_install lib32gcc-s1 >/dev/null; else pkg_install glibc.i686 libstdc++.i686 >/dev/null; fi
  if [[ ! -x $STEAMCMD_DIR/steamcmd.sh ]]; then
    as_game mkdir -p "$STEAMCMD_DIR"
    dl https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz | as_game tar -xz -C "$STEAMCMD_DIR"
  fi
  info "Downloading the game with SteamCMD (can take a long time)"
  local t; for t in 1 2 3; do   # SteamCMD often fails on its very first run while it updates itself
    as_game "$STEAMCMD_DIR/steamcmd.sh" +force_install_dir "$GDIR" +login anonymous +app_update "$1" validate +quit && return 0
  done
  die "SteamCMD could not download app $1."
}

install_steam_files() {
  GVER=steam
  case $GAME in
    rust)
      steam_install 258550
      pkg_install libsdl2-2.0-0 >/dev/null 2>&1 || true
      RUNCMD="export LD_LIBRARY_PATH=$GDIR:$GDIR/RustDedicated_Data/Plugins/x86_64; exec ./RustDedicated -batchmode +server.port 28015 +server.queryport 28017 +server.identity $GNAME +server.hostname \"$GNAME\" +server.maxplayers 50 +server.worldsize 3500 +server.saveinterval 300 +rcon.ip 127.0.0.1 +rcon.port 28016 +rcon.web 1 +rcon.password $GPASS -logfile -" ;;
    palworld)
      steam_install 2394010
      local cfg="$GDIR/Pal/Saved/Config/LinuxServer" ini; as_game mkdir -p "$cfg"
      if [[ ! -s $cfg/PalWorldSettings.ini && -f $GDIR/DefaultPalWorldSettings.ini ]]; then
        ini=$(sed -n '/^\[/,$p' "$GDIR/DefaultPalWorldSettings.ini")   # replaced in bash, so the password is in no process list
        [[ ! $ini =~ AdminPassword=\"[^\"]*\" ]] || ini=${ini/"${BASH_REMATCH[0]}"/AdminPassword=\"$GPASS\"}
        printf '%s\n' "$ini" | gput "$cfg/PalWorldSettings.ini"
      fi
      RUNCMD="exec ./PalServer.sh -port=8211 -useperfthreads -NoAsyncLoadingThread -UseMultithreadForDS" ;;
    valheim)
      steam_install 896660
      pkg_install libatomic1 >/dev/null 2>&1 || pkg_install libatomic >/dev/null 2>&1 || true
      RUNCMD="export LD_LIBRARY_PATH=$GDIR/linux64 SteamAppId=892970; exec ./valheim_server.x86_64 -nographics -batchmode -name \"$GNAME\" -port 2456 -world Dedicated -password $GPASS -public 1 -savedir $GDIR/saves" ;;
    cs2)
      steam_install 730
      as_game mkdir -p "$GAME_HOME/.steam/sdk64"
      as_game ln -sf "$STEAMCMD_DIR/linux64/steamclient.so" "$GAME_HOME/.steam/sdk64/steamclient.so"
      RUNCMD="exec ./game/cs2.sh -dedicated -port 27015 +map de_dust2 +sv_setsteamaccount $GSLT" ;;
  esac
}

install_fivem_files() {
  pkg_install python3 xz-utils >/dev/null 2>&1 || pkg_install python3 xz >/dev/null
  local url; url=$(jget https://changelogs-live.fivem.net/api/changelog/versions/linux/server 'd["recommended_download"]')
  GVER=$(jget https://changelogs-live.fivem.net/api/changelog/versions/linux/server 'd["recommended"]')
  as_game mkdir -p fxserver; dl "$url" | as_game tar -xJ -C fxserver
  as_game git clone -q --depth 1 https://github.com/citizenfx/cfx-server-data.git server-data
  gput server-data/server.cfg <<EOF
# FiveM server config (${BRAND}). Restart after editing: mcdevs-panel game restart $GNAME
endpoint_add_tcp "0.0.0.0:30120"   # game port (TCP)
endpoint_add_udp "0.0.0.0:30120"   # game port (UDP)
sv_hostname "$GNAME"               # name shown in the server list
sv_maxclients 32                   # player slots
ensure mapmanager
ensure chat
ensure spawnmanager
ensure sessionmanager
ensure basic-gamemode
ensure hardcap
sv_licenseKey "$FIVEM_KEY"         # your key from keymaster.fivem.net (secret)
EOF
  as_game chmod 600 server-data/server.cfg
  RUNCMD="cd server-data && exec ../fxserver/run.sh +exec server.cfg"
}

game_unit() { # NAME RESTART(0|1)
  local n=$1 restart=no; [[ $2 == 1 ]] && restart=always
  cat > "/etc/systemd/system/mcdevs-$n.socket" <<EOF
# console input of $n (managed by ${BRAND} installer)
[Socket]
ListenFIFO=/run/mcdevs-$n.in
SocketUser=root
SocketMode=0600
RemoveOnStop=true
EOF
  cat > "/etc/systemd/system/mcdevs-$n.service" <<EOF
# game server $n (managed by ${BRAND} installer)
[Unit]
Description=Game server $n
After=network-online.target mcdevs-$n.socket
Wants=network-online.target
Requires=mcdevs-$n.socket
StartLimitIntervalSec=600
StartLimitBurst=10

[Service]
User=$GAME_USER
Group=$GAME_USER
Environment=HOME=$GAME_HOME
ProtectProc=invisible
WorkingDirectory=$GAME_ROOT/$n
ExecStart=/bin/bash $GAME_ROOT/$n/start.sh
Sockets=mcdevs-$n.socket
StandardInput=socket
StandardOutput=journal
StandardError=journal
KillSignal=SIGINT
SuccessExitStatus=130 143
TimeoutStopSec=120
Restart=$restart
RestartSec=10s
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
}

install_game() { # RELIABLE(0|1)
  local reliable=$1
  game_user "$GNAME"; GDIR="$GAME_ROOT/$GNAME"
  install -d -o root -g root -m 755 /opt/mcdevs "$GAME_ROOT" "$GAME_CONF" "$GAME_HOMES"
  [[ ! -e $GDIR && ! -L $GDIR && ! -e $GAME_HOME && ! -L $GAME_HOME ]] || die "$GDIR or $GAME_HOME already exists (left from an earlier try?). Check it, then remove it."
  if id "$GAME_USER" >/dev/null 2>&1; then ! pgrep -u "$GAME_USER" >/dev/null || die "User $GAME_USER still has running processes. Stop them first."
  else useradd -r -U -M -d "$GAME_HOME" -s /usr/sbin/nologin "$GAME_USER"; fi
  install -d -o "$GAME_USER" -g "$GAME_USER" -m 750 "$GAME_HOME" "$GDIR"   # the only root work in these: creating them empty
  info "Installing $GAME server '$GNAME'"
  if is_mc "$GAME"; then install_mc_files; mc_config "$reliable"
  elif is_steam "$GAME"; then install_steam_files
  else install_fivem_files; fi
  printf '#!/usr/bin/env bash\n# start command of %s. Change flags here, then: mcdevs-panel game restart %s\ncd "$(dirname "$0")" || exit 1\n%s\n' "$GNAME" "$GNAME" "$RUNCMD" | gput start.sh
  as_game chmod 750 start.sh
  printf 'GAME=%s\nVERSION=%s\nRELIABLE=%s\n' "$GAME" "$GVER" "$reliable" > "$GAME_CONF/$GNAME.conf"
  local m; for m in ${MODS//,/ }; do game_addmod "$GNAME" "$m"; done
  game_unit "$GNAME" "$reliable"
  if (( reliable )); then systemctl enable "mcdevs-$GNAME" >/dev/null 2>&1; fi
  systemctl start "mcdevs-$GNAME"
  sleep 8
  systemctl is-active --quiet "mcdevs-$GNAME" || warn "The server is not running. Look at: journalctl -u mcdevs-$GNAME -n 50"
  [[ $GAME != valheim ]] || cred "Valheim join password: $GPASS"
  [[ $GAME != rust && $GAME != palworld ]] || cred "$GAME admin/RCON password: $GPASS"
  local p; for p in $(game_ports "$GAME"); do fw_add "$p"; done
  ok "$GAME $GVER installed in $GDIR"
}

# ---------- managing game servers: mcdevs-panel game ... ----------
game_load() { # NAME -> sets GAME, GDIR
  [[ $1 =~ ^[a-z0-9][a-z0-9_-]{0,31}$ && -f $GAME_CONF/$1.conf ]] || die "No game server called '$1'. Installed: $(game_names | tr '\n' ' ')"
  GAME=$(sed -n 's/^GAME=//p' "$GAME_CONF/$1.conf"); GNAME=$1; GDIR="$GAME_ROOT/$1"
  game_user "$1"
}
game_addmod() { # NAME URL -> Minecraft plugin/mod jar, downloaded as the game user
  local n=$1 url=$2 sub file g
  game_user "$n"
  g=$(sed -n 's/^GAME=//p' "$GAME_CONF/$n.conf" 2>/dev/null)
  case $g in fabric|forge|neoforge) sub=mods ;; paper|folia|purpur|spigot|bukkit|velocity|bungeecord) sub=plugins ;; *) die "Adding mods by link works for Minecraft only." ;; esac
  file=${url%%\?*}; file=${file##*/}
  [[ $url == https://* && $file =~ ^[A-Za-z0-9._+-]+\.jar$ ]] || die "Give an https link that ends in .jar (got: $url)"
  as_game mkdir -p -- "$GAME_ROOT/$n/$sub"   # as the game user: root must not follow its links
  ( GDIR="$GAME_ROOT/$n/$sub"; as_game curl -fsSL -A "$UA" -o "$file" "$url" ) || die "Download failed: $url"
  ok "Added $sub/$file (restart the server to load it)"
}

game_excludes() { # things that can be downloaded again, so they stay out of backups
  local x=(./steamapps ./logs ./cache ./.fabric ./crash-reports)
  case $1 in
    rust)     x+=(./RustDedicated_Data ./Bundles) ;;
    palworld) x+=(./Engine ./Pal/Content ./Pal/Binaries) ;;
    cs2)      x+=(./game/bin ./game/core './game/csgo/*.vpk' ./game/csgo/maps ./game/csgo/bin ./game/csgo/panorama ./game/csgo/resource ./game/csgo_imported ./game/csgo_community_addons ./game/csgo_lv) ;;
    valheim)  x+=(./valheim_server_Data) ;;
    fivem)    x+=(./fxserver ./server-data/cache) ;;
    *)        x+=(./libraries ./versions './*.jar') ;;
  esac
  printf -- '--exclude=%s\n' "${x[@]}"
}

backup_room() { # SRC -> fails if the backup disk has less free space than the source takes
  local need free; need=$(du -sk "$1" 2>/dev/null | cut -f1); free=$(df -Pk "$GAME_BACKUPS" | awk 'NR==2{print $4}')
  (( free > ${need:-0} / 2 + 102400 ))
}
prune_backups() { ls -1t "$GAME_BACKUPS/$1"-*.tar.gz 2>/dev/null | tail -n +8 | xargs -r rm -f --; }

backup_one_game() { # NAME -> stops the server for a consistent copy and ALWAYS starts it again
  local n=$1 was=0 out rc=0 ex=() g
  g=$(sed -n 's/^GAME=//p' "$GAME_CONF/$n.conf")
  out="$GAME_BACKUPS/$n-$(date +%Y%m%d-%H%M%S).tar.gz"
  mapfile -t ex < <(game_excludes "$g")
  # steam games: the excluded game files are most of the folder, so do not count them
  if is_mc "$g"; then backup_room "$GAME_ROOT/$n" || { warn "Backup of $n skipped: not enough free disk space."; return 1; }; fi
  if systemctl is-active --quiet "mcdevs-$n"; then was=1; systemctl stop "mcdevs-$n" 2>/dev/null; fi
  tar -czf "$out" --anchored --no-wildcards-match-slash "${ex[@]}" -C "$GAME_ROOT/$n" . || rc=$?
  (( was )) && { systemctl start "mcdevs-$n" || warn "Could not start $n again after its backup!"; }
  if (( rc )) || ! tar -tzf "$out" >/dev/null 2>&1; then rm -f "$out"; warn "Backup of $n failed."; return 1; fi
  chmod 600 "$out"; prune_backups "$n"; ok "World backup: $out"
}

# Servers that run inside a panel. Wings: the container is paused while its folder is copied. Crafty and PufferPanel:
# copied while running (stop the server in the panel first if you need a guaranteed clean copy).
backup_panel_data() {
  local kind root d sd n out rc fail=0 paused
  local roots=()
  [[ -d /var/lib/pterodactyl/volumes ]] && roots+=("wings:/var/lib/pterodactyl/volumes")
  [[ -d /var/lib/pelican/volumes ]] && roots+=("wings:/var/lib/pelican/volumes")
  [[ -d /var/opt/minecraft/crafty/crafty-4/servers ]] && roots+=("crafty:/var/opt/minecraft/crafty/crafty-4/servers")
  [[ -d /var/lib/pufferpanel/servers ]] && roots+=("pufferpanel:/var/lib/pufferpanel/servers")
  for d in "${roots[@]}"; do
    kind=${d%%:*}; root=${d#*:}
    for sd in "$root"/*/; do
      [[ -d $sd ]] || continue
      n=$(basename "$sd"); [[ $n == .* ]] && continue
      out="$GAME_BACKUPS/$kind-$n-$(date +%Y%m%d-%H%M%S).tar.gz"; rc=0; paused=0
      backup_room "$sd" || { warn "Backup of $kind server $n skipped: not enough free disk space."; fail=1; continue; }
      if [[ $kind == wings ]] && command -v docker >/dev/null 2>&1 && docker pause "$n" >/dev/null 2>&1; then paused=1; fi
      tar -czf "$out" --warning=no-file-changed -C "$sd" . || rc=$?
      (( paused )) && { docker unpause "$n" >/dev/null 2>&1 || warn "Could not unpause container $n!"; }
      if (( rc > 1 )) || ! tar -tzf "$out" >/dev/null 2>&1; then rm -f "$out"; warn "Backup of $kind server $n failed."; fail=1; continue; fi
      chmod 600 "$out"; prune_backups "$kind-$n"; ok "World backup: $out"
    done
  done
  return $fail
}

games_backup() { # [NAME|all]
  local n fail=0 old; old=$(umask); umask 077
  install -d -m 700 "$BACKUP_DIR" "$GAME_BACKUPS"
  if [[ -n ${1:-} && $1 != all ]]; then game_load "$1"; backup_one_game "$1" || fail=1
  else
    for n in $(game_names); do backup_one_game "$n" || fail=1; done
    backup_panel_data || fail=1
  fi
  umask "$old"; return $fail
}

game_restore() { # NAME FILE -> unpacks a backup over the server folder, as the game user
  game_load "$1"
  local f=$2 a
  [[ -f $f ]] || f="$GAME_BACKUPS/$2"
  [[ -f $f ]] && tar -tzf "$f" >/dev/null 2>&1 || die "Not a readable backup: $2"
  warn "This overwrites the files of '$1' with the ones in $(basename "$f")."
  if (( ! YES )); then ask a "Type restore to confirm" ""; [[ $a == restore ]] || die "Cancelled."; fi
  local was=0; if systemctl is-active --quiet "mcdevs-$1"; then was=1; systemctl stop "mcdevs-$1" 2>/dev/null; fi
  runuser -u "$GAME_USER" -- tar -xzf - -C "$GDIR" < "$f" || die "Restore failed, the server was left stopped."
  (( was )) && systemctl start "mcdevs-$1"
  ok "Restored $1"
}

do_game() { # mcdevs-panel game list|start|stop|restart|logs|console|update|backup|restore|addmod NAME
  local act=${SUBARG:-list} n=$SUBARG2
  case $act in
    list) for n in $(game_names); do printf '  %-16s %-10s %s\n' "$n" "$(sed -n 's/^GAME=//p' "$GAME_CONF/$n.conf")" "$(svc_state "mcdevs-$n")"; done ;;
    start|stop|restart) game_load "$n"; systemctl "$act" "mcdevs-$n"; ok "$n: $act done" ;;
    logs) game_load "$n"; journalctl -u "mcdevs-$n" -n 100 --no-pager ;;
    console) game_load "$n"; [[ -n $SUBARG3 ]] || die "Usage: mcdevs-panel game console NAME \"command\""; systemctl is-active --quiet "mcdevs-$n" || die "$n is not running."; printf '%s\n' "$SUBARG3" > "/run/mcdevs-$n.in"; ok "Sent. See: mcdevs-panel game logs $n" ;;
    update)
      game_load "$n"; is_steam "$GAME" || die "Updating works for SteamCMD games. For Minecraft, replace server.jar in $GDIR after a backup."
      local id; case $GAME in rust) id=258550 ;; palworld) id=2394010 ;; valheim) id=896660 ;; cs2) id=730 ;; esac
      games_backup "$n" || die "Backup failed, nothing was changed."
      game_load "$n"; systemctl stop "mcdevs-$n" 2>/dev/null; steam_install "$id"; systemctl start "mcdevs-$n"; ok "$n updated" ;;
    backup) games_backup "${n:-all}" ;;
    restore) [[ -n $SUBARG3 ]] || die "Usage: mcdevs-panel game restore NAME FILE"; game_restore "$n" "$SUBARG3" ;;
    addmod) game_load "$n"; game_addmod "$n" "$SUBARG3" ;;
    *) die "Usage: mcdevs-panel game list|start|stop|restart|logs|console|update|backup|restore|addmod NAME" ;;
  esac
}

# ---------- SSH security ----------
harden_ssh() {
  local conf=/etc/ssh/sshd_config drop=/etc/ssh/sshd_config.d/00-mcdevs.conf keys="" a f u
  [[ -f $conf ]] || { warn "No SSH server config found, skipping SSH hardening."; return 0; }
  for u in root "${SUDO_USER:-}"; do
    [[ -n $u ]] || continue
    f="$(getent passwd "$u" | cut -d: -f6)/.ssh/authorized_keys"
    [[ -s $f ]] && grep -qE '^[^#]*(ssh-(rsa|ed25519)|ecdsa-)' "$f" && keys+="$u "
  done
  if [[ -z $SSH_KEYS_ONLY ]]; then
    SSH_KEYS_ONLY=0
    if [[ -n $keys ]] && (( ! YES )); then ask a "SSH keys found for: $keys. Turn OFF password login? Test your key first (y/n)" "n"; [[ $a =~ ^[Yy] ]] && SSH_KEYS_ONLY=1; fi
  fi
  if [[ $SSH_KEYS_ONLY == 1 && -z $keys ]]; then warn "No SSH key is installed, so password login stays on (otherwise you would be locked out)."; SSH_KEYS_ONLY=0; fi
  local body="# ${BRAND} SSH hardening
PermitEmptyPasswords no
MaxAuthTries 5
LoginGraceTime 30
X11Forwarding no"
  if [[ $SSH_KEYS_ONLY == 1 ]]; then body+=$'\nPasswordAuthentication no\nChallengeResponseAuthentication no\nPermitRootLogin prohibit-password'; fi
  cp -p "$conf" "$conf.mcdevs-bak"
  # first value wins in sshd, so ours has to come before cloud-init's files and the main config
  if grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' "$conf"; then
    mkdir -p /etc/ssh/sshd_config.d; printf '%s\n' "$body" > "$drop"
  else
    sed -i '/^# mcdevs-ssh-begin$/,/^# mcdevs-ssh-end$/d' "$conf"
    { printf '# mcdevs-ssh-begin\n%s\n# mcdevs-ssh-end\n' "$body"; cat "$conf"; } > "$conf.mcdevs-new" && cat "$conf.mcdevs-new" > "$conf"; rm -f "$conf.mcdevs-new"
  fi
  mkdir -p /run/sshd
  mkdir -p /run/sshd   # socket activation (Ubuntu): without it sshd -t fails before the first login
  if ! sshd -t >/dev/null 2>&1; then
    rm -f "$drop"; cp -p "$conf.mcdevs-bak" "$conf"; warn "sshd rejected the hardening, the old SSH config was restored."; return 0
  fi
  # try-: with socket activation (Ubuntu) no daemon is running and the next connection reads the new config anyway
  systemctl try-reload-or-restart ssh >/dev/null 2>&1 || systemctl try-reload-or-restart sshd >/dev/null 2>&1 || warn "Reload SSH yourself: systemctl reload sshd"
  ok "SSH hardened ($([[ $SSH_KEYS_ONLY == 1 ]] && echo 'keys only, password login off' || echo 'password login still on'))"
}

# ---------- panel package: node, config and allocations ----------
setup_node() {
  local fqdn=${DOMAIN[pterodactyl]} scheme=https mem disk out id
  [[ ${URL[pterodactyl]} == https://* ]] || { scheme=http; warn "No SSL certificate yet, the node is set up with http."; }
  mem=$(awk '/^MemTotal/{printf "%d", $2/1024-1536}' /proc/meminfo); (( mem < 1024 )) && mem=1024
  disk=$(df -Pm /var/lib | awk 'NR==2{printf "%d", $4*0.8}')
  artisan pterodactyl p:location:make --no-interaction --short=main --long=Main >/dev/null || { warn "Could not create a location. Create the node in the panel."; return 1; }
  out=$(artisan pterodactyl p:node:make --no-interaction --name=node1 --description="$BRAND node" --locationId=1 --fqdn="$fqdn" --public=1 --scheme="$scheme" --proxy=0 --maintenance=0 \
    --maxMemory="$mem" --overallocateMemory=0 --maxDisk="$disk" --overallocateDisk=0 --uploadSize=100 --daemonListeningPort="$WINGS_PORT" --daemonSFTPPort="$SFTP_PORT" --daemonBase=/var/lib/pterodactyl/volumes) \
    || { warn "Could not create the node: $out"; return 1; }
  id=$(grep -oE 'id of [0-9]+' <<<"$out" | grep -oE '[0-9]+' || true); [[ -n $id ]] || { warn "Could not read the node id. Finish the node in the panel."; return 1; }
  mkdir -p /etc/pterodactyl
  ( umask 077; artisan pterodactyl p:node:configuration "$id" > /etc/pterodactyl/config.yml ) || { warn "Could not write the Wings config."; return 1; }
  local ports=() p
  for p in $(game_ports "${GAME:-paper}"); do ports+=("${p%/*}"); done
  local ip=$SERVER_IP; [[ " $(hostname -I) " == *" $ip "* ]] || ip=$(hostname -I | awk '{print $1}')
  MC_IP=$ip MC_NODE=$id MC_PORTS="${ports[*]}" add_allocations || warn "Add allocations in the panel: Admin > Nodes > node1 > Allocation."
  for p in $(game_ports "${GAME:-paper}"); do fw_add "$p"; done
  systemctl restart wings && sleep 3 && systemctl is-active --quiet wings && ok "Node created and Wings is running" || warn "Wings is not running. Look at: journalctl -u wings -n 50"
}
add_allocations() { # the panel has no artisan command for this, so it goes through its own Laravel bootstrap
  as_web env MC_DIR=/var/www/pterodactyl MC_IP="$MC_IP" MC_NODE="$MC_NODE" MC_PORTS="$MC_PORTS" php -r '
    chdir(getenv("MC_DIR")); require "vendor/autoload.php"; $app = require "bootstrap/app.php";
    $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
    foreach (array_unique(explode(" ", getenv("MC_PORTS"))) as $port) {
      Illuminate\Support\Facades\DB::table("allocations")->insertOrIgnore(["node_id" => (int) getenv("MC_NODE"), "ip" => getenv("MC_IP"), "port" => (int) $port, "created_at" => now(), "updated_at" => now()]);
    }'
}

write_handover() {
  ( umask 077; {
    echo "# Server handover - $BRAND"
    echo
    echo "- Server IP: $SERVER_IP (SSH port $(ssh_port))"
    echo "- Logins and passwords: $CRED (root only). Save them, then delete that file."
    echo "- Install log: $LOG"
    echo
    if [[ $PACKAGE == panel ]]; then
      echo "## Panel"
      echo "- Open ${URL[pterodactyl]} and sign in with the admin account from the logins file."
      echo "- Create a game server: Admin > Servers > Create New. Pick owner, node1, a free allocation and the egg for your game, then set memory and disk."
      echo "- Game not in the list? Admin area > import its egg, then add the port it needs under Nodes > node1 > Allocation and open it in the firewall."
      echo "- Mods and plugins: open the server in the panel > Files, upload into plugins/ or mods/, restart."
      echo "- Restart schedule: server > Schedules > new schedule > task 'Send power action: restart'."
    else
      local n=$GNAME
      echo "## Your $GAME server '$n'"
      echo "- Files: $GAME_ROOT/$n"
      echo "- Ports open: $(game_ports "$GAME")"
      echo "- Status: mcdevs-panel game list"
      echo "- Start / stop / restart: mcdevs-panel game restart $n"
      echo "- Log: mcdevs-panel game logs $n"
      echo "- Console command: mcdevs-panel game console $n \"say hello\""
      echo "- Add a mod or plugin: mcdevs-panel game addmod $n https://.../file.jar  (Minecraft)"
      [[ $PACKAGE == secure ]] && echo "- Restarts by itself after a crash or reboot."
    fi
    if [[ $OPT_BACKUP == 1 ]]; then
      echo
      echo "## Backups"
      echo "- Every night at 04:00 into $GAME_BACKUPS (7 kept per server). Standalone servers are stopped for the copy, then started."
      echo "- Back up now: mcdevs-panel game backup all"
      echo "- Restore (standalone server): mcdevs-panel game restore NAME FILE"
      echo "- They are on the same disk as the server. Copy them somewhere else from time to time."
    fi
  } > "$HANDOVER" )
  ok "Handover guide: $HANDOVER"
}

run_game_package() { # quick | secure
  local reliable=0; [[ $PACKAGE == secure ]] && reliable=1
  WEBSERVER=${WEBSERVER:-}; OPT_FW=1; OPT_F2B=1; OPT_DOCKER=0; OPT_SSL=0; OPT_BACKUP=$reliable; GAME_PORTS=none
  [[ $OPT_SWAP == __ask__ ]] && OPT_SWAP=2
  game_check
  detect_public_ip
  echo; echo "${CW}Plan${C0}: package $PACKAGE | game $GAME ${GVER:-latest} as '$GNAME' | ports $(game_ports "$GAME") | firewall + Fail2ban + SSH hardening$( ((reliable)) && echo ' | auto-restart + nightly backups')"
  local a; ask a "Start the installation? (y/n)" "y"; [[ $a =~ ^[Yy] ]] || die "Cancelled."
  choose_ip
  start_log
  install_base
  setup_swap
  install_game "$reliable"
  detect_installed; HAD_PANELS=$(( ${#INSTALLED[@]} + $(game_names | grep -cvx "$GNAME" || true) ))
  setup_firewall
  setup_fail2ban
  harden_ssh
  install_self
  install_backup_job
  write_handover
  echo; ok "$PACKAGE package done. Read $HANDOVER"
}

# ---------- main ----------
main() {
  parse_args "$@"
  detect_os
  detect_webserver
  case $SUBCMD in
    backup) do_backup; exit 0 ;;
    games-backup) games_backup "${SUBARG:-all}"; exit $? ;;
    game) do_game; exit 0 ;;
    update) do_update; exit 0 ;;
    migrate-v2) do_migrate_v2; exit 0 ;;
    status) show_status; exit 0 ;;
    user)   do_user; exit 0 ;;
    plugin) do_plugin; exit 0 ;;
    uninstall) if [[ $SUBARG == script ]]; then do_uninstall_script; else SUBARG2=$SUBARG; do_uninstall; fi; exit 0 ;;
    self-update) self_update; exit 0 ;;
    manage) banner; manage_menu || true; exit 0 ;;
  esac
  banner
  detect_installed
  if (( ${#INSTALLED[@]} || $(game_names | wc -l) )) && [[ -z $PANELS$PACKAGE && $NO_PANELS == 0 ]] && (( ! YES )) && [[ -r /dev/tty ]]; then
    manage_menu && exit 0   # returns 1 only when the user picked "install another panel"
  fi
  if [[ -z $PACKAGE && -z $PANELS && $NO_PANELS == 0 ]] && (( ! YES && ! ${#INSTALLED[@]} )) && [[ -r /dev/tty ]]; then
    local c; printf '  1) Quick Install      one game server, firewall, SSH security\n  2) Secure & Reliable  + auto-restart, nightly backups\n  3) Panel Included     Pterodactyl + Wings + SSL\n  4) Panels only        choose panels and extras yourself\n' >/dev/tty
    ask c "Package" "4"
    case $c in 1) PACKAGE=quick ;; 2) PACKAGE=secure ;; 3) PACKAGE=panel ;; 4) ;; *) die "Invalid choice: $c" ;; esac
  fi
  case $PACKAGE in
    ""|quick|secure) ;;
    panel)
      (( ! ${#INSTALLED[@]} )) || die "The panel package is for a server with no panel yet."
      PANELS="pterodactyl wings"; OPT_SSL=1; OPT_FW=1; OPT_F2B=1; OPT_BACKUP=1; GAME_PORTS=${GAME_PORTS:-25565-25665}
      [[ $OPT_JAVA == __ask__ ]] && OPT_JAVA=""; [[ $OPT_SWAP == __ask__ ]] && OPT_SWAP=2
      [[ ${WEBSERVER:-nginx} != caddy ]] || die "The panel package needs nginx or apache (Wings uses the certbot certificate)."
      [[ -z $GAME || " $GAMES " == *" $GAME "* ]] || die "Unknown game: $GAME"
      if [[ -z ${DOMAIN[__first]:-} ]]; then local d=""; ask d "Panel domain (must already point at this server)" ""; [[ -n $d ]] || die "The panel package includes SSL, so it needs --domain."; DOMAIN[__first]=$d; fi ;;
    *) die "--package must be quick, secure or panel." ;;
  esac
  if [[ $PACKAGE == quick || $PACKAGE == secure ]]; then run_game_package; return 0; fi
  HAD_PANELS=$(( ${#INSTALLED[@]} + $(game_names | wc -l) ))
  choose_panels; validate_panels; collect_answers; confirm_plan
  start_log

  install_base
  setup_swap
  [[ $OPT_DOCKER == 1 ]] && install_docker
  install_java
  has pterodactyl   && install_pterodactyl
  has pelican       && install_pelican
  has wings         && install_wings
  has pelican-wings && install_pelican_wings
  has crafty        && install_crafty
  has pufferpanel   && install_pufferpanel
  has amp           && install_amp
  [[ $PACKAGE == panel ]] && { setup_node || true; }
  setup_firewall
  setup_fail2ban
  [[ $PACKAGE == panel ]] && harden_ssh
  install_self
  install_backup_job
  [[ $PACKAGE == panel ]] && write_handover
  summary
}
start_log() {
  mkdir -p "$(dirname "$LOG")"; exec > >(tee -a "$LOG") 2>&1
  touch "$CRED"; chmod 600 "$CRED"   # append, never wipe logins from an earlier run
  cred "# ${BRAND} panel installer - $(date -u +%FT%TZ) - keep this file private"
}
main "$@"
