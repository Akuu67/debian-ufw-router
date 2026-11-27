# debian-ufw-router

Transforme un Debian 13 (trixie) en routeur avec **UFW** : accès internet du LAN (SNAT) et redirection de l'adresse publique vers un serveur web (DNAT).

Basé sur la documentation « Routing sur Debian avec UFW » (Emma Caulee & Arnaud Brechenmacher, Bachelor AIS 2026).

## Schéma

```
LAN 192.168.67.0/24 ── eno1 [ Debian routeur ] wlx… ── WAN 10.0.0.168
                                                   │
                         DNAT 80/443 → serveur web 192.168.67.2
```

## Utilisation

```bash
git clone https://github.com/<ton-user>/debian-ufw-router.git
cd debian-ufw-router
cp config.example.conf ma.conf && nano ma.conf   # adapter les variables
sudo ./setup-router.sh -n -c ma.conf             # dry-run
sudo ./setup-router.sh -c ma.conf                # application
```

Les variables peuvent aussi être passées en ligne de commande :
`sudo LAN_IP=10.1.1.1 WAN_IP=192.168.0.50 ./setup-router.sh`

## Variables principales

| Variable | Défaut | Rôle |
|---|---|---|
| `LAN_IF` / `WAN_IF` | `eno1` / `wlx002df45b569c` | Interfaces (voir `ip a`) |
| `LAN_IP`, `LAN_NETMASK`, `LAN_CIDR` | `192.168.67.1`, `255.255.255.0`, `192.168.67.0/24` | Réseau LAN |
| `WAN_IP` | `10.0.0.168` | IP WAN utilisée pour SNAT/DNAT |
| `NAT_MODE` | `snat` | `snat` (IP fixe) ou `masquerade` (IP dynamique) |
| `WIFI_SSID` / `WIFI_PSK` | – | Wifi du WAN (PSK demandé si vide) |
| `WEB_SERVER_IP` / `WEB_PORTS` | `192.168.67.2` / `80,443` | Cible du DNAT |
| `LAN_OUT_TCP_PORTS` | `80,443` | Ports autorisés LAN → internet (+ DNS 53) |
| `SSH_PORT` | `22` | Autorisé avant activation d'UFW |
| `CONFIGURE_APT/SUDO/NETWORK`, `ENABLE_SNAT/DNAT` | `yes` | Activer/désactiver des étapes |

## Ce que fait le script

1. Sources APT Debian (`main contrib non-free non-free-firmware`)
2. Installation de `sudo` et ajout de l'utilisateur
3. Paquets (`wpasupplicant`, `wireless-tools`, `curl`, `iptables`, `ufw`) et `/etc/network/interfaces`
4. UFW : autorise SSH puis active le pare-feu
5. IP forwarding + `ufw default deny routed` + bloc NAT dans `/etc/ufw/before.rules`
6. Règles `ufw route` (DNS, web sortant, DNAT entrant) et `ufw reload`

Le bloc NAT est délimité par des marqueurs : relancer le script le **remplace** au lieu de l'empiler. Des sauvegardes `.bak.<timestamp>` des fichiers modifiés sont créées.

## Vérification

```bash
sudo ufw status verbose
sudo iptables -t nat -S
sysctl net.ipv4.ip_forward
```

## ⚠️ Sécurité

- Le fichier `/etc/network/interfaces` contient le mot de passe wifi : le script le passe en `chmod 600`.
- Ne commitez jamais un `.conf` contenant un vrai mot de passe (déjà exclu par `.gitignore`).
- Testez d'abord en VM ou avec `-n` : une mauvaise config réseau peut vous couper l'accès distant.

## Licence

MIT
