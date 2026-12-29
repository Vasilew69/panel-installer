#!/usr/bin/env bash
# =============================================================================
#  Minecraft Devs - Game Panel Installer (Linux)
#  Panels: Pterodactyl, Pterodactyl Wings, Pelican, Pelican Wings,
#          Crafty Controller, PufferPanel, AMP
#  OS:     Ubuntu 22.04/24.04, Debian 11/12, Rocky/AlmaLinux 8/9
#
#  Usage:
#    sudo bash install.sh                      interactive menu
#    sudo bash install.sh --panels pterodactyl,wings --domain panel.example.com \
#         --email me@example.com --ssl --firewall --fail2ban --docker \
#         --java 17,21 --swap 2 --backups --yes          no questions asked
#    sudo mcdevs-panel update pterodactyl      update a panel (after first install)
#    sudo mcdevs-panel backup                  run a backup now
#
#  Flags (all optional, anything missing is asked in the menu unless --yes):
#    --panels LIST        pterodactyl,wings,pelican,pelican-wings,crafty,pufferpanel,amp
#    --domain D           domain for the first web panel (empty = server IP)
#    --domain-NAME D      domain for one panel, e.g. --domain-pelican pelican.example.com
#    --email E            admin email (also used for Let's Encrypt)
#    --ssl / --no-ssl     Nginx + free SSL (needs a domain pointed at this server)
#    --firewall / --no-firewall      UFW (Debian/Ubuntu) or firewalld (Rocky/Alma)
#    --fail2ban / --no-fail2ban
#    --docker / --no-docker          Docker is always installed when Wings is selected
#    --java LIST          8,17,21 (empty or "none" = skip)
#    --swap GB            create a swap file (0 = skip)
#    --backups / --no-backups        daily DB + config backup, 7 days kept
#    --game-ports RANGE   game port range to open, default 25565-25665
#    --yes                accept defaults, never ask
# =============================================================================
set -Eeuo pipefail

BRAND="Minecraft Devs"
VERSION="1.0.0"
LOG="/var/log/mcdevs-panel-install.log"
CRED="/root/mcdevs-panel-credentials.txt"
BACKUP_DIR="/var/backups/mcdevs"
PHP_VER="8.3"
SELF_PATH="/usr/local/sbin/mcdevs-panel"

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
  printf '%s  %s - Game Panel Installer v%s%s\n\n' "$C0$CW" "$BRAND" "$VERSION" "$C0"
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
rand_hex() { openssl rand -hex 16; }
rand_pass() { openssl rand -base64 18 | tr -d '/+=\n'; }
cred() { printf '%s\n' "$*" >> "$CRED"; chmod 600 "$CRED"; }

# ---------- defaults / flag parsing ----------
NO_PANELS=0; PANELS=""; ADMIN_EMAIL=""; OPT_SSL=""; OPT_FW=""; OPT_F2B=""; OPT_DOCKER=""; OPT_BACKUP=""
OPT_JAVA="__ask__"; OPT_SWAP="__ask__"; GAME_PORTS=""; SUBCMD="install"; SUBARG=""
declare -A DOMAIN=() URL=()

