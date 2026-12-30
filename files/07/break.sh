#!/bin/bash
# Поломки к занятию 7. Запускать с sudo:
#   break.sh N        сломать для задания N
#   break.sh N off    убрать всё, что создала поломка N
# Не читайте файл до решения: в нём ответы. Сеть, по которой вы вошли, поломки не трогают.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs LIB=/usr/local/lib/lab07
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
node() { [ "$(hostname -s)" = "$1" ] || { echo "Эта поломка - для $1, а вы на $(hostname -s)" >&2; exit 1; }; }
mark() { mkdir -p "$MARK"; date +%s > "$MARK/07-$N"; }

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  3) node u-2
     mkdir -p "$LIB/stat"
     echo "Office statistics: 42 visitors today" > "$LIB/stat/index.html"
     cat > /etc/systemd/system/office-stat.service <<'E'
[Unit]
Description=Office statistics

[Service]
DynamicUser=yes
ExecStart=/usr/bin/python3 -m http.server 8090 --bind 127.0.0.1 --directory /usr/local/lib/lab07/stat
E
     systemctl daemon-reload
     systemctl restart office-stat
     mark; echo "Готово. На u-2 появилась служба статистики, порт 8090." ;;
  3off) node u-2
     systemctl stop office-stat 2> /dev/null || true
     systemctl revert office-stat > /dev/null 2>&1 || true
     rm -rf /etc/systemd/system/office-stat.service /etc/systemd/system/office-stat.service.d "$LIB" "$MARK/07-3"
     systemctl daemon-reload; echo "Убрано." ;;
  7) node u-3
     (umask 077; cat > /etc/netplan/70-dns.yaml) <<'E'
network:
  version: 2
  ethernets:
    eth1:
      dhcp4-overrides:
        use-dns: false
      nameservers:
        addresses: [192.0.2.53]
E
     netplan apply
     mark; echo "Готово. Попробуйте открыть любой сайт с u-3." ;;
  7off) node u-3
     rm -f /etc/netplan/70-dns.yaml "$MARK/07-7"; netplan apply; echo "Убрано." ;;
  *) usage ;;
esac
