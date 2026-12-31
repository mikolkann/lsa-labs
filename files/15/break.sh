#!/bin/bash
# Поломки к занятию 15. Запускать на u-2 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Данные в базе поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
[ "$N" = 9 ] || usage
[ "$(hostname -s)" = u-2 ] || { echo "Эти поломки - для u-2, а вы на $(hostname -s)" >&2; exit 1; }
cd /

TUNE=/etc/mysql/mariadb.conf.d/95-tuning.cnf
HERE='10.20.0.1' THERE='10.20.0.11'
sql()  { mariadb -N -e "$1"; }
user() { [ "$(sql "SELECT COUNT(*) FROM mysql.user WHERE user='phones' AND host='$1'")" = 1 ]; }
# файл, из которого база берёт адрес: последний прочитанный с такой строкой
bindfile() { grep -lE '^[[:space:]]*bind[-_]address[[:space:]]*=' /etc/mysql/conf.d/*.cnf /etc/mysql/mariadb.conf.d/*.cnf 2>/dev/null | tail -n 1; }
listens()  { ss -ltnH 'sport = :3306' | grep -qE '10\.20\.0\.12:3306|0\.0\.0\.0:3306|\*:3306'; }

if [ "$OFF" = off ]; then
  rm -f "$TUNE"
  sed -i -E 's/^([[:space:]]*)max_conections/\1max_connections/' /etc/mysql/mariadb.conf.d/*.cnf
  if [ -s "$MARK/15-9.bind" ]; then
    { read -r F; read -r L; } < "$MARK/15-9.bind"
    if [ -f "$F" ]; then
      if grep -qE '^[[:space:]]*bind[-_]address' "$F"; then sed -i -E "s/^[[:space:]]*bind[-_]address.*/$L/" "$F"
      else printf '%s\n' "$L" >> "$F"; fi
    fi
  fi
  systemctl reset-failed mariadb 2>/dev/null || true
  systemctl restart mariadb
  if ! user $HERE && user $THERE; then sql "RENAME USER 'phones'@'$THERE' TO 'phones'@'$HERE'"; fi
  rm -f "$MARK/15-9" "$MARK/15-9.bind"; echo "Убрано."; exit 0
fi

if [ -e "$MARK/15-9" ]; then
  if ! systemctl -q is-active mariadb || ! listens || ! user $HERE; then
    echo "Поломка уже на месте, второй раз не нужно."; exit 0; fi
fi
systemctl -q is-active mariadb || { echo "MariaDB не работает: сначала sudo systemctl start mariadb" >&2; exit 1; }
user $HERE || { echo "Нет учётной записи 'phones'@'$HERE': сначала задание 4" >&2; exit 1; }
F=$(bindfile)
[ -n "$F" ] && listens || { echo "База не слушает 10.20.0.12: сначала задание 3" >&2; exit 1; }
[ -s /srv/backup/db/phones.sql ] || { echo "Нет копии /srv/backup/db/phones.sql: сначала задание 7" >&2; exit 1; }
curl -ksf -m 10 --resolve phones.office.internal:443:10.20.0.1 https://phones.office.internal/ | grep -q anna ||
  { echo "Справочник не отвечает: сначала доделайте задания 6 и 8" >&2; exit 1; }

mkdir -p "$MARK"
L=$(grep -E '^[[:space:]]*bind[-_]address' "$F" | tail -n 1 | sed 's/[&/\]/\\&/g')
printf '%s\n%s\n' "$F" "$L" > "$MARK/15-9.bind"
date +%s > "$MARK/15-9"
if user $THERE; then sql "DROP USER 'phones'@'$THERE'"; fi
sql "RENAME USER 'phones'@'$HERE' TO 'phones'@'$THERE'"
sed -i -E 's/^([[:space:]]*bind[-_]address[[:space:]]*=).*/\1 127.0.0.1/' "$F"
printf '# speed up\n[mariadbd]\nmax_conections = 300\n' > "$TUNE"
chmod 644 "$TUNE"
systemctl restart mariadb 2>/dev/null || true
echo "Готово. Коллега ускорил базу и ушёл домой."
