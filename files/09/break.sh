#!/bin/bash
# Поломки к занятию 9. Запускать на u-1 с sudo:
#   break.sh N        сломать для задания N
#   break.sh N off    убрать всё, что создала поломка N
# Не читайте файл до решения: в нём ответы. Сеть, по которой вы вошли, поломки не трогают.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs
ZONES=/etc/bind/named.conf.local KEA=/etc/kea/kea-dhcp4.conf LEASES=/var/lib/kea/kea-leases4.csv
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ "$(hostname -s)" = u-1 ] || { echo "Эти поломки - для u-1, а вы на $(hostname -s)" >&2; exit 1; }
mark() { mkdir -p "$MARK"; date +%s > "$MARK/09-$N"; }

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  9) grep -qE '^[[:space:]]*file "[^"]*office[^"]*";' "$ZONES" || { echo "Сначала сделайте задание 3: нет своей зоны в $ZONES" >&2; exit 1; }
     grep -qi '00:15:5d:53:20:0d' "$KEA" || { echo "Сначала сделайте задание 8: нет резервации в $KEA" >&2; exit 1; }
     sed -i -E '/^[[:space:]]*file "[^"]*office[^"]*";/s/;//' "$ZONES"
     sed -i 's/00:15:5d:53:20:0d/00:15:5d:53:20:d0/I' "$KEA"
     systemctl restart named 2> /dev/null || true
     systemctl restart kea-dhcp4-server || true
     mark; echo "Готово. Ночью кто-то правил настройки на u-1." ;;
  9off) sed -i -E '/^[[:space:]]*file "[^"]*office[^"]*"[[:space:]]*$/s/"[[:space:]]*$/";/' "$ZONES"
     sed -i 's/00:15:5d:53:20:d0/00:15:5d:53:20:0d/' "$KEA"
     systemctl reset-failed named 2> /dev/null || true
     systemctl restart named kea-dhcp4-server; rm -f "$MARK/09-9"; echo "Убрано." ;;
  14) grep -q '10\.20\.0\.100 *- *10\.20\.0\.199' "$KEA" || { echo "Сначала сделайте задание 7: в $KEA нужен пул 10.20.0.100 - 10.20.0.199" >&2; exit 1; }
     systemctl stop kea-dhcp4-server
     sed -i -E 's/10\.20\.0\.100 *- *10\.20\.0\.199/10.20.0.100 - 10.20.0.101/' "$KEA"
     end=$(($(date +%s) + 86400))
     for i in 0 1; do echo "10.20.0.10$i,02:00:00:09:14:0$i,,86400,$end,1,0,0,tablet-$i,0,,0" >> "$LEASES"; done
     systemctl start kea-dhcp4-server
     mark; echo "Готово. В офис принесли два планшета." ;;
  14off) systemctl stop kea-dhcp4-server
     sed -i -E 's/10\.20\.0\.100 *- *10\.20\.0\.101/10.20.0.100 - 10.20.0.199/' "$KEA"
     sed -i '/,02:00:00:09:14:0[01],/d' "$LEASES"
     systemctl start kea-dhcp4-server; rm -f "$MARK/09-14"; echo "Убрано." ;;
  *) usage ;;
esac
