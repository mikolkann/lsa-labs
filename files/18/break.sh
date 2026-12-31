#!/bin/bash
# Аварии к занятию 18. Запускать с sudo:
#   break.sh 6        авария для задания 6: на u-1
#   break.sh 7        авария для задания 7: на u-2
#   break.sh N off    вернуть всё, что испортила авария
# Не читайте файл до решения: в нём ответы. Вход по SSH и сами данные авария не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs NODE=$(hostname -s)
usage() { sed -n '2,5s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
export LC_ALL=C.UTF-8
cd /
mkdir -p "$MARK"
need() { [ "$NODE" = "$1" ] || { echo "Эта авария - для $1, а вы на $NODE" >&2; exit 1; }; }
again() { echo "Авария уже идёт, второй раз не нужно. Вернуть всё как было: break.sh $N off"; exit 0; }
OLD=$MARK/18-$N.old
rule() { eval "ufw $1 ${2#ufw }" > /dev/null; }     # $2 - строка из ufw show added

case "$N" in
6)
  need u-1
  ZONES=/etc/bind/named.conf.local CNF=/srv/phones/db.cnf
  ZONE=$(sed -nE '/^[[:space:]]*(\/\/|#)/d; s/.*file "([^"]*office[^"]*)".*/\1/p' $ZONES | head -n 1)
  web() { ufw show added | grep '^ufw allow' | grep -E '(^|[ ,])443([ ,/]|$)|Nginx' | grep -vE 'wg0|192\.168\.83|10\.13\.' || true; }
  BAD='^printer[[:space:]].*10\.20\.0\.300'
  closed() { ! runuser -u www-data -- cat $CNF > /dev/null 2>&1; }
  if [ "$OFF" = off ]; then
    if [ -e "$MARK/18-6" ]; then
      if grep -qE "$BAD" "$ZONE"; then sed -i -E "/$BAD/d" "$ZONE"; fi
      systemctl restart named
      if [ -z "$(web)" ] && [ -s "$OLD" ]; then while read -r r; do rule '' "$r"; done < "$OLD"; fi
      if closed; then chown root:www-data $CNF; chmod 640 $CNF; fi
    fi
    rm -f "$MARK/18-6" "$OLD"; echo "Убрано."; exit 0
  fi
  if [ -e "$MARK/18-6" ] && { grep -qE "$BAD" "$ZONE" || [ -z "$(web)" ] || closed; }; then again; fi
  [ -s "$ZONE" ] || { echo "Не нашёл файл зоны office.internal в $ZONES: сначала занятие 9" >&2; exit 1; }
  [ -n "$(web)" ] || { echo "Нет правила ufw, которое пускает офис на 443: сначала занятие 14" >&2; exit 1; }
  for s in portal phones; do
    curl -ksf -m 10 -o /dev/null --resolve "$s.office.internal:443:10.20.0.1" "https://$s.office.internal/" ||
      { echo "https://$s.office.internal/ не отвечает и без аварии: сначала почините" >&2; exit 1; }
  done
  web > "$OLD"
  date +%s > "$MARK/18-6"
  # последняя строка зоны может быть без перевода строки
  [ -z "$(tail -c 1 "$ZONE")" ] || echo >> "$ZONE"
  printf 'printer IN A     10.20.0.300\n' >> "$ZONE"
  systemctl restart named 2> /dev/null || true
  while read -r r; do rule delete "$r"; done < "$OLD"
  chown root:root $CNF; chmod 600 $CNF
  echo "Готово. На часах $(date +%H:%M), звонит Анна."
  ;;
7)
  need u-2
  DIR=/srv/share/team
  GRP=$(getent group staff@corp.internal | cut -d: -f3 || true)
  row()  { awk '$1 !~ /^#/ && $2 == "/srv/db"' /etc/fstab; }
  open() { ufw show added | grep -E '^ufw allow 3306' || true; }
  if [ "$OFF" = off ]; then
    if [ -e "$MARK/18-7" ]; then
      if [ -z "$(row)" ]; then cat "$OLD" >> /etc/fstab; fi
      systemctl daemon-reload
      if ! mountpoint -q /srv/db; then systemctl stop mariadb; mount /srv/db; fi
      systemctl reset-failed mariadb 2> /dev/null || true
      systemctl start mariadb
      if [ "$(stat -c %g $DIR)" = 50 ]; then chgrp staff@corp.internal $DIR; chmod g+s $DIR; fi
      if [ -n "$(open)" ]; then ufw delete allow 3306/tcp > /dev/null; fi
    fi
    rm -f "$MARK/18-7" "$OLD"; echo "Убрано."; exit 0
  fi
  if [ -e "$MARK/18-7" ] && { [ -z "$(row)" ] || ! mountpoint -q /srv/db || [ "$(stat -c %g $DIR)" = 50 ] || [ -n "$(open)" ]; }; then again; fi
  [ -n "$GRP" ] || { echo "Группа staff@corp.internal не находится. Включена ли u-4? Подождите 2-3 минуты" >&2; exit 1; }
  [ "$(stat -c %g $DIR)" = "$GRP" ] || { echo "У $DIR не та группа и без аварии: сначала почините, занятие 12" >&2; exit 1; }
  [ -n "$(row)" ] && mountpoint -q /srv/db || { echo "/srv/db не подключён или его нет в /etc/fstab: сначала почините, занятие 4" >&2; exit 1; }
  systemctl -q is-active mariadb && [ -d /srv/db/mariadb ] || { echo "База не работает и без аварии: сначала почините, занятие 15" >&2; exit 1; }
  row > "$OLD"
  date +%s > "$MARK/18-7"
  sed -i -E '/^[^#[:space:]]+[[:space:]]+\/srv\/db[[:space:]]/d' /etc/fstab
  systemctl stop mariadb
  umount /srv/db || { cat "$OLD" >> /etc/fstab; systemctl start mariadb; rm -f "$MARK/18-7" "$OLD"; echo "Не вышло: /srv/db занят. Закройте программы, которые там открыты (sudo lsof +f -- /srv/db), и запустите ещё раз" >&2; exit 1; }
  systemctl daemon-reload
  systemctl start mariadb 2> /dev/null || true
  chgrp 50 $DIR
  ufw allow 3306/tcp comment 'db test' > /dev/null
  echo "Готово. На часах $(date +%H:%M), звонят сразу двое."
  ;;
*) usage ;;
esac
