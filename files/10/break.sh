#!/bin/bash
# Поломки к занятию 10. Запускать на u-2 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Вход по SSH поломки не трогают.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs DOCS=/srv/share/docs LINK=/srv/office/docs
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ "$(hostname -s)" = u-2 ] || { echo "Эти поломки - для u-2, а вы на $(hostname -s)" >&2; exit 1; }
label() { cat "/proc/$(systemctl show -p MainPID --value office-web)/attr/current" 2> /dev/null; }

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  9) ufw status | grep -q '^Status: active' || { echo "Сначала сделайте задание 4: ufw на u-2 выключен" >&2; exit 1; }
     label | grep -q '^office-web.*(enforce)' || { echo "Сначала сделайте задание 8: office-web работает без профиля AppArmor" >&2; exit 1; }
     mkdir -p "$DOCS"; echo '<h1>Price list, January</h1>' > "$DOCS/price.html"
     ln -sfn "$DOCS" "$LINK"
     ufw insert 1 deny from 10.20.0.1 comment 'bot: too many requests' > /dev/null
     mkdir -p "$MARK"; date +%s > "$MARK/10-9"
     echo "Готово. Вечером коллега выложил документы и закрылся от бота." ;;
  9off) ufw delete deny from 10.20.0.1 > /dev/null
     rm -f "$LINK" "$DOCS/price.html" "$MARK/10-9"; rmdir "$DOCS" 2> /dev/null || true
     echo "Убрано." ;;
  *) usage ;;
esac
