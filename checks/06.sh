# Занятие 6. «Тормозит» и «нет места»
need_sudo
SPOOL=/srv/spool
since()  { cat "/var/lib/lsa-labs/06-$1"; }                          # когда запустили поломку N
jrn()    { sudo journalctl --no-pager -o cat "$@"; }
after()  { local s; s=$(since "$1") || return; shift; jrn --since "@$s" "$@"; }
snap()   { ls "$W"/*-"$1".txt | head -n 1; }                         # первый снимок с такой меткой
snapped() { local f; f=$(snap "$1") && grep -qE -- "$2" "$f"; }
agent()  { systemctl is-active zabbix-agent2 && systemctl is-enabled zabbix-agent2 && grep -qE '^Server=.*192\.168\.83\.14' /etc/zabbix/zabbix_agent2.conf; }
spool()  { findmnt -rn "$SPOOL" && awk -v m="$SPOOL" '!/^#/ && $2 == m' /etc/fstab | grep -q nofail; }
web()    { after 1 -u office-web -g '^Started ' | grep -q . && systemctl is-active office-web && curl -fsS -m 5 -o /dev/null http://localhost:8080/; }
triage() { [ -x /usr/local/bin/triage ] && bash -n /usr/local/bin/triage; }
quota()  { local v; v=$(systemctl show night-report -p CPUQuotaPerSecUSec --value) && since 3 && [ "$v" != infinity ] && [ -n "$v" ] && ls /etc/systemd/system.control/night-report.service.d/*.conf /etc/systemd/system/night-report.service.d/*.conf 2> /dev/null | grep -q .; }
cache()  { # два вывода free: кеш вырос, доступная память почти та же
  awk '/^Mem:/ { n++; c[n] = $6; a[n] = $7 } END { d = a[1] - a[2]; if (d < 0) d = -d; exit !(n >= 2 && c[2] - c[1] >= 300 && d < 200) }' "$W/cache.txt"
}
limit()  { local v; v=$(systemctl show price-import -p MemoryMax --value) && [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -le 536870912 ]; }
oom()    { after 5 -u price-import -g "Failed with result 'oom-kill'" | grep -q . && after 5 _TRANSPORT=kernel -g 'Memory cgroup out of memory' | grep -q .; }
quiet()  { since "$1" && ! systemctl is-active "$2"; }
disk()   { snapped disk '^ *[0-9]+ D.* photo-copy\.service'; }
memory() { snapped incident '^ *[0-9]+ +[0-9]+ mail-index\.service'; }
used()   { df --output="$1" "$SPOOL" | tail -n 1 | tr -dc 0-9; }
freed()  { since 8 && [ "$(used pcent)" -lt 50 ] && ! sudo lsof -nP +L1 "$SPOOL" 2> /dev/null | grep -q "$SPOOL/"; }
restarted() { [ "$(after 8 -u mailer -g '^Started ' | wc -l)" -ge 2 ]; }
inodes() { since 9 && [ "$(used ipcent)" -lt 50 ]; }
note()   { has "$W/failures.md" "$1"; }

for n in u-1 u-2 u-3; do
  task 0 class $n "Подготовка"
  chk "Агент Zabbix работает и отвечает серверу u-4" "Скрипт zabbix-agent.sh, шаг 0.3" agent
done
task 0 class u-2 "Том для опытов"
chk "/srv/spool подключён и записан в /etc/fstab с nofail" "lvs, findmnt /srv/spool" spool
task 1 class u-2 "Проблема в Zabbix"
chk "Служба office-web снова работает, сайт отвечает" "Какая служба в Zabbix не работает? Что пишет systemctl status?" web
task 2 class u-1 "Снимок состояния"
chk "Скрипт triage установлен" "/usr/local/bin/triage, права 755" triage
chk "Есть снимок спокойного сервера с меткой base" "triage base" snapped base 'load average'
task 3 class u-1 "Служба съела процессор"
chk "Службе night-report задан постоянный лимит процессора" "systemctl set-property, без --runtime" quota
task 4 class u-1 "Кеш - не занятая память"
chk "cache.txt: кеш вырос, а доступная память почти не изменилась" "free -m до и после чтения большого файла" cache
task 5 class u-1 "Лимит памяти"
chk "У price-import есть лимит памяти" "MemoryMax через systemctl edit" limit
chk "Служба упёрлась в лимит, это видно в журнале" "Запустите службу и подождите: journalctl -u price-import" oom
task 6 class u-1 "Load высокий, процессор свободен"
chk "Есть снимок с меткой disk, в нём видно, кто ждёт диск" "Снимок делают, пока служба ещё пишет" disk
chk "Служба, которая мучила диск, остановлена" "Имя службы - в разделе «ждут диск»" quiet 6 photo-copy
task 7 class u-2 "Всё тормозит"
chk "Есть снимок с меткой incident, в нём видно виновника" "Сначала снимок, потом лечение" memory
chk "Виновник остановлен" "Кто занял память: ps --sort=-rss" quiet 7 mail-index
task 8 class u-2 "Место кончилось, а файлов нет"
chk "Место на /srv/spool вернулось, удалённых открытых файлов нет" "sudo lsof +L1" freed
chk "Служба, которая держала файл, перезапущена" "systemctl restart" restarted
task 9 class u-2 "Место есть, а файл не создать"
chk "Свободные иноды на /srv/spool снова есть" "df -i /srv/spool" inodes
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о процессоре" "Симптом, как нашли, причина, как исправили: ~/labs/06/failures.md" note 'night-report'
chk "В failures.md есть запись о памяти" "Кто занял память на u-2?" note 'mail-index'
chk "В failures.md есть запись о месте" "Почему после rm место не вернулось?" note 'mailer'

task 11 home u-1 "Кто пишет на диск"
chk "writer.txt: pidstat показал, кто пишет, и записано имя службы" "sudo pidstat -d 5 1, потом ps -o unit" eval 'has "$W/writer.txt" "kB_wr/s" && has "$W/writer.txt" "scan-copy\.service"'
chk "Служба остановлена" "Поломку убирает break.sh 11 off" quiet 11 scan-copy
task 12 home u-1 "Load догоняет нагрузку"
chk "load.txt: не меньше 6 замеров, load растёт" "cat /proc/loadavg каждые 10 секунд" awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+\.[0-9]+$/) { n++; if (n == 1) a = $i; b = $i; break } } END { exit !(n >= 6 && b > a + 0.3) }' "$W/load.txt"
task 13 home u-1 "Один поток - одно ядро"
chk "cores.txt: одно ядро занято, другое свободно" "mpstat -P ALL 5 1, пока работает sha256sum" awk '/^Average:/ && $2 ~ /^[0-9]+$/ { if ($NF < 25) b = 1; if ($NF > 75) f = 1 } END { exit !(b && f) }' "$W/cores.txt"
task 14 home u-1 "Попросил или занял"
chk "rss.txt: VSZ намного больше RSS" "ps -o pid,vsz,rss,comm -p PID" awk '$4 ~ /python3/ && $2 > 400000 && $3 > 90000 && $2 > 2 * $3 { ok = 1 } END { exit !ok }' "$W/rss.txt"
task 15 home u-1 "nice"
chk "nice.txt: процессы сначала равны, потом один уступает" "renice -n 19 -p PID, до и после - pidstat" awk '/^Average:/ && $NF ~ /sha256sum/ { v[++n] = $8 } END { exit !(n >= 4 && v[1] > 30 && v[2] > 30 && (v[3] > 80 && v[4] < 20 || v[4] > 80 && v[3] < 20)) }' "$W/nice.txt"
task 16 home u-2 "Где лежат файлы"
chk "inodes.txt: найден каталог, который занял иноды" "sudo du --inodes" has "$W/inodes.txt" '^[0-9]{4,}\s+/srv/spool/cache/tmp/b$'
chk "Иноды освобождены, нужные файлы целы" "Удаляйте только part_*, остальное не трогайте" eval 'since 16 && [ "$(used ipcent)" -lt 50 ] && [ "$(find "$SPOOL/cache" -type f | wc -l)" -eq 155 ]'
task 17 star u-1 "Что было час назад"
chk "sar.txt: история нагрузки" "sar -q и sar -u" eval 'has "$W/sar.txt" "ldavg-1" && has "$W/sar.txt" "%iowait"'
