#!/bin/bash
# Поломки к занятию 14. Запускать на u-1 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Вход по SSH поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
[ "$N" = 9 ] || usage
[ "$(hostname -s)" = u-1 ] || { echo "Эти поломки - для u-1, а вы на $(hostname -s)" >&2; exit 1; }

# файлы сайтов: включённые, без повторов; ссылка заменяется самим файлом
SITES=$(find /etc/nginx/sites-enabled /etc/nginx/conf.d /etc/nginx/nginx.conf \( -type f -o -type l \) -exec readlink -e {} + 2>/dev/null | sort -u)
in_sites() { grep -lE "$1" $SITES 2>/dev/null || true; }
POOL=$(ls /etc/php/*/fpm/pool.d/www.conf 2>/dev/null | tail -n 1 || true)
VER=$(sed -E 's#^/etc/php/([^/]+)/.*#\1#' <<< "$POOL")
# пауза: сразу после reload первый запрос ещё может попасть к Nginx со старой настройкой
apply() { nginx -t 2> /dev/null && systemctl reload nginx; systemctl restart "php$VER-fpm"; sleep 1; }
P1='10\.20\.0\.12:8008([^0-9]|$)'
P2='^[[:space:]]*root[[:space:]]+/var/www/phone/?;'
P3='^listen\.owner[[:space:]]*=[[:space:]]*root|^listen[[:space:]]*=[[:space:]]*([^[:space:]]*:)?9009[[:space:]]*$'

if [ "$OFF" = off ]; then
  for f in $(in_sites "$P1"); do sed -i 's/10\.20\.0\.12:8008/10.20.0.12:8080/' "$f"; done
  for f in $(in_sites "$P2"); do sed -i -E 's#(root[[:space:]]+/var/www/phone)/?;#\1s;#' "$f"; done
  [ -z "$POOL" ] || { sed -i -E 's/^(listen\.(owner|group)[[:space:]]*=[[:space:]]*)root/\1www-data/; s/^(listen[[:space:]]*=[[:space:]]*([^[:space:]]*:)?)9009[[:space:]]*$/\19000/' "$POOL"; apply; }
  rm -f "$MARK/14-9"; echo "Убрано."; exit 0
fi

if [ -e "$MARK/14-9" ] && [ -n "$(in_sites "$P1")$(in_sites "$P2")$(grep -lE "$P3" "$POOL" 2>/dev/null)" ]; then
  echo "Поломка уже на месте, второй раз не нужно."; exit 0; fi
for s in portal phones; do
  curl -ksf -m 10 -o /dev/null --resolve "$s.office.internal:443:10.20.0.1" "https://$s.office.internal/" ||
    { echo "Сначала доделайте задание 8: https://$s.office.internal/ не отвечает" >&2; exit 1; }
done
A=$(in_sites '10\.20\.0\.12:8080') B=$(in_sites '^[[:space:]]*root[[:space:]]+/var/www/phones/?;')
[ -n "$A" ] && [ -n "$B" ] && [ -n "$POOL" ] ||
  { echo "Не нашёл в файлах сайтов адрес 10.20.0.12:8080 или root /var/www/phones; в отдельной строке" >&2; exit 1; }
for f in $A; do sed -i 's/10\.20\.0\.12:8080/10.20.0.12:8008/' "$f"; done
for f in $B; do sed -i -E 's#(root[[:space:]]+/var/www/phone)s/?;#\1;#' "$f"; done
if grep -qE '^listen[[:space:]]*=[[:space:]]*([^[:space:]]*:)?9000[[:space:]]*$' "$POOL"; then sed -i -E 's/^(listen[[:space:]]*=[[:space:]]*([^[:space:]]*:)?)9000[[:space:]]*$/\19009/' "$POOL"
else sed -i -E 's/^;?(listen\.(owner|group)[[:space:]]*=[[:space:]]*).*/\1root/' "$POOL"; fi
apply
mkdir -p "$MARK"; date +%s > "$MARK/14-9"
echo "Готово. Коллега навёл порядок и ушёл домой."
