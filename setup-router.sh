#!/usr/bin/env bash
# =============================================================================
# setup-router.sh - Transformer un Debian 13 en routeur (SNAT + DNAT) avec UFW
# =============================================================================
# Usage :   sudo ./setup-router.sh            (utilise les valeurs ci-dessous)
#           sudo ./setup-router.sh -c ma.conf (charge un fichier de config)
#           sudo ./setup-router.sh -n         (dry-run : affiche sans appliquer)
#
# Toute variable peut aussi etre surchargee depuis l'environnement :
#   sudo LAN_IP=10.1.1.1 WAN_IP=192.168.0.50 ./setup-router.sh
# =============================================================================

set -euo pipefail

# ----------------------------- VARIABLES A MODIFIER --------------------------

# --- Etapes a executer (yes/no) ---
CONFIGURE_APT="${CONFIGURE_APT:-yes}"          # reecrire /etc/apt/sources.list
CONFIGURE_SUDO="${CONFIGURE_SUDO:-yes}"        # installer sudo + ajouter l'utilisateur
CONFIGURE_NETWORK="${CONFIGURE_NETWORK:-yes}"  # ecrire /etc/network/interfaces
ENABLE_SNAT="${ENABLE_SNAT:-yes}"              # LAN -> exterieur
ENABLE_DNAT="${ENABLE_DNAT:-yes}"              # adresse publique -> serveur web

# --- Debian / APT ---
DEBIAN_CODENAME="${DEBIAN_CODENAME:-trixie}"   # Debian 13
APT_MIRROR="${APT_MIRROR:-https://deb.debian.org/debian}"
APT_SECURITY_MIRROR="${APT_SECURITY_MIRROR:-https://security.debian.org/debian-security}"
APT_COMPONENTS="${APT_COMPONENTS:-main contrib non-free non-free-firmware}"

# --- Utilisateur a ajouter au groupe sudo ---
SUDO_USER_NAME="${SUDO_USER_NAME:-adminlocal}"

# --- Interfaces reseau (voir `ip a`) ---
LAN_IF="${LAN_IF:-eno1}"                       # interface cote LAN (ethernet)
WAN_IF="${WAN_IF:-wlx002df45b569c}"            # interface cote WAN (dongle wifi)

# --- Reseau LAN ---
LAN_IP="${LAN_IP:-192.168.67.1}"               # IP du routeur sur le LAN
LAN_NETMASK="${LAN_NETMASK:-255.255.255.0}"
LAN_CIDR="${LAN_CIDR:-192.168.67.0/24}"        # reseau LAN en notation CIDR

# --- Cote WAN ---
WAN_IP="${WAN_IP:-10.0.0.168}"                 # IP du routeur cote WAN (SNAT/DNAT)
NAT_MODE="${NAT_MODE:-snat}"                   # snat (IP WAN fixe) | masquerade (IP WAN dynamique)
WIFI_SSID="${WIFI_SSID:-NOM_DU_WIFI}"
WIFI_PSK="${WIFI_PSK:-}"                       # vide = demande interactive (recommande)

# --- Pare-feu ---
SSH_PORT="${SSH_PORT:-22}"
LAN_OUT_TCP_PORTS="${LAN_OUT_TCP_PORTS:-80,443}"  # ports TCP autorises LAN -> internet
LAN_OUT_DNS_PORT="${LAN_OUT_DNS_PORT:-53}"        # DNS (tcp+udp)

# --- DNAT : redirection vers le serveur web ---
WEB_SERVER_IP="${WEB_SERVER_IP:-192.168.67.2}"
WEB_PORTS="${WEB_PORTS:-80,443}"

# ----------------------------- FIN DES VARIABLES -----------------------------

DRY_RUN=0
NAT_MARK_BEGIN="# BEGIN ROUTER-NAT (gere par setup-router.sh)"
NAT_MARK_END="# END ROUTER-NAT"
BEFORE_RULES="/etc/ufw/before.rules"

log()  { printf '\033[1;34m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

run() {
  if [[ $DRY_RUN -eq 1 ]]; then printf '  (dry-run) %s\n' "$*"; else "$@"; fi
}

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while getopts "c:nh" opt; do
  case $opt in
    c) # shellcheck disable=SC1090
       source "$OPTARG" ;;
    n) DRY_RUN=1 ;;
    h|*) usage ;;
  esac
done

[[ $EUID -eq 0 ]] || die "Ce script doit etre lance en root (sudo)."
[[ -r /etc/debian_version ]] || die "Systeme non Debian."
[[ $NAT_MODE =~ ^(snat|masquerade)$ ]] || die "NAT_MODE doit valoir 'snat' ou 'masquerade'."

# -----------------------------------------------------------------------------
step_apt() {
  log "1. Configuration des sources APT (${DEBIAN_CODENAME})"
  [[ -f /etc/apt/sources.list ]] && run cp -a /etc/apt/sources.list "/etc/apt/sources.list.bak.$(date +%s)"
  if [[ $DRY_RUN -eq 0 ]]; then
    cat > /etc/apt/sources.list <<EOF
deb ${APT_MIRROR} ${DEBIAN_CODENAME} ${APT_COMPONENTS}
deb ${APT_MIRROR} ${DEBIAN_CODENAME}-updates ${APT_COMPONENTS}
deb ${APT_SECURITY_MIRROR} ${DEBIAN_CODENAME}-security ${APT_COMPONENTS}
EOF
  fi
  run apt-get update
}

