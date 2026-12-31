# Занятие 16. Резервные копии
need_sudo
MARK=/var/lib/lsa-labs
note()    { has "$W/failures.md" "$1"; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
PHONES=phones.office.internal IP=10.20.0.1
page()    { curl -s -m 10 -kL --resolve "$PHONES:443:$IP" --resolve "$PHONES:80:$IP" "$@" "https://$PHONES/"; }
# расшифрованные копии: файлы, которым место только в /etc, /srv/phones и /srv/backup/db
loose()   { sudo timeout 30 find /root /home /tmp /var/tmp /opt /srv /srv/share /srv/backup /mnt -xdev \( -name users.sql -o -name phones.sql -o -name db.cnf -o -name backup.cnf -o -name wg0.conf -o -name wg0.key -o -name office.key -o -name 'u-1.tar*' \) \
            ! -path '/srv/phones/*' ! -path '/srv/backup/db/*' 2>/dev/null | grep -q .; }
# строки ключей курьера: ни одной без ограничений и без своей команды. $1 - какая команда нужна
AK=$(getent passwd courier | cut -d: -f6)
AK=${AK:-/srv/courier}/.ssh/authorized_keys
keys()    { sudo cat "$AK" 2>/dev/null | grep -vE '^[[:space:]]*(#|$)'; }
keyok()   { local k; k=$(keys); [ -n "$k" ] && ! grep -qvE '(^|,)restrict[, ]|no-port-forwarding.*no-pty|no-pty.*no-port-forwarding' <<< "$k" && ! grep -qvE "command=\"[^\"]*$1" <<< "$k"; }
fromok()  { local k; k=$(keys); [ -n "$k" ] && ! grep -qvE 'from="(192\.168\.83\.12(/32)?|u-2(\.corp\.internal)?)"' <<< "$k"; }
nopass()  { sudo passwd -S courier | grep -qE '^courier (L|NP) ' && ! sudo passwd -S courier | grep -q ' NP '; }

if [ "$NODE" = u-2 ]; then
  REPO=/srv/backup/restic PWF=/etc/restic/password DB=/srv/backup/db STAMP=/var/lib/lsa/backup.ok
  SCRIPT=/usr/local/sbin/office-backup SECOND=sftp:u-3:restic
  # только смотрим: без замков и без кеша
  rst()     { sudo RESTIC_PASSWORD_FILE=$PWF timeout 60 restic -r "${RP:-$REPO}" --no-lock --no-cache -q "$@" 2>/dev/null; }
  PW=$(sudo cat $PWF 2>/dev/null | head -n 1)
  SNAP=$(rst snapshots --json)
  opens()   { jq -e 'type == "array"' <<< "$SNAP"; }
  # снимки последней ночи: последний из каждого набора, не старше полутора минут от самого нового
  IDS=$(jq -r 'def t: .time | sub("\\.[0-9]+"; "") | sub("[+-][0-9:]{5}$"; "Z") | fromdate;
        (map(t) | max) as $m | group_by([.hostname, .paths]) | map(max_by(t)) | map(select(t > $m - 90)) | .[].short_id' <<< "$SNAP" 2>/dev/null)
  FILES=$(for i in $IDS; do rst ls "$i"; done)
  # что внутри архивов с u-1, в том числе сжатых
  TARS=$(for i in $IDS; do rst ls "$i" | grep -E '^/[^/]+\.(tar|tgz|tar\.gz)$' | while read -r f; do rst dump "$i" "$f" | zcat -f | tar -tf - 2>/dev/null; done; done | sed 's#^\./##; s#^/##')
  got()     { local f; for f in "$@"; do grep -qxE "$f/?" <<< "$FILES" || return 1; done; }
  gott()    { local f; for f in "$@"; do grep -qxE "$f/?" <<< "$TARS" || grep -qE "^/(.*/)?$f/?$" <<< "$(for i in $(jq -r '.[] | select(.hostname == "u-1") | .short_id' <<< "$SNAP"); do rst ls "$i"; done)" || return 1; done; }
  # дампы внутри копии целые: и лежащие файлами, и посланные прямо в restic
  dumps()   { local i f n=0; for i in $IDS; do for f in $(rst ls "$i" | grep -E '\.sql$'); do n=1; rst dump "$i" "$f" | tail -n 1 | grep -q '^-- Dump completed' || return 1; done; done; [ $n = 1 ]; }
  # снимок из одного дампа, внутри которого нет данных
  hollow()  { local i f; while read -r i f; do [ -n "$i" ] || continue; rst dump "$i" "$f" | tail -n 1 | grep -q '^-- Dump completed' || return 0; done < <(jq -r '.[] | select((.paths | length) == 1 and (.paths[0] | test("\\.sql$"))) | "\(.short_id) \(.paths[0])"' <<< "$SNAP"); return 1; }
  pwclosed() { [ "${#PW}" -ge 12 ] && [ -z "$(sudo find $PWF \( -perm /077 -o ! -user root \))" ]; }
  # пароль - только в своём файле: ни в истории, ни в скриптах и службах, ни в файлах, открытых всем
  pwalone() { [ -n "$PW" ] && ! printf '%s\n' "$PW" | sudo timeout 30 grep -RqsF -f - /home /root /usr/local /etc/systemd /etc/cron.d /etc/cron.daily /etc/crontab /etc/environment /var/spool/cron &&
    [ -z "$(printf '%s\n' "$PW" | sudo timeout 30 grep -RlsF -f - /etc /tmp /var/tmp /srv/share /srv/office /srv/backup/db /opt 2>/dev/null | grep -vxF $PWF | while read -r f; do sudo find "$f" -perm /004; done)" ]; }
  dumpok()  { local f; for f in phones users; do sudo tail -n 1 "$DB/$f.sql" | grep -q '^-- Dump completed' || return 1; done; sudo grep -q "'anna'" "$DB/phones.sql" && sudo grep -q '^CREATE USER .phones' "$DB/users.sql" && [ -z "$(sudo find "$DB" -maxdepth 0 \( -perm /077 -o ! -user root \))" ]; }
  # текст скрипта без комментариев
  CODE=$(sudo cat $SCRIPT 2>/dev/null | sed -E 's/^[[:space:]]*#.*//')
  code()    { grep -qE -- "$1" <<< "$CODE"; }
  line()    { grep -nE -- "$1" <<< "$CODE" | head -n 1 | cut -d: -f1; }
  # дамп в файл и проверка до restic - или restic сам запускает mariadb-dump и видит его код
  checked() { code 'system=.?users' && if code 'Dump completed'; then [ "$(line 'Dump completed')" -lt "$(line 'restic[^#]*backup')" ]; else [ "$(grep -E 'mariadb-dump' <<< "$CODE" | grep -vc -- '--stdin-from-command')" = 0 ]; fi; }
  runs()    { [ -n "$CODE" ] && sudo test -x $SCRIPT && sudo bash -n $SCRIPT && [ -z "$(sudo find $SCRIPT \( -perm /022 -o ! -user root \))" ]; }
  strict()  { code '^[[:space:]]*set [^#]*-[a-z]*e|set -o errexit|^#!.*bash -[a-z]*e' && code '^[[:space:]]*set [^#]*-[a-z]*u|set -o nounset' && code '^[[:space:]]*set [^#]*pipefail'; }
  # отметка одна и ставится после последнего restic; ошибки restic и дампа не глушат
  honest()  { local t r; t=$(grep -nE 'backup\.ok|\$\{?(stamp|STAMP|ok|OK|mark|MARK)\b' <<< "$CODE" | grep -E 'touch|>|date' | head -n 1 | cut -d: -f1); r=$(grep -nE 'restic|mariadb-dump' <<< "$CODE" | grep -vE '^[0-9]+:[[:space:]]*(export |[A-Za-z_]+=|echo )' | tail -n 1 | cut -d: -f1)
    [ -n "$t" ] && [ -n "$r" ] && [ "$t" -gt "$r" ] && ! grep -E 'restic|mariadb-dump' <<< "$CODE" | grep -qE '\|\|[[:space:]]*(true|:)|;[[:space:]]*(true|:)[[:space:]]*$'; }
  keepn()   { grep -oE -- "--keep-$1[ =]+[0-9]+" <<< "$CODE" | grep -oE '[0-9]+$' | sort -n | head -n 1; }
  keeps()   { code 'forget' && code '(--prune|restic[^#]* prune)' && { [ "$(keepn daily || echo 0)" -ge 5 ] || [ "$(keepn last || echo 0)" -ge 5 ] || code '--keep-within'; } 2>/dev/null; }
  unit()    { systemctl show -P "$1" "$2"; }
  timer()   { systemctl -q is-enabled office-backup.timer && systemctl -q is-active office-backup.timer; }
  fresh()   { [ -n "$(sudo find $STAMP -mmin -1560)" ]; }
  # между запусками не больше суток: сколько до следующего
  daily()   { local n; n=$(date -d "$(unit NextElapseUSecRealtime office-backup.timer)" +%s) && [ $((n - $(date +%s))) -le 90000 ]; }
  svc()     { unit ExecStart office-backup.service | grep -q "$SCRIPT"; }
  bycourier() { sudo ssh -o BatchMode=yes -o ConnectTimeout=5 u-1 "$@" 2>/dev/null; }
  RP=$SECOND SNAP2=$(RP=$SECOND rst snapshots --json); RP=
  second()  { jq -e 'length > 0' <<< "$SNAP2" && [ "$(jq -n --argjson a "$SNAP" --argjson b "$SNAP2" 'def t: .time | sub("\\.[0-9]+"; "") | sub("[+-][0-9:]{5}$"; "Z") | fromdate; ($a | map(t) | max) - ($b | map(t) | max) < 93600')" = true ] && jq -e 'any(.hostname == "u-1" or (.paths | any(test("u-1"))))' <<< "$SNAP2"; }
  sum()     { awk -v t="$1" '{ for (i = 1; i < NF; i++) if ($i == t) for (j = i + 1; j <= NF; j++) if ($j ~ /^[0-9]+$/) { v = $j; break } } END { print v }' "$W/drill.txt"; }
  # замок, хозяина которого уже нет
  stale()   { local l p; for l in $(sudo find $REPO/locks -type f ! -name '*-tmp-*' -printf '%f\n' 2>/dev/null); do p=$(rst cat lock "$l" | jq -r .pid); [ -n "$p" ] && ! sudo test -d "/proc/$p" && return 0; done; return 1; }
fi

task 1 class u-2 "Хранилище и пароль"
chk "Хранилище открывается с паролем из файла" "Хранилище - $REPO, пароль - $PWF. sudo office-restic snapshots. Код 12 - в файле не тот пароль: возьмите его со своего ПК. Пока хранилище закрыто, красные почти все пункты ниже" opens
chk "Хранилище на диске для копий" "findmnt -T $REPO должен показать /srv/backup, а не корень" eval 'sudo test -s $REPO/config && [ "$(sudo findmnt -n -o TARGET -T $REPO)" = /srv/backup ]'
chk "Файл с паролем читает только root, пароль длинный" "sudo chmod 600 $PWF, хозяин root. Пароль короче 12 знаков замените, как в теории, раздел «Сменить пароль»" pwclosed
chk "Пароля нет в истории, скриптах и открытых файлах" "Найти: sudo grep -rlFf $PWF /home /root /usr/local /etc. В скрипте - только путь к файлу. Пароль был в команде - смените его, как в теории, раздел «Сменить пароль»" pwalone
task 2 class u-2 "Первый снимок и файл из него"
chk "snap.txt: два снимка и отказ с чужим паролем" "tee -a во второй и третьей команде: шаги 2.1, 2.2 и 2.5" eval 'order "$W/snap.txt" "^snapshot .* saved" "^snapshot .* saved" && has "$W/snap.txt" "код 12"'
chk "Старый вариант news.html вернулся" "sudo office-restic dump НОМЕР /srv/office/news.html: сначала на экран, потом через sudo tee на место" eval '[ -s "$W/snap.txt" ] && [ -s /srv/office/news.html ] && ! grep -q "Office is closed" /srv/office/news.html'
task 3 class u-2 "Копия базы и ловушка конвейера"
chk "pipe.txt: ошибка базы и код 0, с pipefail - уже не 0" "Шаги 3.1 и 3.3, tee -a" eval 'has "$W/pipe.txt" "[Ee]rror" && has "$W/pipe.txt" "^код 0" && has "$W/pipe.txt" "pipefail код [1-9]"'
chk "Пустых дампов в хранилище нет" "sudo office-restic snapshots --host trap, потом forget НОМЕРА --prune" eval 'opens && ! hollow'
chk "Дампы базы и учётных записей целые, папка закрыта" "$DB: phones.sql и users.sql, в конце каждого -- Dump completed. Папке - 700" dumpok
task 4 class u-1 "Забрать данные с u-1"
chk "Скрипт office-export отдаёт архив" "/usr/local/sbin/office-export: хозяин root, права 755. sudo office-export | tar -tf - | head" eval '[ -z "$(find /usr/local/sbin/office-export \( -perm /022 -o ! -user root \))" ] && sudo /usr/local/sbin/office-export | tar -tf - | grep -q "srv/phones/db.cnf"'
chk "Пользователь courier: без пароля и не администратор" "sudo passwd -l courier. В группах sudo и staff его быть не должно" eval 'nopass && ! id -nG courier | grep -qwE "sudo|admin|staff|root|adm"'
chk "Через sudo курьеру можно одну команду" "sudo -l -U courier: только office-export, с пустыми кавычками в конце. Ни ALL, ни tar" eval 'l=$(sudo -l -U courier | sed -n "/may run/,\$p" | tail -n +2 | grep .); [ "$(wc -l <<< "$l")" = 1 ] && grep -qE "NOPASSWD: /usr/local/sbin/office-export( \"\")?$" <<< "$l"'
chk "Ключ курьера умеет только отдать архив" "$AK: перед ключом restrict и command=\"sudo /usr/local/sbin/office-export\". Без них ключ даёт полный вход" keyok office-export
chk "Ключ принимают только с u-2" "Там же: from=\"192.168.83.12\"" fromok
task 4 class u-2 "Забрать данные с u-1"
chk "Закрытый ключ курьера читает только root" "/root/.ssh/courier_ed25519, права 600. На другие машины уносим только файл .pub" eval 'mode /root/.ssh/courier_ed25519 "600 root" && ! sudo grep -rlsE "BEGIN OPENSSH PRIVATE" /home/*/labs/16 /tmp /var/tmp | grep -q .'
chk "По ключу u-1 отдаёт архив, а команду не выполняет" "sudo ssh u-1 id | tar -tf - | head. Спрашивает пароль или отвечает uid= - смотрите authorized_keys на u-1 и /root/.ssh/config" eval 'bycourier id | tar -tf - 2>/dev/null | grep -q "srv/phones"'
chk "export.txt: файлы из архива и код неудачи" "Шаги 4.8 и 4.9" eval 'has "$W/export.txt" "db\.cnf" && has "$W/export.txt" "index\.php" && has "$W/export.txt" "^код [1-9]"'
chk "В последней копии есть настройки, сайт и пароли u-1" "Снимок с u-1 должен содержать etc, usr/local, srv/phones и var/www/phones: sudo office-restic dump --host u-1 latest /u-1.tar | tar -tf -" gott etc/wireguard/wg0.conf etc/nginx/tls/office.key srv/phones/db.cnf var/www/phones/index.php usr/local/sbin/office-export
task 5 class u-3 "Вторая копия"
chk "Хранилище на u-3 есть, посторонним закрыто" "/srv/courier/restic: хозяин courier, права 700. Шаги 5.1 и 5.3" eval 'sudo test -s /srv/courier/restic/config && [ -z "$(sudo find /srv/courier/restic -maxdepth 0 -perm /077)" ] && [ "$(sudo ls /srv/courier/restic/snapshots | wc -l)" -ge 2 ]'
chk "Ключ курьера умеет только передавать файлы" "$AK: перед ключом restrict и command=\"internal-sftp\"" keyok internal-sftp
chk "Ключ принимают только с u-2" "Там же: from=\"192.168.83.12\"" fromok
chk "Курьер не может сменить свои ключи" "Пароля у него нет, .ssh и authorized_keys и сама папка принадлежат root: sudo chown root: ${AK%/.ssh*}; sudo chown -R root: ${AK%/*}" eval 'nopass && ! id -nG courier | grep -qwE "sudo|admin|staff|root|adm" && ! sudo -u courier test -w "$AK" && ! sudo -u courier test -w "${AK%/*}" && ! sudo -u courier test -w "${AK%/.ssh*}"'
chk "Пароля хранилища на u-3 нет" "Замок и ключ не держат вместе: удалите файл с паролем и строки RESTIC_PASSWORD. Пароль вводим руками" eval 'id courier && ! sudo test -e /etc/restic && ! sudo grep -RqsE "RESTIC_PASSWORD(_FILE|_COMMAND)?=|restic .*(--password-file|--password-command|-p )" /home/*/.bash_history /home/*/.bashrc /home/*/.profile /root /etc/environment /etc/systemd /usr/local'
chk "second.txt: вторую копию прочитали на самой u-3" "Шаг 5.4: sudo restic --no-lock -r /srv/courier/restic snapshots, пароль - со своего ПК" has "$W/second.txt" 'u-1\.tar|[[:space:]]u-1[[:space:]]'
task 5 class u-2 "Вторая копия"
chk "Во второй копии те же снимки, что и в первой" "sudo office-restic -r $SECOND snapshots. Пусто или отстаёт - команда copy из шага 5.3, потом она же в скрипте" second
task 6 class u-2 "Надёжный скрипт"
chk "Скрипт office-backup без опечаток, менять его может только root" "$SCRIPT: sudo bash -n $SCRIPT, права 755, хозяин root" runs
chk "Строгий режим" "Вторая строка скрипта: set -euo pipefail" strict
chk "Дамп проверяют до того, как он уедет в копию" "Дамп в файл, потом tail -n 1 ... | grep '^-- Dump completed', и только потом restic" checked
chk "Отметку ставят последней и ошибок не прячут" "touch $STAMP - после всех команд restic, один раз. || true рядом с restic или mariadb-dump уберите" honest
chk "Скрипт обновляет вторую копию на u-3" "restic copy в хранилище $SECOND. Вторая папка на том же диске - не вторая копия: диск сгорит вместе с обеими" eval 'code "restic[^#]* copy" && code "sftp:([a-z]+@)?(u-3|192\.168\.83\.13)"'
chk "Старые снимки удаляют, но не жадно" "forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune. Без --prune место не освободится, с --keep-last 1 не будет вчерашнего варианта" keeps
chk "В копии u-2 есть всё нужное" "/etc /usr/local /srv/share /srv/office $DB: посмотрите sudo office-restic ls --host u-2 latest" got /etc/mysql/backup.cnf /etc/fstab /usr/local/sbin/office-backup /srv/share/docs /srv/share/team /srv/office/index.html
chk "Дампы внутри копии целые" "sudo office-restic dump --host u-2 latest $DB/phones.sql | tail -n 1. Пусто - исправьте скрипт и запустите его ещё раз" dumps
chk "run.txt: удача, потом честная ошибка" "Шаги 6.2 и 6.3. Код 0 при остановленной базе - скрипт прячет ошибку" order "$W/run.txt" '^Готово|Dump completed' '^код [1-9]'
task 7 class u-2 "Каждую ночь и под присмотром"
chk "Таймер включён и переживёт перезагрузку" "sudo systemctl enable --now office-backup.timer: включаем таймер, а не службу" timer
chk "Копия снимается каждые сутки" "systemctl list-timers office-backup.timer: OnCalendar=*-*-* 02:00" eval 'timer && daily'
chk "Пропущенная ночь не теряется" "Persistent=true в разделе [Timer], потом sudo systemctl daemon-reload" eval '[ "$(unit Persistent office-backup.timer)" = yes ]'
chk "Служба запускает скрипт, без диска копий не стартует" "ExecStart=$SCRIPT, в [Unit] - RequiresMountsFor=/srv/backup, потом sudo systemctl daemon-reload" eval 'svc && unit Requires office-backup.service | grep -qw srv-backup.mount'
chk "Последняя удачная копия моложе суток" "sudo systemctl start office-backup, потом sudo journalctl -u office-backup -n 20" fresh
chk "Zabbix видит отметку" "Папку /var/lib/lsa должны читать все: sudo chmod 755 /var/lib/lsa" sudo -u zabbix stat $STAMP
chk "timer.txt записан" "systemctl list-timers office-backup.timer --no-pager | tee ~/labs/16/timer.txt" has "$W/timer.txt" 'office-backup\.timer'
task 8 class u-2 "Восстановить"
chk "drill.txt: хранилище прочитано целиком, папка совпала" "Шаги 8.1 и 8.2" eval 'has "$W/drill.txt" "no errors were found" && has "$W/drill.txt" "папки одинаковы"'
chk "drill.txt: суммы таблиц совпали" "Шаг 8.3: в записи обе таблицы, phones.staff и phones_test.staff" eval '[ -n "$(sum phones.staff)" ] && [ "$(sum phones.staff)" = "$(sum phones_test.staff)" ]'
chk "drill.txt: сайт офиса пропал и вернулся" "Шаг 8.5: 404 без папки, 200 после восстановления" order "$W/drill.txt" '^(403|404|50[0-9])$' '^200$'
chk "Сайт офиса на месте" "sudo office-restic restore latest --host u-2 --target / --include /srv/office" eval '[ -s "$W/drill.txt" ] && [ "$(curl -s -m 10 -o /dev/null -w "%{http_code}" http://10.20.0.12:8080/)" = 200 ] && [ -s /srv/office/news.html ] && [ -L /srv/office/docs ]'
chk "Расшифрованных копий не осталось" "Проверочную базу удалите: DROP DATABASE phones_test. Файлы, восстановленные для проверки, - тоже: sudo rm -r /root/drill" eval '[ -s "$W/drill.txt" ] && [ -z "$(sudo mariadb --no-defaults -N -e "SHOW DATABASES LIKE \"phones\_test\"")" ] && ! loose && ! sudo test -e /root/drill'
task 8 class u-1 "Восстановить"
chk "Папка справочника вернулась, сайт её менять не может" "Шаг 8.8: sudo cp -r. Хозяин - root, а не www-data" eval 'id courier && [ -s /var/www/phones/index.php ] && [ -s /var/www/phones/rules.html ] && [ -z "$(sudo find /var/www/phones \( -user www-data -o -perm /002 -o ! -perm -004 \))" ]'
chk "Архива с ключами на диске не осталось" "u-1.tar и папки, распакованные из него, удалите: в них закрытые ключи" eval 'id courier && ! loose'
task 8 class u-3 "Восстановить"
chk "lost.txt: справочник пропал и вернулся" "Шаги 8.6 и 8.8, tee -a" order "$W/lost.txt" '^(403|404|50[0-9])$' '^200$'
chk "Справочник отвечает 200 и показывает телефоны" "Папка /var/www/phones на u-1: шаг 8.8" eval '[ -s "$W/lost.txt" ] && [ "$(page -o /dev/null -w "%{http_code}")" = 200 ] && page | grep -q "anna.*101"'
chk "Расшифрованных копий не осталось" "rm -r ~/labs/16/back, архив u-1.tar удалите" eval '[ -s "$W/lost.txt" ] && ! loose && [ ! -e "$W/back" ]'
task 9 class u-2 "Утро после коллеги"
chk "Таймер снова включён" "Поломку запускали? sudo ~/lsa-labs/files/16/break.sh 9. Потом sudo systemctl enable --now office-backup.timer" eval '[ -e "$MARK/16-9" ] && timer'
chk "Мёртвых замков в хранилище нет" "sudo office-restic unlock" eval '[ -e "$MARK/16-9" ] && opens && ! stale'
chk "После поломки копия снята" "sudo systemctl start office-backup, потом ls -l $STAMP" eval '[ -e "$MARK/16-9" ] && fresh && [ "$(sudo stat -c %Y $STAMP)" -gt "$(cat "$MARK/16-9")" ]'
task 9 class u-3 "Утро после коллеги"
chk "В failures.md есть запись о таймере" "Почему копия не запускалась по ночам? ~/labs/16/failures.md" note '[Тт]аймер|\.timer'
chk "В failures.md есть запись о пароле" "Какой код вернул restic и что было с паролем?" note 'код 12|wrong password|[Пп]ароль'
chk "В failures.md есть запись о замке" "Какой командой сняли замок?" note 'unlock'

task 11 home u-2 "Сколько хранить"
chk "keep.txt: хорошее правило и жадное" "Шаг 11.2, вторая команда с tee -a" eval 'has "$W/keep.txt" "keep 7 daily, 4 weekly" && has "$W/keep.txt" "remove 59 snapshots"'
chk "Учебного хранилища нет" "cd ~ && rm -r ~/play. Потом unset RESTIC_REPOSITORY RESTIC_PASSWORD_FILE" eval '[ -s "$W/keep.txt" ] && [ ! -e ~/play ]'
task 12 home u-2 "Где строгий режим не спасает"
chk "strict.txt: четыре случая" "Шаг 12.1" eval 'has "$W/strict.txt" "^1: дошли" && has "$W/strict.txt" "^2: код 1" && has "$W/strict.txt" "^3: " && has "$W/strict.txt" "^4: "'
chk "Скрипт называет строку с ошибкой" "trap '...\$LINENO...' ERR сразу после set -euo pipefail" eval 'runs && code "trap .*LINENO.* ERR"'
chk "Второй запуск не мешает первому" "exec 9> /run/office-backup.lock; flock -n 9 || ... в начале скрипта" eval 'runs && code "flock " || unit ExecStart office-backup.service | grep -q flock'
chk "После правки скрипт работает" "sudo systemctl start office-backup, потом sudo journalctl -u office-backup -n 20" eval 'fresh && [ "$(sudo stat -c %Y $STAMP)" -ge "$(sudo stat -c %Y $SCRIPT)" ]'
for n in u-1 u-2; do
task 13 home $n "История настроек"
chk "История /etc ведётся" "sudo apt install etckeeper, потом sudo etckeeper vcs log --oneline" eval 'sudo git -C /etc log -1 && dpkg -s etckeeper'
chk "История закрыта от посторонних и никуда не отправляется" "/etc/.git: права 700. Адрес GitHub уберите: sudo git -C /etc remote remove origin. В истории пароли и ключи" eval 'mode /etc/.git "700 root" && [ -z "$(sudo git -C /etc remote)" ]'
done
task 13 home u-1 "История настроек: правка"
chk "etc.txt: правка и возврат" "Шаги 13.3 и 13.4" eval '[ "$(grep -cE "^[0-9a-f]{7,} " "$W/etc.txt")" -ge 4 ]'
chk "Настройка справочника возвращена и записана" "sudo git -C /etc status; sudo etckeeper commit 'что сделали'" eval 'sudo test -s /etc/nginx/sites-available/phones && sudo git -C /etc diff --quiet HEAD -- nginx && ! grep -q "проверка истории" /etc/nginx/sites-available/phones && sudo nginx -t'
task 14 star u-3 "Письма о сбоях"
chk "mail.txt: письмо о сбое с u-2" "Шаги 14.3 и 14.4" has "$W/mail.txt" 'СБОЙ|office-backup'
