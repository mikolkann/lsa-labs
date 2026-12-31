# Занятие 18. Итоговая лаба
need_sudo
MARK=/var/lib/lsa-labs
# START - когда начали занятие: время создания ~/labs/18. Запись before.txt можно снять заново, папку - нет
START=$(stat -c %W "$W" 2>/dev/null); [[ "$START" =~ ^[1-9][0-9]*$ ]] || START=
begun()   { [ -n "$START" ]; }
since()   { local t; t=$(sudo cat "$MARK/$1" 2>/dev/null) && [[ "$t" =~ ^[0-9]+$ ]] && echo "$t"; }
born()    { sudo stat -c %W "$1" 2>/dev/null || echo 0; }
# before.txt: первый прогон всех прошлых проверок. T0 - время, когда его начали: из заголовка самой записи
BEF="$W/before.txt"
T0=$(sed -nE 's/^Занятие 1 +ВМ .* ([0-9-]+ [0-9:]+)$/\1/p' "$BEF" 2>/dev/null | tail -n 1)
T0=$([ -z "$T0" ] || date -d "$T0" +%s 2>/dev/null)
# пункты с ✗ из записи check.sh в виде "занятие|пункт"
reds()    { awk '/^Занятие [0-9]+ /{ n = $2 } /^[[:space:]]*✗ /{ sub(/^[[:space:]]*✗ /, ""); print n "|" $0 }'; }
whole()   { [ -n "$T0" ] && [ "$(grep -oE '^Занятие [0-9]+ +ВМ '"$NODE"' ' "$BEF" | sort -u | wc -l)" = 17 ] && [ "$(grep -c '^На .* проверять нечего\|^.*Готово на ' "$BEF")" -ge 17 ]; }
# запись снята до аварий, а не поверх них
early()   { local m t; whole || return; for m in 18-6 18-7; do t=$(since $m) || continue; [ "$T0" -lt "$t" ] || return 1; done; }
# прошлые занятия прямо сейчас: спрашиваем их собственные проверки, по четыре сразу
NOW=
rerun()   { [ -n "$NOW" ] || { local d i; d=$(mktemp -d)
              for i in $(seq 17); do while [ "$(jobs -rp | wc -l)" -ge 4 ]; do sleep 0.2; done; ./check.sh $i > "$d/$(printf %02d $i)" 2>&1 & done; wait
              NOW=$(cat "$d"/??; echo конец); rm -rf "$d"; }; }