parse_args() {
  if [[ ${1:-} == update || ${1:-} == backup ]]; then SUBCMD=$1; SUBARG=${2:-}; return 0; fi
  while (( $# )); do
    local k=$1 v=""; shift
    if [[ $k == --*=* ]]; then v=${k#*=}; k=${k%%=*}; fi
    case $k in
      --panels|--domain|--domain-*|--email|--java|--swap|--game-ports)
        if [[ -z $v && $# -gt 0 && ${1:0:2} != -- ]]; then v=$1; shift; fi ;;
    esac
    case $k in
      --panels)       PANELS=${v//,/ }; if [[ $PANELS == none ]]; then PANELS=""; NO_PANELS=1; fi ;;
      --domain)       DOMAIN[__first]=$v ;;
      --domain-*)     DOMAIN[${k#--domain-}]=$v ;;
      --email)        ADMIN_EMAIL=$v ;;
      --java)         OPT_JAVA=${v//,/ }; [[ $OPT_JAVA == none ]] && OPT_JAVA="" ;;
      --swap)         OPT_SWAP=$v ;;
      --game-ports)   GAME_PORTS=$v ;;
      --ssl) OPT_SSL=1 ;;       --no-ssl) OPT_SSL=0 ;;
      --firewall) OPT_FW=1 ;;   --no-firewall) OPT_FW=0 ;;
      --fail2ban) OPT_F2B=1 ;;  --no-fail2ban) OPT_F2B=0 ;;
      --docker) OPT_DOCKER=1 ;; --no-docker) OPT_DOCKER=0 ;;
      --backups) OPT_BACKUP=1 ;; --no-backups) OPT_BACKUP=0 ;;
      --yes|-y) YES=1 ;;
      -h|--help) sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
    ubuntu) FAMILY=debian; [[ $VERSION_ID == 22.04 || $VERSION_ID == 24.04 ]] || warn "Ubuntu $VERSION_ID is untested (22.04/24.04 are supported)." ;;
    debian) FAMILY=debian; [[ $OSVER == 11 || $OSVER == 12 ]] || warn "Debian $OSVER is untested (11/12 are supported)." ;;
    rocky|almalinux|rhel|centos) FAMILY=rhel; [[ $OSVER == 8 || $OSVER == 9 ]] || die "Only Rocky/AlmaLinux 8 and 9 are supported." ;;
    *) die "Unsupported OS: $OSID. Supported: Ubuntu 22.04/24.04, Debian 11/12, Rocky/AlmaLinux 8/9." ;;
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
  "pterodactyl|Pterodactyl Panel  - web panel (Nginx, PHP, MariaDB, Redis)"
  "wings|Pterodactyl Wings  - node daemon (Docker)"
  "pelican|Pelican Panel      - Pterodactyl successor (Nginx, PHP, MariaDB, Redis)"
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
  if has wings && has pelican-wings; then die "Pterodactyl Wings and Pelican Wings both use ports 8080/2022. Pick one per server."; fi
  local n8080=0; for p in wings pelican-wings pufferpanel amp; do has "$p" && n8080=$((n8080+1)); done
  (( n8080 <= 1 )) || die "Wings, PufferPanel and AMP all default to port 8080. Install them on separate servers."
  if [[ $(systemd-detect-virt 2>/dev/null || true) =~ ^(openvz|lxc)$ ]] && { has wings || has pelican-wings; }; then
    warn "This looks like an OpenVZ/LXC VPS. Docker (needed by Wings) usually does not work there."
  fi
}

