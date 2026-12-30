#!/bin/bash
# Поломки к занятию 12. Запускать на u-2 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Вход по SSH и чужие папки поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs DIR=/srv/share/team
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ "$(hostname -s)" = u-2 ] || { echo "Эти поломки - для u-2, а вы на $(hostname -s)" >&2; exit 1; }

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  9) exportfs -s 2> /dev/null | grep -q "^$DIR " && [ -g "$DIR" ] || { echo "Сначала сделайте задание 1: папки $DIR нет, нет бита setgid или она не отдаётся по NFS" >&2; exit 1; }
     exportfs -ua
     chmod g-s "$DIR"
     mkdir -p "$MARK"; date +%s > "$MARK/12-9"
     echo "Готово. Коллега навёл порядок в папке и ушёл домой." ;;
  9off) chmod g+s "$DIR"; exportfs -ra; rm -f "$MARK/12-9"
     echo "Убрано." ;;
  *) usage ;;
esac
