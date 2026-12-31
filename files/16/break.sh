#!/bin/bash
# Поломки к занятию 16. Запускать на u-2 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Сами копии поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
[ "$N" = 9 ] || usage
[ "$(hostname -s)" = u-2 ] || { echo "Эти поломки - для u-2, а вы на $(hostname -s)" >&2; exit 1; }
cd /

export RESTIC_REPOSITORY=/srv/backup/restic RESTIC_PASSWORD_FILE=/etc/restic/password RESTIC_CACHE_DIR=/var/cache/restic
P=$RESTIC_PASSWORD_FILE OLD=$MARK/16-9.password STAMP=/var/lib/lsa/backup.ok
opens()  { restic --no-lock cat config > /dev/null 2>&1; }
locks()  { find "$RESTIC_REPOSITORY/locks" -type f ! -name '*-tmp-*' | wc -l; }
timer()  { systemctl -q is-enabled office-backup.timer 2>/dev/null && systemctl -q is-active office-backup.timer; }

if [ "$OFF" = off ]; then
  if [ -s "$OLD" ] && ! opens; then cat "$OLD" > "$P"; fi
  restic unlock > /dev/null || { echo "Пароль в $P не подходит к хранилищу: впишите свой" >&2; exit 1; }
  systemctl -q enable --now office-backup.timer
  rm -f "$OLD" "$MARK/16-9"
  systemctl start office-backup || { echo "Поломка убрана, но копия не снимается: sudo journalctl -u office-backup -n 20" >&2; exit 1; }
  echo "Убрано."; exit 0
fi

if [ -e "$MARK/16-9" ] && { ! timer || ! opens || [ "$(locks)" -gt 0 ]; }; then
  echo "Поломка уже на месте, второй раз не нужно."; exit 0
fi
[ -e "$STAMP" ] || { echo "Нет отметки $STAMP: сначала задания 6 и 7" >&2; exit 1; }
timer || { echo "Таймер office-backup.timer не включён: сначала задание 7" >&2; exit 1; }
opens || { echo "Хранилище $RESTIC_REPOSITORY не открывается с паролем из $P: сначала задание 1" >&2; exit 1; }
[ "$(systemctl is-active office-backup)" = inactive ] || { echo "Копия снимается прямо сейчас или не удалась: sudo systemctl status office-backup" >&2; exit 1; }

mkdir -p "$MARK"
# замок, оставшийся от убитой программы
for _ in $(seq 30); do
  restic check --read-data > /dev/null 2>&1 & PID=$!
  while kill -0 $PID 2>/dev/null && [ "$(locks)" = 0 ]; do :; done
  kill -9 $PID 2>/dev/null || true
  wait $PID 2>/dev/null || true
  [ "$(locks)" -gt 0 ] && break
done
rm -rf /tmp/restic-check-cache-*
[ "$(locks)" -gt 0 ] || { echo "Не вышло, запустите ещё раз" >&2; exit 1; }
( umask 077; cat "$P" > "$OLD" )
date +%s > "$MARK/16-9"
openssl rand -base64 24 > "$P"
systemctl -q disable --now office-backup.timer
touch -d '2 days ago' "$STAMP"
echo "Готово. Коллега навёл порядок и ушёл домой."