collect_answers() {
  local p first_done=0 d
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
  if is_web_panel || [[ $any_domain == y ]]; then want OPT_SSL "Install Nginx + free SSL (Let's Encrypt)? needs a domain pointed here" "$any_domain"; else OPT_SSL=0; fi
  want OPT_FW      "Set up the firewall"                                   y
  want OPT_F2B     "Install Fail2ban (blocks SSH brute force)"             y
  if has wings || has pelican-wings; then OPT_DOCKER=1; else want OPT_DOCKER "Install Docker (for Minecraft/other game containers)" n; fi
  if [[ $OPT_JAVA == __ask__ ]]; then ask OPT_JAVA "Java versions to install (8 17 21, empty = none)" "17 21"; OPT_JAVA=${OPT_JAVA//,/ }; [[ $OPT_JAVA == none ]] && OPT_JAVA=""; fi
  if [[ $OPT_SWAP == __ask__ ]]; then ask OPT_SWAP "Swap file size in GB (0 = none)" "2"; fi
  want OPT_BACKUP  "Daily automatic backups (databases + configs)"         y
  if [[ $OPT_FW == 1 && -z $GAME_PORTS ]]; then ask GAME_PORTS "Game port range to open (tcp+udp)" "25565-25665"; fi
  GAME_PORTS=${GAME_PORTS:-25565-25665}
  [[ $OPT_SWAP =~ ^[0-9]+$ ]] || die "--swap must be a number of GB."
  local j; for j in $OPT_JAVA; do [[ $j =~ ^(8|17|21)$ ]] || die "Unsupported Java version: $j (use 8, 17, 21)"; done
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
  local p; for p in "${!DOMAIN[@]}"; do [[ $p == __first ]] || echo "  Domain $p: ${DOMAIN[$p]:-<server IP>}"; done
  echo "  SSL: $([[ $OPT_SSL == 1 ]] && echo yes || echo no) | Firewall: $([[ $OPT_FW == 1 ]] && echo yes || echo no) | Fail2ban: $([[ $OPT_F2B == 1 ]] && echo yes || echo no) | Docker: $([[ $OPT_DOCKER == 1 ]] && echo yes || echo no)"
  echo "  Java: ${OPT_JAVA:-none} | Swap: ${OPT_SWAP}G | Backups: $([[ $OPT_BACKUP == 1 ]] && echo yes || echo no)"
  echo
  local a; ask a "Start the installation? (y/n)" "y"
  [[ $a =~ ^[Yy] ]] || die "Cancelled."
}

# ---------- base system ----------
SERVER_IP=""
get_ip() { SERVER_IP=$(curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}'); }

install_base() {
  info "Updating packages and installing base tools"
  pkg_update
  if [[ $FAMILY == debian ]]; then
    pkg_install curl wget tar unzip git ca-certificates gnupg openssl lsb-release cron software-properties-common 2>/dev/null \
      || pkg_install curl wget tar unzip git ca-certificates gnupg openssl lsb-release cron
  else
    pkg_install epel-release
    pkg_install curl wget tar unzip git ca-certificates gnupg2 openssl cronie policycoreutils-python-utils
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
    curl -fsSL https://get.docker.com | sh >/dev/null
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
    pkg_update
    for v in $OPT_JAVA; do pkg_install "temurin-${v}-jdk"; done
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
    ufw --force reset >/dev/null
    ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null
    ufw allow "${sp}/tcp" >/dev/null
    for pr in "${FW_PORTS[@]}"; do ufw allow "$pr" >/dev/null; done
    ufw allow "${GAME_PORTS/-/:}/tcp" >/dev/null; ufw allow "${GAME_PORTS/-/:}/udp" >/dev/null
    ufw --force enable >/dev/null
  else
    pkg_install firewalld; svc_on firewalld
    firewall-cmd -q --permanent --add-port="${sp}/tcp"
    for pr in "${FW_PORTS[@]}"; do firewall-cmd -q --permanent --add-port="$pr"; done
    firewall-cmd -q --permanent --add-port="${GAME_PORTS}/tcp"; firewall-cmd -q --permanent --add-port="${GAME_PORTS}/udp"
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
  info "Installing PHP ${PHP_VER}, MariaDB, Redis, Nginx, Composer (takes a few minutes)"
  install_nginx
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
      warn "PHP ${PHP_VER} is not available on ${OSID} ${OSVER}. Using the distro PHP ${dv} instead (panel compatibility not guaranteed, Pterodactyl officially supports 8.1-8.3)."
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

DEFAULT_TAKEN=0
nginx_conf_path() { echo "/etc/nginx/conf.d/mcdevs-$1.conf"; }
LISTEN_DIR=""
take_listen() { # take_listen DOMAIN -> sets LISTEN_DIR
  if [[ -n $1 ]]; then LISTEN_DIR="listen 80;"; return 0; fi
  (( DEFAULT_TAKEN )) && die "Only one panel can use the bare server IP. Give the others a domain (--domain-NAME)."
  DEFAULT_TAKEN=1; LISTEN_DIR="listen 80 default_server;"
}

nginx_vhost_php() { # NAME ROOT DOMAIN
  local name=$1 root=$2 dom=$3 lis; take_listen "$dom"; lis=$LISTEN_DIR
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
  sed -i "s|@@LISTEN@@|${lis}|; s|@@SERVER_NAME@@|${dom:-_}|; s|@@ROOT@@|${root}|; s|@@NAME@@|${name}|; s|@@FPM_SOCK@@|${FPM_SOCK}|" "$(nginx_conf_path "$name")"
  nginx -t >/dev/null 2>&1 || { nginx -t; die "Nginx config test failed for $name"; }
  systemctl reload nginx
}

nginx_vhost_proxy() { # NAME DOMAIN UPSTREAM [extra]
  local name=$1 dom=$2 up=$3 extra=${4:-}
  cat > "$(nginx_conf_path "$name")" <<'EOF'
# Managed by Minecraft Devs panel installer
server {
    listen 80;
    server_name @@SERVER_NAME@@;
    client_max_body_size 1024m;
    location / {
        proxy_pass @@UPSTREAM@@;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 3600s;
        @@EXTRA@@
    }
}
EOF
  sed -i "s|@@SERVER_NAME@@|${dom}|; s|@@UPSTREAM@@|${up}|; s|@@EXTRA@@|${extra}|" "$(nginx_conf_path "$name")"
  nginx -t >/dev/null 2>&1 || { nginx -t; die "Nginx config test failed for $name"; }
  systemctl reload nginx
}

dns_ok() { # dns_ok DOMAIN
  local ip; ip=$(getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}')
  [[ -n $ip && $ip == "$SERVER_IP" ]]
}

CERTBOT_READY=0
ensure_certbot() {
  (( CERTBOT_READY )) && return 0
  pkg_install certbot python3-certbot-nginx
  echo '17 3 * * * root certbot renew -q --deploy-hook "systemctl reload nginx"' > /etc/cron.d/mcdevs-certbot
  CERTBOT_READY=1
}

setup_ssl() { # setup_ssl NAME DOMAIN -> sets URL[NAME]
  local name=$1 dom=$2
  if [[ -z $dom ]]; then URL[$name]="http://${SERVER_IP}"; return 0; fi
  URL[$name]="http://${dom}"
  [[ $OPT_SSL == 1 ]] || return 0
  if ! dns_ok "$dom"; then
    warn "$dom does not point to this server (${SERVER_IP}) yet. Skipping SSL for it."
    warn "Fix DNS, then run: certbot --nginx -d $dom -m $ADMIN_EMAIL --agree-tos --redirect"
    return 0
  fi
  ensure_certbot
  if certbot --nginx -d "$dom" -m "$ADMIN_EMAIL" --agree-tos --no-eff-email --redirect --non-interactive >/dev/null 2>&1; then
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

php_cron_and_queue() { # NAME DIR
  local name=$1 dir=$2
  echo "* * * * * ${WEBUSER} php ${dir}/artisan schedule:run >> /dev/null 2>&1" > "/etc/cron.d/mcdevs-${name}"
  cat > "/etc/systemd/system/${name}-queue.service" <<EOF
# ${name} queue worker (managed by ${BRAND} installer)
[Unit]
Description=${name} Queue Worker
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
  systemctl daemon-reload; svc_on "${name}-queue"
}

# ---------- panels ----------
install_pterodactyl() {
  local dir=/var/www/pterodactyl dom=${DOMAIN[pterodactyl]:-} dbpass adminpass
  info "Installing Pterodactyl Panel"
  install_php_stack
  dbpass=$(db_create panel pterodactyl)
  mkdir -p "$dir"; cd "$dir"
  curl -fsSL https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz | tar -xz
  chmod -R 755 storage/* bootstrap/cache/
  [[ -f .env ]] || cp .env.example .env
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction -q
  php artisan key:generate --force -q
  nginx_vhost_php pterodactyl "$dir" "$dom"
  setup_ssl pterodactyl "$dom"
  php artisan p:environment:setup --no-interaction --author="$ADMIN_EMAIL" --url="${URL[pterodactyl]}" --timezone="$TZ_NAME" \
    --cache=redis --session=redis --queue=redis --redis-host=127.0.0.1 --redis-pass=null --redis-port=6379 --settings-ui=true >/dev/null
  php artisan p:environment:database --no-interaction --host=127.0.0.1 --port=3306 --database=panel --username=pterodactyl --password="$dbpass" >/dev/null
  php artisan migrate --seed --force >/dev/null
  adminpass=$(rand_pass)
  php artisan p:user:make --no-interaction --email="$ADMIN_EMAIL" --username=admin --name-first=Admin --name-last=User --password="$adminpass" --admin=1 >/dev/null
  php_dir_perms "$dir"
  php_cron_and_queue pteroq "$dir"
  cred "== Pterodactyl Panel =="; cred "URL: ${URL[pterodactyl]}"; cred "Admin login: admin / ${adminpass}  (email ${ADMIN_EMAIL})"; cred "DB: panel / pterodactyl / ${dbpass}"
  fw_add 80/tcp 443/tcp
  ok "Pterodactyl Panel ready: ${URL[pterodactyl]}"
}

install_pelican() {
  local dir=/var/www/pelican dom=${DOMAIN[pelican]:-} dbpass
  info "Installing Pelican Panel"
  install_php_stack
  dbpass=$(db_create pelican pelican)
  mkdir -p "$dir"; cd "$dir"
  curl -fsSL https://github.com/pelican-dev/panel/releases/latest/download/panel.tar.gz | tar -xz
  chmod -R 755 storage/* bootstrap/cache/
  [[ -f .env ]] || cp .env.example .env
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction -q
  php artisan key:generate --force -q
  nginx_vhost_php pelican "$dir" "$dom"
  setup_ssl pelican "$dom"
  php_dir_perms "$dir"
  php_cron_and_queue pelican "$dir"
  cred "== Pelican Panel =="; cred "Finish setup in the browser: ${URL[pelican]}/installer"; cred "DB (choose MariaDB/MySQL in the installer): host 127.0.0.1 port 3306 db pelican user pelican pass ${dbpass}"
  fw_add 80/tcp 443/tcp
  ok "Pelican files ready. Open ${URL[pelican]}/installer to finish (create the admin there)."
}

install_wings_generic() { # NAME CONFDIR REPO
  local name=$1 confdir=$2 repo=$3
  info "Installing ${name}"
  install_docker
  mkdir -p "$confdir"
  curl -fsSL -o /usr/local/bin/wings "https://github.com/${repo}/releases/latest/download/wings_linux_${ARCH}"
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
  fw_add 8080/tcp 2022/tcp
  cred "== ${name} =="; cred "Not started yet: create a Node in the panel, then run the auto-deploy command it shows, or paste config.yml into ${confdir}/config.yml, then: systemctl start wings"
  ok "${name} installed. Create the node in the panel, add config.yml, then: systemctl start wings"
}
install_wings()        { install_wings_generic "Pterodactyl Wings" /etc/pterodactyl pterodactyl/wings; }
install_pelican_wings(){ install_wings_generic "Pelican Wings" /etc/pelican pelican-dev/wings; }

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
    nginx_vhost_proxy crafty "$dom" "https://127.0.0.1:8443" "proxy_ssl_verify off;"; setup_ssl crafty "$dom"
    fw_add 80/tcp 443/tcp
  else
    URL[crafty]="https://${SERVER_IP}:8443"; fw_add 8443/tcp
  fi
  cred "URL: ${URL[crafty]}  (self-signed certificate warning is normal on port 8443)"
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
  pass=$(rand_pass)
  pufferpanel user add --email "$ADMIN_EMAIL" --name admin --password "$pass" --admin >/dev/null 2>&1 \
    || warn "Could not create the admin user. Run: pufferpanel user add"
  cred "== PufferPanel =="
  if [[ -n $dom ]]; then
    nginx_vhost_proxy pufferpanel "$dom" "http://127.0.0.1:8080"; setup_ssl pufferpanel "$dom"; fw_add 80/tcp 443/tcp 5657/tcp
  else
    URL[pufferpanel]="http://${SERVER_IP}:8080"; fw_add 8080/tcp 5657/tcp
  fi
  cred "URL: ${URL[pufferpanel]}"; cred "Admin login: admin / ${pass}  (email ${ADMIN_EMAIL})"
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
  ok "Daily backup at 03:30 -> ${BACKUP_DIR} (7 days kept)"
}

do_backup() {
  mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
  local ts tmp db; ts=$(date +%Y%m%d-%H%M%S); tmp=$(mktemp -d)
  for db in panel pelican; do
    if command -v mysqldump >/dev/null 2>&1 && mysql -u root -e "USE \`$db\`" >/dev/null 2>&1; then
      mysqldump -u root --single-transaction "$db" > "$tmp/$db.sql"
    fi
  done
  local f; for f in /var/www/pterodactyl/.env /var/www/pelican/.env /etc/pterodactyl/config.yml /etc/pelican/config.yml /etc/pufferpanel/config.json; do
    [[ -f $f ]] && { mkdir -p "$tmp/files$(dirname "$f")"; cp "$f" "$tmp/files$f"; }
  done
  tar -czf "$BACKUP_DIR/panel-$ts.tar.gz" -C "$tmp" . ; rm -rf "$tmp"; chmod 600 "$BACKUP_DIR/panel-$ts.tar.gz"
  find "$BACKUP_DIR" -name 'panel-*.tar.gz' -mtime +7 -delete
  ok "Backup written: $BACKUP_DIR/panel-$ts.tar.gz"
}

update_php_panel() { # DIR ASSET_REPO QUEUE_SERVICE
  local dir=$1 repo=$2 q=$3
  [[ -d $dir ]] || die "$dir not found. Is it installed?"
  do_backup
  cd "$dir"; php artisan down || true
  curl -fsSL "https://github.com/${repo}/releases/latest/download/panel.tar.gz" | tar -xz
  chmod -R 755 storage/* bootstrap/cache
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction -q
  php artisan view:clear; php artisan config:clear
  php artisan migrate --seed --force
  chown -R "${WEBUSER}:${WEBUSER}" "$dir"
  php artisan queue:restart; systemctl restart "$q" || true; php artisan up
}

do_update() {
  case $SUBARG in
    pterodactyl)   update_php_panel /var/www/pterodactyl pterodactyl/panel pteroq-queue ;;
    pelican)       update_php_panel /var/www/pelican pelican-dev/panel pelican-queue ;;
    wings)         systemctl stop wings; curl -fsSL -o /usr/local/bin/wings "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_${ARCH}"; chmod u+x /usr/local/bin/wings; systemctl start wings ;;
    pelican-wings) systemctl stop wings; curl -fsSL -o /usr/local/bin/wings "https://github.com/pelican-dev/wings/releases/latest/download/wings_linux_${ARCH}"; chmod u+x /usr/local/bin/wings; systemctl start wings ;;
    crafty)        local h=/var/opt/minecraft/crafty; systemctl stop crafty; runuser -u crafty -- git -C "$h/crafty-4" pull -q; runuser -u crafty -- "$h/.venv/bin/pip" install -q -r "$h/crafty-4/requirements.txt"; systemctl start crafty ;;
    pufferpanel)   if [[ $FAMILY == debian ]]; then apt-get update -qq && apt-get install -y -qq --only-upgrade pufferpanel; else dnf upgrade -y -q pufferpanel; fi ;;
    amp)           warn "Update AMP from its own web panel (Instances > Update) or with: ampinstmgr upgradeall" ; return 0 ;;
    *) die "Usage: mcdevs-panel update pterodactyl|pelican|wings|pelican-wings|crafty|pufferpanel" ;;
  esac
  ok "Updated $SUBARG"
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
      wings|pelican-wings) echo "Wings             : installed, start it after adding config.yml" ;;
      crafty)      echo "Crafty Controller : ${URL[crafty]}" ;;
      pufferpanel) echo "PufferPanel       : ${URL[pufferpanel]}" ;;
      amp)         echo "AMP               : see AMP installer output" ;;
    esac
  done
  echo "------------------------------------------------------------"
  echo "Logins and DB passwords: $CRED  (root only, delete after saving them)"
  echo "Install log:             $LOG"
  [[ -f $SELF_PATH ]] && echo "Update later:            mcdevs-panel update <panel>   |  Backup now: mcdevs-panel backup"
}

# ---------- main ----------
main() {
  parse_args "$@"
  detect_os
  case $SUBCMD in backup) do_backup; exit 0 ;; update) do_update; exit 0 ;; esac
  banner
  choose_panels; validate_panels; collect_answers; confirm_plan
  mkdir -p "$(dirname "$LOG")"; exec > >(tee -a "$LOG") 2>&1
  touch "$CRED"; chmod 600 "$CRED"   # append, never wipe logins from an earlier run
  cred "# ${BRAND} panel installer - $(date -u +%FT%TZ) - keep this file private"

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
  setup_firewall
  setup_fail2ban
  [[ -f $0 ]] && install -m 755 "$0" "$SELF_PATH" 2>/dev/null || true
  install_backup_job
  summary
}
main "$@"