# красные пункты, которых до аварий не было
worse()   { rerun; grep -vxFf <(reds < "$BEF" 2>/dev/null; echo '-') <(reds <<< "$NOW"); }
# красное перепроверяем: соседняя машина могла быть занята
calm()    { early || return; WORSE=$(worse); [ -z "$WORSE" ] || { sleep 5; WORSE=$(worse); }; [ -z "$WORSE" ]; }
# машину перезагрузили после приёмки, она поднялась целиком
booted()  { begun && local b s; b=$(date -d "$(uptime -s)" +%s) && [ "$b" -gt "$START" ] && has "$W/boot.txt" '^running' && s=$(grep -oE '^20[0-9]{2}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}' "$W/boot.txt" | tail -n 1) && [ -n "$s" ] && [ "$(date -d "$s" +%s)" -gt "$START" ]; }
healthy() { [ "$(systemctl is-system-running)" = running ] && [ -z "$(systemctl --failed --no-legend)" ]; }
IP=10.20.0.1
code()    { curl -s -m 10 -o /dev/null -w '%{http_code}' --resolve "$1.office.internal:443:$IP" "https://$1.office.internal/"; }
phones()  { curl -s -m 10 --resolve "phones.office.internal:443:$IP" https://phones.office.internal/ | grep -q 'anna.*101'; }
# копии секретов не на своём месте: имена файлов, которые есть только в закрытых папках
loose()   { sudo timeout 30 find /root /home /tmp /var/tmp /var/www /usr/local /opt /srv /srv/share /srv/backup /mnt -xdev \( -name office.key -o -name db.cnf -o -name backup.cnf -o -name 'users*.sql*' -o -name '*phones*.sql*' -o -name 'u-1.tar*' -o -name shadow -o -name 'ssh_host_*_key' -o -name rndc.key \) \
              ! -path '/srv/phones/*' ! -path '/srv/backup/db/*' ! -path '/root/catchup-*' 2>/dev/null | grep -q .; }

if [ "$NODE" = u-1 ]; then
  ZF=$(sed -nE '/^[[:space:]]*(\/\/|#)/d; s/.*file "([^"]*office[^"]*)".*/\1/p' /etc/bind/named.conf.local | head -n 1)
  zone()  { [ "$(dig +short +time=2 +tries=1 @$IP portal.office.internal | tail -n 1)" = $IP ] && sudo named-checkzone office.internal "$ZF" && ! sudo grep -qE '10\.20\.0\.300' "$ZF"; }
  FW=$(sudo ufw status 2>/dev/null)
  # офис снова пускают на 443, и не шире, чем было: лишнее показывает проверка занятия 14
  web()   { grep '443' <<< "$FW" | grep ALLOW | grep -vE 'wg0|192\.168\.83|10\.13\.' | grep -q . && ! grep '443' <<< "$FW" | grep -vE 'wg0|192\.168\.83|10\.13\.' | grep -qE 'DENY|REJECT'; }
  cnf()   { sudo -u www-data cat /srv/phones/db.cnf && ! sudo -u nobody cat /srv/phones/db.cnf; }
  nginxok() { sudo nginx -t && systemctl -q is-active nginx && sudo test -s /etc/nginx/tls/office.crt && [[ "$(sudo stat -c '%a %U' /etc/nginx/tls/office.key)" =~ ^[46]00\ root$ ]] && [ -z "$(sudo find /etc/nginx \( ! -user root -o -perm /022 \) ! -type l)" ]; }
  # архив распаковали не в корень: в /etc вторая папка etc или второй ключ сайта
  twin()  { sudo find /etc -xdev \( -path /etc/etc -o -name office.key ! -path /etc/nginx/tls/office.key \) 2>/dev/null | grep -q .; }
  # починка записана в историю: в файлах, которые трогали аварии, незаписанного нет
  saved() { [ "$(since 18-6)" ] && zone && web && [ -z "$(sudo git -C /etc status --porcelain -- bind ufw nginx)" ]; }
fi
if [ "$NODE" = u-2 ]; then
  DATA=/srv/db/mariadb STAMP=/var/lib/lsa/backup.ok
  sql()   { sudo timeout 20 mariadb --no-defaults -N -B -e "$1" 2>/dev/null; }
  # папка данных создана заново уже после приёмки
  fresh() { begun && [ "$(born $DATA)" -gt "$START" ]; }
  staff() { local r; r=$(sql 'SELECT login, phone FROM phones.staff') && grep -qP '^anna\t101$' <<< "$r" && [ "$(wc -l <<< "$r")" -ge 2 ]; }
  users() { [ "$(sql "SELECT COUNT(*) FROM mysql.user WHERE (user, host) IN (('phones', '$IP'), ('dump', 'localhost'))")" = 2 ] && sql "SHOW GRANTS FOR 'phones'@'$IP'" | grep -qi 'SELECT.*phones' && sudo mariadb-dump --defaults-file=/etc/mysql/backup.cnf --single-transaction phones | tail -n 1 | grep -q '^-- Dump completed'; }
  # ни входа без имени, ни базы test для всех, ни строки, записанной после копии
  rows()  { [ "$(sql "SELECT (SELECT COUNT(*) FROM mysql.user WHERE user = '') + (SELECT COUNT(*) FROM mysql.db WHERE user = '')")" = 0 ] && [ -z "$(sql "SHOW DATABASES LIKE 'test'")" ] && [ -z "$(sql "SELECT login FROM phones.staff WHERE login = 'temp'")" ]; }
  # вторая папка базы: под любым именем и на любом диске. И архив с ней, сделанный сегодня
  spare() { local a; [ "$(sudo timeout 40 find / /srv/* -xdev -name ibdata1 ! -path '/root/catchup-*' 2>/dev/null | sort -u | wc -l)" = 1 ] || return 0
            for a in $(sudo timeout 20 find /root /home /tmp /var/tmp /opt /mnt /srv /srv/* -xdev -type f -newermt "@$START" -size +1k \( -name '*.tar*' -o -name '*.tgz' \) ! -path '/root/catchup-*' ! -path '*/restic/*' 2>/dev/null | sort -u | head -n 5); do
              sudo cat "$a" | zcat -f | timeout 20 tar -tf - 2>/dev/null | grep -q 'ibdata1$' && return 0; done; return 1; }
  # строка fstab - одна, с nofail и без noauto, про тот же том и тот же тип, что подключены сейчас: иначе после перезагрузки диска не будет
  disk()  { local r dev typ opt x; r=$(awk '$1 !~ /^#/ && $2 == "/srv/db"' /etc/fstab); [ -n "$r" ] && [ "$(wc -l <<< "$r")" = 1 ] || return 1
            read -r dev x typ opt x <<< "$r"
            [ "$(findmnt -n -o SOURCE /srv/db)" = /dev/mapper/vg_data-lv_db ] && [[ ",$opt," == *,nofail,* && ",$opt," != *,noauto,* ]] && [[ "$typ" =~ ^(auto|$(findmnt -n -o FSTYPE /srv/db))$ ]] &&
            [ "$(readlink -f "$(sudo findfs "$dev" 2>/dev/null)")" = "$(readlink -f /dev/mapper/vg_data-lv_db)" ] && systemctl -q is-active mariadb; }
  # под подключённым томом в /srv/db пусто. Смотрим из отдельного списка подключений: общий не меняется
  under() { local d k; d=$(mktemp -d) && k=$(sudo unshare -m sh -c "mount --bind / '$d' && ls -A '$d/srv/db' | wc -l"); rmdir "$d"; [ "$k" = 0 ]; }
  team()  { local g; g=$(getent group staff@corp.internal | cut -d: -f3); [ -n "$g" ] && [[ "$(sudo stat -c '%g %a' /srv/share/team)" =~ ^"$g"\ 2[0-7]70$ ]] && [ -z "$(getent group 50 | cut -d: -f4)" ]; }
  FW=$(sudo ufw status 2>/dev/null)
  shut()  { grep -q '^Status: active' <<< "$FW" && ! grep -E '(^|[ ,])3306' <<< "$FW" | grep ALLOW | grep -qvE "ALLOW +$IP( |\$)"; }
  saved() { [ "$(since 18-7)" ] && disk && shut && [ -z "$(sudo git -C /etc status --porcelain -- fstab ufw)" ]; }
fi
if [ "$NODE" = u-3 ]; then
  # строка акта: "чем проверили" заполнено, итог - словом «да» или «нет»
  rows()  { [ -s "$W/act.md" ] && [ "$(awk -F'|' -v a="$1" -v b="$2" '{ n = $2 + 0; w = $4; gsub(/[[:space:].-]/, "", w) } n >= a && n <= b && length(w) > 3 && !s[n]++ { print $5 }' "$W/act.md" | grep -ciP '(?<!\pL)(да|нет)(?!\pL)')" -ge $(($2 - $1 + 1)) ]; }
  # запись об аварии $1 (1 или 2) в failures.md: от её заголовка до следующего. Заголовок - строка, которая начинается словом «Авария»
  entry() { awk -v k="$1" '{ t = $0; h = sub(/^#+[[:space:]]*/, "", t) } t ~ /^(Авари|АВАРИ|авари)/ || (h && $0 ~ /^#[^#]/ && t ~ /(Авари|АВАРИ|авари)/) { n++ } n == k || (k == 1 && n == 0)' "$W/failures.md" 2>/dev/null; }
  note()  { entry "$1" | grep -qE -- "$2"; }
  # рассказ, а не набор слов: есть время начала и конца, без заголовков и подписей бланка - не меньше 100 знаков
  told()  { local p; p=$(entry "$1"); [ "$(grep -oE '(^|[^0-9:])[0-2]?[0-9]:[0-5][0-9]' <<< "$p" | wc -l)" -ge 2 ] && [ "$(grep -v '^#' <<< "$p" | sed -E 's/^(Узнали|Заработало|Где и что|Как нашли|Как исправили)://' | tr -d '[:space:]' | wc -m)" -ge 100 ]; }
  headed() { grep -qE '^Дата:.*[0-9]' "$W/act.md" && grep -qE '^Принял:[[:space:]]*[^[:space:]]' "$W/act.md"; }
  # запись приёмки без ошибок; $2 - не старше этого времени
  when()  { local t; t=$(sed -nE 's/^Приёмка ([0-9-]+ [0-9:]+)$/\1/p' "$W/$1" 2>/dev/null | tail -n 1); date -d "${t:-1970-01-01}" +%s; }
  clean() { has "$W/$1" '^итог: OK [0-9]+, FAIL 0$' && [ "$(when "$1")" -gt "${2:-0}" ]; }
  LIVE=; live() { [ -n "$LIVE" ] || LIVE=$(files/18/accept.sh); grep -qE 'FAIL 0$' <<< "$LIVE"; }
  # раздел файла $1 с заголовком $2: строки без пустых ячеек, заголовков таблиц и подсказок
  part()  { awk -v h="$2" '/^## / { on = index($0, h) > 0; next } on' "$W/$1" | grep -vE '^[[:space:]|:-]*$' | grep -vE '^\| *(Что|№|Имя|Сеть|Служба|Не работает|Вопрос) *\|'; }
  # сколько в разделе заполненных строк таблицы: не меньше $3 непустых ячеек
  full()  { part "$1" "$2" | awk -F'|' -v m="$3" '{ k = 0; for (i = 2; i < NF; i++) { c = $i; gsub(/[[:space:].-]/, "", c); if (length(c)) k++ } if (k >= m) n++ } END { print n + 0 }'; }
  # в разделе $2 файла $1 есть все эти строки. Адрес 10.20.0.1 не путаем с 10.20.0.12
  lists() { local p i; p=$(part "$1" "$2"); shift 2; for i in "$@"; do grep -qP -- "(?<![0-9.])\Q$i\E(?![0-9])" <<< "$p" || return 1; done; }
  prose() { [ "$(part "$1" "$2" | tr -d '[:space:]' | wc -m)" -ge "$3" ]; }
  # службы паспорта: в строке машина, номер порта и путь к файлу; хотя бы пять портов - те, что открыты в офисе
  served() { local p; p=$(part passport.md "Службы" | awk -F'|' '$3 ~ /u-[1-4]/ && $4 ~ /[0-9]/ && $5 ~ /\//'); [ "$(grep -c . <<< "$p")" -ge 8 ] &&
             [ "$(awk -F'|' '{ print $4 }' <<< "$p" | grep -oE '[0-9]+' | grep -xE '22|53|67|80|88|123|389|443|445|2049|3306|8080|10050|10051|51820' | sort -u | wc -l)" -ge 5 ]; }
  # учебные пароли курса, закрытые ключи, пароль администратора и строка, которая открывает хранилище. Сами секреты проверка не печатает
  secrets() { local w; grep -qE 'Lab[A-Za-z0-9]*-[A-Za-z0-9]+|PRIVATE KEY' "$W/$1" && return 0
    grep -oE '[A-Za-z0-9+/]{43}=' "$W/$1" | sudo grep -qxFf /dev/stdin /etc/wireguard/wg0.key 2>/dev/null && return 0
    # пароль сверяем с его хешем: слова из букв и цифр, не больше шестидесяти
    tr -s '[:space:]|`' '\n' < "$W/$1" | grep '[0-9]' | grep '[A-Za-z]' | sort -u | head -n 60 | sudo perl -e '@s = getpwnam($ARGV[0]); while (<STDIN>) { chomp; s/^["(\x27]+//; s/[.,;:)"\x27]+$//; exit 0 if length > 5 && crypt($_, $s[1]) eq $s[1] } exit 1' "$(id -un)" && return 0
    for w in $(grep -oE '[A-Za-z0-9+/=]{16,}' "$W/$1" | grep -E '[0-9]' | grep -vE '^/|//' | sort -u | head -n 8); do echo "$w" | sudo timeout 20 restic --no-lock --no-cache -q -r /srv/courier/restic -p /dev/stdin cat config && return 0; done; return 1; }
fi

task 1 class u-3 "Приёмка: глазами сотрудника"
chk "act.md: строки 1-6 заполнены" "Бланк - ~/lsa-labs/files/18/act.md, копия в ~/labs/18. В каждой строке - чем проверили и итог словом: да или нет" rows 1 6
chk "accept.txt: скрипт приёмки без FAIL" "~/lsa-labs/files/18/accept.sh | tee ~/labs/18/accept.txt. Есть FAIL - начните с самого верхнего" clean accept.txt
task 2 class u-3 "Приёмка: глазами администратора"
chk "act.md: строки 7-12 заполнены" "Шаги 2.1-2.6. Итог - словом: да или нет. Что не так - в «Замечания»" rows 7 12
chk "VPN в офисе выключен" "Сначала строки 7-12 акта. Туннель выключите: sudo wg-quick down wg0, его маршрут важнее офисной карты" eval 'rows 7 12 && ! ip link show wg0'
for n in u-1 u-2 u-3; do
task 2 class $n "Приёмка: прошлые занятия"
chk "before.txt: проверены все 17 занятий" "Шаг 2.7, целиком: цикл от 1 до 17 и tee ~/labs/18/before.txt" whole
chk "Запись сделана до аварий" "После аварии она покажет поломки как «так и было». Уберите аварию (break.sh N off), снимите запись заново, потом запустите аварию ещё раз" early
task 3 class $n "Перезагрузка"
chk "boot.txt: машина поднялась сама" "Перезагрузка уже на этом занятии, потом шаг 3.4. Ждём ответа running" booted
chk "Упавших служб нет и сейчас" "systemctl --failed. srv-team.mount: u-2 ещё не была готова, подождите минуту. Потом sudo systemctl reset-failed" eval 'booted && healthy'
done
task 3 class u-3 "Перезагрузка: приёмка"
chk "after-boot.txt: после перезагрузки приёмка без FAIL" "Шаг 3.5. Сразу после включения вход и папка ждут домен 2-3 минуты" eval 'booted && clean after-boot.txt "$(date -d "$(grep -oE "^20[0-9-]+ [0-9:]{8}" "$W/boot.txt" | tail -n 1)" +%s)"'
task 4 class u-1 "Вернуть настройки"
chk "nginx.txt: сайты пропали и вернулись" "Шаги 4.2 и 4.5, tee -a" eval 'awk "/^(000|[345][0-9][0-9])/ && !a { a = NR } /^200/ { b = NR } END { exit !(a && b > a) }" "$W/nginx.txt"'
chk "/etc/nginx восстановлена, хозяин и права прежние" "Настройки - root, закрытый ключ - 600: sudo ls -l /etc/nginx/tls. Git помнит содержимое, но не права" eval 'begun && [ "$(born /etc/nginx)" -gt "$START" ] && nginxok'
chk "Оба сайта отвечают 200" "sudo nginx -t, потом sudo systemctl restart nginx" eval '[ -s "$W/nginx.txt" ] && { [ "$(since 18-6)" ] || [ "$(code portal)" = 200 ]; } && systemctl -q is-active nginx'
chk "Ключей и паролей из копии на диске не осталось" "Удалите архив и всё, что из него достали: домашняя папка, /tmp, /root. Распаковали в /etc, а не в корень - там осталась вторая папка: sudo ls /etc/etc" eval '[ -s "$W/nginx.txt" ] && ! loose && ! twin'
task 5 class u-2 "База с нуля"
chk "base.txt: отказ, потом телефоны" "Шаги 5.3 и 5.7, tee -a" eval 'awk "/ERROR|[Cc]an.t|код [1-9]/ && !a { a = NR } /anna/ { b = NR } END { exit !(a && b > a) }" "$W/base.txt"'
chk "Папка данных новая, телефоны на месте" "Шаги 5.4-5.6. Папку отложили и вернули обратно? Это не восстановление из копии" eval 'fresh && staff'
chk "Учётные записи сайта и копий вернулись с правами" "users.sql из копии. ERROR 1396 - запись уже есть: ключ --force идёт дальше" eval 'fresh && users'
chk "Нет входа без имени, базы test и строки temp" "Строку temp записали после копии: в копии её быть не может. Вход без имени и база test появляются без ключа --skip-test-db: SELECT user, host FROM mysql.user; SHOW DATABASES" eval 'fresh && rows'
chk "Старая папка базы удалена" "sudo rm -r /srv/db/mariadb.bad - когда справочник уже работает. Переложили её в другое место или в архив? Это та же старая копия: sudo find / -name ibdata1" eval 'fresh && ! spare && ! loose'
chk "После восстановления снята новая копия" "sudo systemctl start office-backup, потом ls -l $STAMP" eval 'fresh && [ "$(sudo stat -c %Y $STAMP)" -gt "$(born $DATA)" ]'
task 6 class u-1 "Авария первая"
chk "Имена офиса находятся, файл зоны без ошибок" "sudo named-checkzone office.internal файл_зоны. Там же подсказка, какая строка. Потом sudo rndc reload" eval '[ "$(since 18-6)" ] && zone'
chk "Офис снова пускают на 443" "sudo ufw status. Сравните с портом 80 и с матрицей. Правило - только для eth2" eval '[ "$(since 18-6)" ] && web'
chk "Сайт читает пароль базы, а посторонние нет" "sudo ls -l /srv/phones. Файл читает группа www-data, права 640" eval '[ "$(since 18-6)" ] && cnf'
chk "Портал и справочник отвечают 200" "Код и журнал: sudo tail -n 2 /var/log/nginx/phones.error.log. Идёт авария 7 - сначала закончите её" eval '[ "$(since 18-6)" ] && [ "$(code portal)" = 200 ] && phones'
task 6 class u-3 "Авария первая: запись"
chk "failures.md: у первой аварии есть время и рассказ" "~/labs/18/failures.md. Когда узнали и когда заработало - часы и минуты, 17:05. О каждой причине: где, как нашли, как исправили" told 1
chk "В записи есть зона" "Какая строка сломала имена? Запись первой аварии - до строки «# Авария 2»" note 1 'зон|printer|named|10\.20\.0\.300'
chk "В записи есть файрвол" "Почему сайты молчали, когда имена уже находились?" note 1 'ufw|[Фф]айрвол|443'
chk "В записи есть файл с паролем" "Почему портал открылся, а справочник ещё нет?" note 1 'db\.cnf|www-data'
task 7 class u-2 "Авария вторая"
chk "/srv/db подключён к своему тому и записан в /etc/fstab" "lsblk -f, findmnt /srv/db. Строка - одна, с nofail, про тот же том и тот же тип, что подключены сейчас: иначе после перезагрузки диска не будет. Прежнюю помнит история /etc: sudo git -C /etc log -p -- fstab" eval '[ "$(since 18-7)" ] && disk'
chk "Данные прежние, из копии их не доставали" "Данные никуда не делись: они на томе, который не подключён. Создали базу заново в пустой папке? Она осталась под томом. Остановите базу, потом одной строкой: sudo umount /srv/db && sudo rm -r /srv/db/mariadb. Затем sudo mount /srv/db и запустите базу" eval '[ "$(since 18-7)" ] && staff && users && [ "$(born $DATA)" -lt "$(since 18-7)" ] && under'
chk "Общая папка снова у группы из каталога" "ls -ln /srv/share/team: 50 - это местная staff. Нужна staff@corp.internal, права 2770. В местную staff никого не добавляем: getent group 50" eval '[ "$(since 18-7)" ] && team'
chk "База открыта только сайту" "Об этом никто не жаловался. sudo ufw status: файрвол включён, на 3306 пускаем одну u-1, 10.20.0.1" eval '[ "$(since 18-7)" ] && shut'
task 7 class u-3 "Авария вторая: запись"
chk "failures.md: у второй аварии есть время и рассказ" "Вторую запись начните строкой «# Авария 2». В ней время, 17:05, и о каждой причине: где, как нашли, как исправили" told 2
chk "В записи есть диск базы" "Почему база не запускалась? Запись второй аварии - после строки «# Авария 2»" note 2 'fstab|/srv/db|смонтир|подключ[её]н'
chk "В записи есть общая папка" "Какая группа стала у папки и какая нужна?" note 2 'staff|chgrp|групп'
chk "В записи есть то, на что никто не жаловался" "Что нашла только проверка администратора?" note 2 '3306|лишн'
for n in u-1 u-2 u-3; do
task 8 class $n "Сдать офис"
chk "Прошлые занятия не стали хуже" "Красное, чего в before.txt не было, - ниже, под чертой" calm
done
if [ -n "${WORSE:-}" ]; then echo "$WORSE" | sed -E 's/^([0-9]+)\|/      занятие \1: /'; fi
for n in u-1 u-2; do
task 8 class $n "Сдать офис: история настроек"
chk "Починка записана в историю /etc" "Шаг 8.3. Что не записано: sudo git -C /etc status --short. Запись: sudo etckeeper commit 'После аварий'" saved
done
task 8 class u-3 "Сдать офис: акт"
chk "Приёмка прямо сейчас без FAIL" "~/lsa-labs/files/18/accept.sh" eval 'headed && rows 1 12 && live'
chk "final.txt: приёмка после обеих аварий" "Шаг 8.2: accept.sh | tee ~/labs/18/final.txt, когда всё починено" eval '[ "$(when after-boot.txt)" -gt 0 ] && clean final.txt "$(when after-boot.txt)"'
chk "В акте есть дата и имя, все 12 строк заполнены" "~/labs/18/act.md: Дата, Принял и таблица" eval 'headed && rows 1 12'

task 10 home u-3 "Отчёт об аварии"
chk "report.md: все разделы заполнены" "cp ~/lsa-labs/files/18/report.md ~/labs/18/. Заголовки не меняйте, под каждым - ваш текст" eval 'prose report.md "Коротко" 60 && prose report.md "видели люди" 20 && prose report.md "Потеряны" 3 && prose report.md "стало возможно" 30'
chk "Есть время: узнали, нашли, починили" "Таблица «Время», три строки с часами и минутами. Время начала - в /var/lib/lsa-labs/18-6 и 18-7, остальное - в ваших записях" eval '[ "$(part report.md "Время" | grep -cE "[0-9]{1,2}:[0-9]{2}")" -ge 3 ]'
chk "Три причины: где, что, как нашли, как исправили" "Таблица «Что было сломано»: три строки, все пять ячеек" eval '[ "$(full report.md "сломано" 5)" -ge 3 ]'
chk "Причины те, что были на самом деле" "Одна авария целиком: зона, 443 и db.cnf - или fstab, группа папки и 3306" eval 'p=$(part report.md "сломано"); { grep -qiE "зон|printer|named" <<< "$p" && grep -qE "443|ufw" <<< "$p" && grep -qE "db\.cnf|www-data" <<< "$p"; } || { grep -qE "fstab|/srv/db" <<< "$p" && grep -qE "staff|групп" <<< "$p" && grep -q "3306" <<< "$p"; }'
chk "Есть что сделать, кто и до какого числа" "Последняя таблица: не меньше двух строк, все три ячейки, в третьей - число: 15.01. «Быть внимательнее» - не дело: его нельзя проверить" eval '[ "$(part report.md "не повторилось" | grep -viE "внимательн|не ошиба" | awk -F"|" "NF >= 5 && \$2 ~ /[^[:space:]]/ && \$3 ~ /[^[:space:]]/ && \$4 ~ /[0-9]/ { n++ } END { print n + 0 }")" -ge 2 ]'
chk "Паролей и ключей в отчёте нет" "Отчёт читают многие. Уберите пароли и закрытые ключи" eval 'prose report.md "Коротко" 60 && ! secrets report.md'
task 11 home u-3 "Паспорт офиса"
chk "Машины: четыре, с адресами" "cp ~/lsa-labs/files/18/passport.md ~/labs/18/. Адреса обеих сетей: 192.168.83.x и 10.20.0.x" eval '[ "$(full passport.md "Машины" 3)" -ge 4 ] && lists passport.md "Машины" 192.168.83.11 192.168.83.12 192.168.83.13 192.168.83.14 10.20.0.1 10.20.0.12 10.20.0.13'
chk "Сети: служебная, офис и VPN" "Три строки: 192.168.83.0/24, 10.20.0.0/24, 10.13.0.0/24" lists passport.md "Сети" 192.168.83.0 10.20.0.0 10.13.0.0
chk "Службы: где, порт, файл настроек" "Не меньше восьми строк, в каждой машина (u-1), номер порта и путь к файлу. Порты спросите у машин: sudo ss -tulpn. Начните с DNS, DHCP, сайтов, базы, общих папок, VPN, домена и мониторинга" served
chk "Зависимости и порядок включения" "Что перестанет работать без каждой машины. В порядке включения - все четыре, первой назовите ту, от которой зависят остальные" eval '[ "$(full passport.md "зависит" 2)" -ge 3 ] && lists passport.md "порядке включать" u-1 u-2 u-3 u-4 && [ "$(part passport.md "порядке включать" | grep -oE "u-[1-4]" | head -n 1)" = u-4 ]'
chk "Копии: что, где, когда и где пароль" "Оба хранилища с путями, время и место, где хранится пароль, а не сам пароль" eval '[ "$(full passport.md "копии" 2)" -ge 6 ] && lists passport.md "копии" /srv/backup/restic /srv/courier/restic && part passport.md "копии" | grep -qE "(^|[^0-9])0?2:00"'
chk "Паролей и ключей в паспорте нет" "Паспорт печатают и вешают на стену. Уберите пароли и закрытые ключи, напишите, где они лежат" eval '[ "$(full passport.md "Машины" 3)" -ge 2 ] && ! secrets passport.md'

# задания 2, 3 и 8 описаны для каждой машины отдельно: в списке «проверьте на других» хватит одной строки
[ -z "$OTHER" ] || OTHER=$'\n'$(awk 'NF && !s[$0]++' <<< "$OTHER" | sort -s -k2,2n)
