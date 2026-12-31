#!/bin/sh
# Isoliert die Container voneinander (docker-firewall.service, läuft nach jedem Docker-Start).
#
# 1. Netz „web“ als Stern: Docker blockiert dort jede Verbindung zwischen Containern (enable_icc=false).
#    Nur Traefik darf Verbindungen aufbauen. Fehlen diese Regeln, ist auch Traefik blockiert.
# 2. Container dürfen keine Ports des Hosts ansprechen (Portainer, RDP, Traefik:443, SSH, Samba ...), sonst
#    ließe sich der Stern über die Host-IP umgehen. Ausnahme: DNS (CoreDNS). Gilt für alle Compose-Netze (br-*).
set -eu

TRAEFIK_IP=10.250.1.2
BRIDGE=br-web

# Regel oben einfügen, falls sie noch fehlt
insert() {
    table=$1 chain=$2
    shift 2
    iptables -w -t "$table" -C "$chain" "$@" 2>/dev/null || iptables -w -t "$table" -I "$chain" "$@"
}

if ! iptables -w -n -L DOCKER-USER >/dev/null 2>&1; then
    echo "Kette DOCKER-USER fehlt: Docker läuft nicht oder nutzt das nftables-Backend" >&2
    exit 1
fi

# Ohne br_netfilter sieht iptables den Verkehr innerhalb einer Bridge nicht, die Isolierung wäre wirkungslos
modprobe br_netfilter 2>/dev/null || true
sysctl -qw net.bridge.bridge-nf-call-iptables=1

insert filter DOCKER-USER -i "$BRIDGE" -o "$BRIDGE" -s "$TRAEFIK_IP" -j ACCEPT
insert filter DOCKER-USER -i "$BRIDGE" -o "$BRIDGE" -d "$TRAEFIK_IP" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# mangle/PREROUTING greift vor Dockers Portweiterleitung und erfasst damit auch veröffentlichte Ports.
# Reihenfolge: insert setzt nach oben, die DNS-Ausnahmen landen also vor dem DROP.
insert mangle PREROUTING -i br-+ -m addrtype --dst-type LOCAL -m conntrack --ctstate NEW -j DROP
insert mangle PREROUTING -i br-+ -m addrtype --dst-type LOCAL -p udp --dport 53 -j ACCEPT
insert mangle PREROUTING -i br-+ -m addrtype --dst-type LOCAL -p tcp --dport 53 -j ACCEPT
