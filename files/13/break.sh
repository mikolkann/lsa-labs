#!/bin/bash
# Поломки к занятию 13. Запускать на u-1 и на u-2 с sudo:
#   break.sh 8        сломать для задания 8
#   break.sh 8 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Вход по SSH поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs CONF=/etc/wireguard/wg0.conf PLAN=/etc/netplan/90-vpn.yaml
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
[ "$N" = 8 ] || usage

case "$(hostname -s)$OFF" in
  u-1) if [ -e "$MARK/13-8" ] && grep -qE '^[[:space:]]*AllowedIPs.*10\.13\.0\.3' "$CONF" &&
          ! grep -qE '^[[:space:]]*AllowedIPs.*10\.13\.0\.2' "$CONF"; then
         echo "Поломка уже на месте, второй раз не нужно."; exit 0; fi
     wg show wg0 > /dev/null 2>&1 && grep -qE '^[[:space:]]*AllowedIPs.*10\.13\.0\.2(/32|[[:space:],]|$)' "$CONF" ||
         { echo "Сначала сделайте задания 3 и 4: туннель wg0 на u-1 не работает или в $CONF нет 10.13.0.2/32" >&2; exit 1; }
     sed -i -E '/^[[:space:]]*AllowedIPs/ s#10\.13\.0\.2(/32)?#10.13.0.3/32#' "$CONF"
     systemctl reload wg-quick@wg0
     mkdir -p "$MARK"; date +%s > "$MARK/13-8"
     echo "Готово. Коллега причесал настройки VPN и ушёл домой." ;;
  u-1off) sed -i -E '/^[[:space:]]*AllowedIPs/ s#10\.13\.0\.3/32#10.13.0.2/32#' "$CONF"
     systemctl reload wg-quick@wg0
     rm -f "$MARK/13-8"
     echo "Убрано." ;;
  u-2) (umask 077; cat > "$PLAN" <<'Y'
network:
  version: 2
  ethernets:
    eth0:
      routes:
        - to: 10.13.0.0/24
          via: 192.168.83.1
Y
     )
     netplan apply 2> /dev/null
     mkdir -p "$MARK"; date +%s > "$MARK/13-8"
     echo "Готово. Коллега помог с VPN и ушёл домой." ;;
  u-2off) rm -f "$PLAN" "$MARK/13-8"; netplan apply 2> /dev/null
     echo "Убрано." ;;
  *) echo "Эти поломки - для u-1 и u-2, а вы на $(hostname -s)" >&2; exit 1 ;;
esac
