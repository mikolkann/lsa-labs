#!/bin/bash
# Поломки к занятию 6. Запускать с sudo:
#   break.sh N        сломать для задания N
#   break.sh N off    убрать всё, что создала поломка N
# Не читайте файл до решения: в нём ответы. Все поломки ограничены по размеру и времени.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs LIB=/usr/local/lib/lab06 SPOOL=/srv/spool
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }

node() { [ "$(hostname -s)" = "$1" ] || { echo "Эта поломка - для $1, а вы на $(hostname -s)" >&2; exit 1; }; }
spool() { findmnt -rn "$SPOOL" > /dev/null || { echo "Сначала подключите $SPOOL: подготовка, шаг 0.5" >&2; exit 1; }; }
unit() { # имя, описание, строки раздела [Service]
  printf '[Unit]\nDescription=%s\n\n[Service]\n%s\n' "$2" "$3" > "/etc/systemd/system/$1.service"
  systemctl daemon-reload
}
prog() { mkdir -p "$LIB"; cat > "$LIB/$1"; chmod 755 "$LIB/$1"; }
gone() { # служба целиком: процесс, unit, лимиты, программа
  systemctl stop "$1" 2> /dev/null || true
  systemctl reset-failed "$1" 2> /dev/null || true
  systemctl revert "$1" > /dev/null 2>&1 || true
  rm -rf "/etc/systemd/system/$1.service" "/etc/systemd/system/$1.service.d" "$LIB/$1"
  systemctl daemon-reload
}

slow_up() { # медленный диск: файл 300 МБ, каждый запрос ждёт 50 мс
  modprobe dm-delay
  dmsetup info slow > /dev/null 2>&1 && return
  truncate -s 300M /var/tmp/slow.img
  local loop; loop=$(losetup --find --show /var/tmp/slow.img)
  echo "0 $(blockdev --getsz "$loop") delay $loop 0 50" | dmsetup create slow
  mkfs.ext4 -q /dev/mapper/slow
  mkdir -p /srv/slow; mount /dev/mapper/slow /srv/slow; chmod 1777 /srv/slow
}
slow_down() {
  systemctl stop photo-copy scan-copy 2> /dev/null || true
  mountpoint -q /srv/slow && umount /srv/slow
  ! dmsetup info slow > /dev/null 2>&1 || dmsetup remove slow
  losetup -j /var/tmp/slow.img -nO NAME | xargs -r -n1 losetup -d
  rm -f /var/tmp/slow.img; ! [ -d /srv/slow ] || rmdir /srv/slow
}
copier() { # служба, которая без конца пишет на медленный диск в $2 потоков по $4 блоков
  unit "$1" "$3" "ExecStart=/bin/bash -c 'for i in \$(seq $2); do while :; do dd if=/dev/zero of=/srv/slow/$1-\$\$i bs=64k count=$4 oflag=dsync status=none; done & done; wait'
RuntimeMaxSec=1h"
}

case "$N" in
1) node u-2
   [ -z "$OFF" ] && systemctl stop office-web || systemctl start office-web ;;
3) node u-1; gone night-report
   if [ -z "$OFF" ]; then
     prog night-report <<'PY'
#!/usr/bin/python3
# «расчёт отчёта»: занимает два ядра
import os
os.fork()
x = 0
while True:
    x = (x * 31 + 7) % 1000003
PY
     unit night-report "Night report" "ExecStart=$LIB/night-report
RuntimeMaxSec=2h"
     systemctl start night-report
   fi ;;
5) node u-1; gone price-import
   if [ -z "$OFF" ]; then
     prog price-import <<'PY'
#!/usr/bin/python3
# «загрузка цен» с утечкой: каждые 0,1 с забирает ещё 10 МБ и ничего не отдаёт
import time
data = []
while len(data) < 120:
    data.append(b"x" * 10_000_000)
    time.sleep(0.1)
PY
     unit price-import "Price import" "ExecStart=$LIB/price-import"
   fi ;;
6) node u-1; slow_down; gone photo-copy
   if [ -z "$OFF" ]; then slow_up; copier photo-copy 6 "Copy photos to archive" 600; systemctl start photo-copy; fi ;;
7) node u-2; gone mail-index
   if [ -z "$OFF" ]; then
     prog mail-index <<'PY'
#!/usr/bin/python3
# «индекс почты»: держит 1,9 ГБ и по кругу их трогает
import os, time
MB = 1 << 20
data = [bytearray(os.urandom(4096) * 256) for _ in range(1900)]
while True:
    for n, block in enumerate(data):
        for p in range(0, MB, 4096):
            block[p] = (block[p] + 1) % 256
        if n % 10 == 0:
            time.sleep(0.3)
PY
     unit mail-index "Mail index" "ExecStart=$LIB/mail-index
RuntimeMaxSec=1h"
     systemctl start mail-index
   fi ;;
8) node u-2; spool; gone mailer; rm -f "$SPOOL/mailer.log"
   if [ -z "$OFF" ]; then
     prog mailer <<'PY'
#!/usr/bin/python3
# «рассылка»: открывает журнал при запуске и больше не закрывает
import time
with open("/srv/spool/mailer.log", "a") as log:
    while True:
        log.write(time.strftime("%F %T") + " queue is empty\n")
        log.flush()
        time.sleep(5)
PY
     free=$(df --output=avail -k "$SPOOL" | tail -n 1)
     fallocate -l "$((free * 96 / 100))K" "$SPOOL/mailer.log"
     unit mailer "Mailer" "ExecStart=$LIB/mailer"
     systemctl start mailer
   fi ;;
9) node u-2; spool; rm -rf "$SPOOL/sessions"
   if [ -z "$OFF" ]; then
     mkdir "$SPOOL/sessions"
     (cd "$SPOOL/sessions"; seq -f 'sess_%05g' 5000 | xargs touch 2> /dev/null) || true
     chown -R localadmin: "$SPOOL/sessions"
   fi ;;
11) node u-1; slow_down; gone photo-copy; gone scan-copy
   if [ -z "$OFF" ]; then slow_up; copier scan-copy 1 "Copy scans" 3000; systemctl start scan-copy; fi ;;
16) node u-2; spool; rm -rf "$SPOOL/cache"
   if [ -z "$OFF" ]; then
     mkdir -p "$SPOOL"/cache/{img,js,tmp/{a,b,c}}
     (cd "$SPOOL/cache"; touch img/{1..40} js/{1..25} tmp/a/{1..60} tmp/c/{1..30}; cd tmp/b; seq -f 'part_%05g' 5000 | xargs touch 2> /dev/null) || true
     chown -R localadmin: "$SPOOL/cache"
   fi ;;
*) usage ;;
esac
mkdir -p "$MARK"
if [ -z "$OFF" ]; then date +%s > "$MARK/06-$N"; echo "Готово: поломка $N на $(hostname -s)"; else echo "Поломка $N убрана"; fi