step_sudo() {
  log "2. Installation de sudo et ajout de ${SUDO_USER_NAME}"
  run apt-get install -y sudo
  if id "$SUDO_USER_NAME" &>/dev/null; then
    run adduser "$SUDO_USER_NAME" sudo
  else
    warn "Utilisateur '${SUDO_USER_NAME}' introuvable, etape ignoree."
  fi
}

step_packages() {
  log "3a. Installation des paquets necessaires"
  run apt-get install -y wpasupplicant wireless-tools curl iptables ufw
}

step_network() {
  log "3b. Configuration reseau (/etc/network/interfaces)"
  if [[ -z $WIFI_PSK && $DRY_RUN -eq 0 ]]; then
    read -r -s -p "Mot de passe du wifi '${WIFI_SSID}' : " WIFI_PSK; echo
  fi
  [[ -f /etc/network/interfaces ]] && run cp -a /etc/network/interfaces "/etc/network/interfaces.bak.$(date +%s)"
  if [[ $DRY_RUN -eq 0 ]]; then
    cat > /etc/network/interfaces <<EOF
auto lo
iface lo inet loopback

auto ${LAN_IF}
iface ${LAN_IF} inet static
    address ${LAN_IP}
    netmask ${LAN_NETMASK}

allow-hotplug ${WAN_IF}
iface ${WAN_IF} inet dhcp
    wpa-ssid ${WIFI_SSID}
    wpa-psk ${WIFI_PSK}
EOF
    chmod 600 /etc/network/interfaces   # contient le mot de passe wifi
  fi
  warn "Le reseau sera applique au prochain redemarrage (ou : systemctl restart networking)."
}

step_ufw_base() {
  log "4. Installation et activation de UFW"
  run ufw allow "${SSH_PORT}/tcp"          # evite le lockout SSH
  run ufw --force enable
}

step_forwarding() {
  log "5. Activation de l'IP forwarding"
  run sed -i 's|^#\?net/ipv4/ip_forward=.*|net/ipv4/ip_forward=1|' /etc/ufw/sysctl.conf
  run sysctl -w net.ipv4.ip_forward=1
  run ufw default deny routed
}

build_nat_block() {
  echo "$NAT_MARK_BEGIN"
  echo "*nat"
  echo ":PREROUTING ACCEPT [0:0]"
  echo ":POSTROUTING ACCEPT [0:0]"
  if [[ $ENABLE_DNAT == yes ]]; then
    echo "-A PREROUTING -d ${WAN_IP} -p tcp -m multiport --dports ${WEB_PORTS} -j DNAT --to-destination ${WEB_SERVER_IP}"
  fi
  if [[ $ENABLE_SNAT == yes ]]; then
    if [[ $NAT_MODE == snat ]]; then
      echo "-A POSTROUTING -s ${LAN_CIDR} ! -d ${LAN_CIDR} -j SNAT --to-source ${WAN_IP}"
    else
      echo "-A POSTROUTING -s ${LAN_CIDR} ! -d ${LAN_CIDR} -o ${WAN_IF} -j MASQUERADE"
    fi
  fi
  echo "COMMIT"
  echo "$NAT_MARK_END"
  echo
}

step_nat() {
  log "5/6. Ecriture du bloc NAT dans ${BEFORE_RULES} (idempotent)"
  if [[ $DRY_RUN -eq 1 ]]; then build_nat_block | sed 's/^/  (dry-run) /'; return; fi
  cp -a "$BEFORE_RULES" "${BEFORE_RULES}.bak.$(date +%s)"
  # Supprime un ancien bloc gere par ce script, puis insere le nouveau en tete
  sed -i "/^${NAT_MARK_BEGIN//\//\\/}/,/^${NAT_MARK_END}/d" "$BEFORE_RULES"
  local tmp; tmp="$(mktemp)"
  { build_nat_block; cat "$BEFORE_RULES"; } > "$tmp"
  cat "$tmp" > "$BEFORE_RULES"; rm -f "$tmp"
}

step_rules() {
  if [[ $ENABLE_SNAT == yes ]]; then
    log "5.1 Flux LAN -> exterieur (DNS + ${LAN_OUT_TCP_PORTS})"
    run ufw route allow from "$LAN_CIDR" to any port "$LAN_OUT_DNS_PORT"
    run ufw route allow from "$LAN_CIDR" to any port "$LAN_OUT_TCP_PORTS" proto tcp
  fi
  if [[ $ENABLE_DNAT == yes ]]; then
    log "6.1 Flux exterieur -> serveur web ${WEB_SERVER_IP}:${WEB_PORTS}"
    run ufw route allow proto tcp from any to "$WEB_SERVER_IP" port "$WEB_PORTS"
  fi
  run ufw reload
}

# -----------------------------------------------------------------------------
[[ $CONFIGURE_APT     == yes ]] && step_apt
[[ $CONFIGURE_SUDO    == yes ]] && step_sudo
step_packages
[[ $CONFIGURE_NETWORK == yes ]] && step_network
step_ufw_base
step_forwarding
if [[ $ENABLE_SNAT == yes || $ENABLE_DNAT == yes ]]; then step_nat; fi
step_rules

log "Termine. Verification : sudo ufw status verbose ; sudo iptables -t nat -S"
