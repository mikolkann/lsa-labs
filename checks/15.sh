# Занятие 15. MariaDB
need_sudo
MARK=/var/lib/lsa-labs
note()    { has "$W/failures.md" "$1"; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
PHONES=phones.office.internal IP=10.20.0.1 DB=10.20.0.12
page()    { curl -s -m 10 -kL --resolve "$PHONES:443:$IP" --resolve "$PHONES:80:$IP" "$@" "https://$PHONES/"; }

if [ "$NODE" = u-2 ]; then
  sql()     { sudo mariadb --no-defaults --connect-timeout=5 -N -B -e "$1" 2>/dev/null; }
  # то, что сервер взял сейчас, и то, что возьмёт после перезапуска (файлы настроек)
  NOW=$(sql "SHOW GLOBAL VARIABLES WHERE Variable_name IN ('datadir','bind_address','innodb_buffer_pool_size','skip_grant_tables','skip_networking')")
  CONF=$(sudo -u mysql /usr/sbin/mariadbd --help --verbose 2> /dev/null)
  CERR=$(sudo -u mysql /usr/sbin/mariadbd --help --verbose 2>&1 > /dev/null | grep ERROR)
  now()     { awk -F'\t' -v k="$1" '$1 == k { print $2 }' <<< "$NOW"; }
  conf()    { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ +/, ""); v = $0 } END { print v }' <<< "$CONF"; }
  same()    { [ -n "$(now "$1")" ] && [ "$(now "$1")" = "$(conf "$2")" ]; }
  conf_ok() { [ -n "$CONF" ] && [ -z "$CERR" ]; }
  up()      { systemctl -q is-active mariadb && [ -n "$NOW" ]; }
  ondisk()  { [ "$(sudo findmnt -n -o TARGET -T "$(sudo readlink -f "$1")" 2>/dev/null)" = /srv/db ]; }
  DD=$(sudo readlink -f "$(now datadir)" 2>/dev/null)
  # файлы базы вне её папки: старые данные и забытые копии, в них хеши паролей. По ссылкам find не ходит
  strays()  { sudo timeout 30 find /var/lib /var/backups /srv /srv/db /srv/backup /home /tmp /var/tmp /opt -xdev \( -name global_priv.MAD -o -name ibdata1 \) 2>/dev/null | grep -vF "$DD/" | grep -q .; }
  # папка данных: хозяин mysql, посторонним внутрь хода нет
  shutd()   { [ "$(sudo stat -c %U "$DD")" = mysql ] && [ -z "$(sudo find "$DD" -maxdepth 1 \( -perm /002 -o -type d ! -path "$DD" -perm /005 -o -name ibdata1 -perm /004 \))" ]; }
  # свои строки - только в local/, и не шире своей папки
  aaown()   { ! sudo grep -qE '^[^#]*/srv' /etc/apparmor.d/mariadbd && ! sudo grep -qE '^[[:space:]]*(owner[[:space:]]+)?/(srv/)?(\*\*?|\{,\*\*\})?[[:space:]]' /etc/apparmor.d/local/mariadbd; }
  # профиль действует на работающую базу
  locked()  { sudo cat "/proc/$(systemctl show -P MainPID mariadb)/attr/current" | grep -q '(enforce)' && ! sudo grep -qE '^[^#]*flags=.*complain' /etc/apparmor.d/mariadbd; }
  unit()    { systemctl show -P "$1" mariadb | tr ' ' '\n' | grep -qxF "$2"; }
  disk()    { unit Requires srv-db.mount && unit After srv-db.mount; }
  # адрес карты: ждать сеть. Слушает все адреса - ждать нечего
  net()     { [[ "$(conf bind-address)" =~ ^(0\.0\.0\.0|\*|::)$ ]] || { unit After network-online.target && { unit Wants network-online.target || unit Requires network-online.target; }; }; }
  listens() { ss -ltnH 'sport = :3306' | grep -qE '(10\.20\.0\.12|0\.0\.0\.0|\*|\[::\]):3306 '; }
  # список адресов база принимает только без пробелов и без 0.0.0.0 внутри
  bindok()  { [[ "$(conf bind-address)" =~ ^(0\.0\.0\.0|\*|::|([0-9.]+,)*10\.20\.0\.12(,[0-9.]+)*)$ ]]; }
  FW=$(sudo ufw status verbose 2>/dev/null)
  fw()      { grep -qE "$1" <<< "$FW"; }
  # все правила, под которые попадает порт 3306: сам порт, список, диапазон или все порты сразу.
  # Метка в начале: D - названы порты, A - все порты, X - правило для другого адреса сервера
  RULES=$(awk '/ (ALLOW|LIMIT|DENY|REJECT) IN / && !/\(v6\)/ {
    l = $0; sub(/ +#.*/, "", l); t = l; sub(/ +(ALLOW|LIMIT|DENY|REJECT) IN .*/, "", t); sub(/ on [a-z0-9.]+$/, "", t); sub(/ \(.*/, "", t)
    k = split(t, w, " "); p = w[k]; hit = 0; g = "D"
    if (p ~ /\/udp$/) next
    sub(/\/tcp$/, "", p)
    if (p == "Anywhere" || p ~ /^[0-9]+\.[0-9.\/]+$/) { hit = 1; g = "A" }
    if (w[1] ~ /^[0-9]+\.[0-9.]+$/ && w[1] != "10.20.0.12") g = "X"
    m = split(p, a, ","); for (i = 1; i <= m; i++) { if (a[i] == "3306") hit = 1; if (split(a[i], r, ":") == 2 && r[1] + 0 <= 3306 && r[2] + 0 >= 3306) hit = 1 }
    if (hit) print g " " l }' <<< "$FW")
  fwon()    { fw '^Status: active' && fw '^Default: deny \(incoming\)'; }
  # первым для 10.20.0.1 срабатывает разрешение, и больше никому не открыто
  door()    { fwon && grep -E '^[DA] .* IN +(10\.20\.0\.1(/32)?|10\.20\.0\.0/24|Anywhere) *$' <<< "$RULES" | head -n 1 | grep -qE '(ALLOW|LIMIT) IN'; }
  narrow()  { fwon && [ -n "$RULES" ] && ! grep -E '(ALLOW|LIMIT) IN' <<< "$RULES" | grep -qvE '^D .* IN +10\.20\.0\.1(/32)? *$'; }
  # учётные записи: имя, узел. Права - без хешей
  USERS=$(sql "SELECT User, Host FROM mysql.user WHERE User NOT IN ('mariadb.sys','mysql')")
  hosts()   { awk -F'\t' -v u="$1" '$1 == u { print $2 }' <<< "$USERS"; }
  grants()  { sql "SHOW GRANTS FOR '$1'@'$2'" | sed 's/ IDENTIFIED.*//' | grep -v 'GRANT USAGE '; }
  APPH=$(hosts phones | head -n 1); DUMPH=$(hosts dump | head -n 1)
  app()     { [ "$(hosts phones | wc -l)" = 1 ] && [[ "$APPH" =~ ^(10\.20\.0\.1|u-1\.office\.internal)$ ]]; }
  appg()    { local g; g=$(grants phones "$APPH"); [ -n "$g" ] && ! grep -qvE '^GRANT SELECT ON `phones`\.(\*|`staff`) TO [^ ]+$' <<< "$g"; }
  dumpu()   { local g; g=$(grants dump "$DUMPH"); [ "$(hosts dump | wc -l)" = 1 ] && [[ "$DUMPH" =~ ^(localhost|127\.0\.0\.1)$ ]] && grep -q 'SELECT' <<< "$g" && ! grep -qv 'ON `phones`\.' <<< "$g" &&
    ! sed 's/ ON .*//' <<< "$g" | grep -qE 'ALL PRIVILEGES|INSERT|UPDATE|DELETE|DROP|CREATE( |,|$)|ALTER|SUPER|FILE' && ! grep -q 'GRANT OPTION' <<< "$g"; }
  # root без пароля - только через sudo; записей без имени, без пароля и с узлом % нет
  nopw()    { sql "SELECT COUNT(*) FROM mysql.user WHERE User NOT IN ('root','mariadb.sys','mysql','') AND plugin IN ('mysql_native_password','') AND authentication_string = ''"; }
  clean()   { [ -n "$USERS" ] && ! grep -qE $'\t%$|^\t' <<< "$USERS" && [ "$(hosts root | grep -cvxE 'localhost')" = 0 ] && [ -z "$(now skip_grant_tables)" -o "$(now skip_grant_tables)" = OFF ] && ! sudo -u nobody mariadb -u root -e 'SELECT 1' && [ "$(nopw)" = 0 ]; }
  # у root нет пароля, который можно подобрать или подсмотреть; прав на весь сервер нет больше ни у кого
  rootpw()  { sql "SELECT Priv FROM mysql.global_priv WHERE User = 'root'" | grep -qE 'authentication_string\\?" *: *\\?"\*[0-9A-F]{40}'; }
  admins()  { sql "SELECT DISTINCT GRANTEE FROM information_schema.USER_PRIVILEGES WHERE PRIVILEGE_TYPE <> 'USAGE'" | grep -vE "^'(root|mariadb\.sys|mysql|phones|dump)'@"; }
  # пароли из командной строки и из файлов лабы: подходит ли хоть один к учётной записи
  leaked()  { local c q n
    c=$(sudo sh -c 'cat /home/*/.bash_history /root/.bash_history /home/*/labs/15/*' 2>/dev/null |
      grep -aoE -- "IDENTIFIED BY '[^']+'|PASSWORD\('[^']+'\)|(^|[[:space:]])-p[^[:space:]]+|--password=[^[:space:]]+" |
      sed -E "s/^IDENTIFIED BY '//; s/^PASSWORD\('//; s/'\)?\$//; s/^[[:space:]]*-p//; s/^--password=//; s/^[\"']//; s/[\"']\$//" |
      grep -xE '[A-Za-z0-9_.@#%+=:,/!^~*-]{3,64}' | sort -u | head -n 200)
    [ -n "$c" ] || return 1
    q=$(sed "s/.*/PASSWORD('&')/" <<< "$c" | paste -sd,)
    n=$(sudo mariadb --no-defaults -N -B 2>/dev/null <<< "SELECT COUNT(*) FROM mysql.user WHERE authentication_string <> '' AND authentication_string IN ($q)")
    [[ "$n" =~ ^[1-9] ]]; }
  staff()   { [ "$(sql "SELECT COUNT(DISTINCT login) FROM phones.staff WHERE (login,phone) IN (('anna','101'),('oleg','102'),('ivan','103'))")" = 3 ]; }
  DUMP=/srv/backup/db/phones.sql
  dumpok()  { sudo tail -n 1 $DUMP | grep -q '^-- Dump completed' && sudo grep -q 'CREATE TABLE `staff`' $DUMP && sudo grep -q "'anna'" $DUMP; }
  closed()  { [ -z "$(sudo find /srv/backup/db -maxdepth 0 \( -perm /077 -o ! -user root \))" ] || [ -z "$(sudo find /srv/backup/db -type f \( -perm /077 -o ! -user root \))" ]; }
  # пароль dump годится: пробуем снять только описание таблиц, на экран и на диск ничего не пишем
  cnf()     { [ -z "$(sudo find /etc/mysql/backup.cnf \( -perm /077 -o ! -user root \))" ] && sudo mariadb-dump --defaults-file=/etc/mysql/backup.cnf --single-transaction --no-data phones; }
  # в записи обе таблицы, рабочая и проверочная, и суммы у них одинаковые
  sum()     { awk -v t="$1" '{ for (i = 1; i < NF; i++) if ($i == t) for (j = i + 1; j <= NF; j++) if ($j ~ /^[0-9]+$/) { v = $j; break } } END { print v }' "$W/restore.txt"; }
  sums()    { [ -n "$(sum phones.staff)" ] && [ "$(sum phones.staff)" = "$(sum phones_test.staff)" ]; }
  # пароль dump и дамп живут каждый в одном месте
  DPW=$(sudo sed -nE 's/^[[:space:]]*password[[:space:]]*=[[:space:]]*"?([^"]*[^"[:space:]])"?[[:space:]]*$/\1/p' /etc/mysql/backup.cnf 2>/dev/null | head -n 1)
  dpwcopy() { printf '%s\n' "$DPW" | sudo timeout 20 grep -RqsF --exclude=.bash_history -f - /home ||
    [ -n "$(printf '%s\n' "$DPW" | sudo timeout 20 grep -RlsF --exclude-dir="${DD##*/}" -f - /etc /tmp /var/tmp /srv /opt /var/www 2>/dev/null | while read -r f; do sudo find "$f" -perm /004; done)" ]; }
  dcopies() { sudo timeout 20 grep -rlsI -m 1 --exclude-dir=db -e '^-- MariaDB dump' /home /tmp /var/tmp /var/www /opt /srv/backup 2>/dev/null | grep -q .; }
  single()  { [ -n "$DPW" ] && ! dpwcopy && ! dcopies; }
fi
if [ "$NODE" = u-1 ]; then
  CNF=/srv/phones/db.cnf
  PW=$(sudo sed -nE 's/^[[:space:]]*password[[:space:]]*=[[:space:]]*"?([^"]*[^"[:space:]])"?[[:space:]]*$/\1/p' $CNF 2>/dev/null | head -n 1)
  db()      { sudo timeout 10 mariadb --defaults-file=$CNF --connect-timeout=5 -N -B -e "$1" 2>/dev/null; }
  # файл с паролем: root и группа www-data, посторонним и на запись закрыт, владеет им не www-data
  shutf()   { sudo test -s $CNF && [ -z "$(sudo find $CNF \( -perm /027 -o ! -user root \))" ] && sudo -u www-data cat $CNF && [ -z "$(sudo find /srv/phones -maxdepth 0 \( -perm /002 -o -user www-data -perm /200 -o -group www-data -perm /020 \))" ]; }
  # пароля нет ни в папках сайтов, ни в домашних папках (история команд тоже там), ни в файлах, открытых всем, ни в истории git
  ingit()   { local g; for g in $(sudo find /srv/phones /var/www /home -maxdepth 4 -name .git -type d 2>/dev/null); do
      [ -z "$(sudo timeout 10 git -c safe.directory='*' --git-dir="$g" log --all --oneline -S"$PW" 2>/dev/null)" ] || return 0; done; return 1; }
  nocopy()  { [ -n "$PW" ] || return 1; ! printf '%s\n' "$PW" | sudo timeout 10 grep -RqsF -f - /var/www /home /root/.bash_history &&
    [ -z "$(printf '%s\n' "$PW" | sudo timeout 20 grep -RlsF -f - /tmp /var/tmp /srv /etc /opt 2>/dev/null | while read -r f; do sudo find "$f" -perm /004; done)" ] && ! ingit; }
  reads()   { db 'SELECT login FROM phones.staff' | grep -qx anna; }
  narrow()  { local g; g=$(db 'SHOW GRANTS' | sed 's/ IDENTIFIED.*//' | grep -v 'GRANT USAGE '); [ -n "$g" ] && ! grep -qvE '^GRANT SELECT ON `phones`\.' <<< "$g"; }
  nocsv()   { [ -z "$(sudo find /srv/phones /var/www -type f ! -name db.cnf -exec grep -lE '^(anna|oleg|ivan);' {} +)" ]; }
  indb()    { grep -qEi 'mysqli|PDO' /var/www/phones/index.php; }
  # текст ошибки базы - в журнал, а не посетителю: в нём имена и адреса
  FPM=$(ls -d /etc/php/*/fpm 2>/dev/null | sort -V | tail -n 1)
  quiet()   { ! grep -qiE "^[^/#]*(ini_set\\(['\"]display_errors['\"], *['\"]?(1|on|true|yes|std)|var_dump|print_r|(echo|print|die|exit)[^;]*(\\\$e\\b|getMessage|connect_error|->error))" /var/www/phones/index.php &&
    ! sudo grep -qsiE '^[[:space:]]*(display_errors[[:space:]]*=|php_(admin_)?(flag|value)\[display_errors\][[:space:]]*=)[[:space:]]*"?(on|1|true|yes|std)' "$FPM/php.ini" "$FPM"/pool.d/*.conf "$FPM"/conf.d/*.ini; }
  live()    { local b; b=$(page -w '\n%{http_code}\n'); grep -q '^200$' <<< "$b" && grep -q '^[[:space:]]*Phones' <<< "$b" && grep -q 'anna.*101' <<< "$b" && ! grep -q '<?php' <<< "$b"; }
fi

task 1 class u-2 "Установить и осмотреться"
chk "MariaDB работает и запустится после перезагрузки" "sudo systemctl enable --now mariadb. Не запускается - sudo journalctl -u mariadb -n 20. Пока база стоит, красные почти все пункты ниже" eval 'systemctl -q is-active mariadb && systemctl -q is-enabled mariadb'
chk "root входит в базу через sudo" "Служба стоит - сначала пункт выше. Работает, а sudo mariadb отвечает Access denied - у root сменили способ входа. Войдите с его паролем, mariadb -u root -p, и верните: ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket. Пока входа нет, красные почти все пункты ниже" up
chk "База спрашивает пароли и права" "В настройках skip-grant-tables: с ним входит кто угодно и может всё. grep -rn skip.grant /etc/mysql - строку удалить, потом restart" eval '[ -n "$CONF" ] && [ "$(now skip_grant_tables)" != ON ] && [ "$(conf skip-grant-tables)" != TRUE ]'
chk "root входит только через sudo, без пароля" "root.txt: команда без sudo, потом с sudo" order "$W/root.txt" 'ERROR (1698|1045)' '^root@localhost'
chk "where.txt: где были данные и какой адрес слушала база" "SELECT @@version, @@datadir, @@bind_address до переноса, шаг 1.3" has "$W/where.txt" '/var/lib/mariadb/ .*127\.0\.0\.1'
task 2 class u-2 "Данные на свой диск"
chk "Данные лежат на диске /srv/db" "sudo mariadb -e 'SELECT @@datadir'; findmnt /srv/db. datadir в 90-office.cnf, раздел [mariadbd]" eval 'up && ondisk "$(now datadir)" && same datadir datadir'
chk "apparmor.txt: база не запустилась из-за профиля" "sudo journalctl -k -g 'DENIED.*mariadbd'" has "$W/apparmor.txt" 'DENIED.*mariadbd.*/srv/db'
chk "AppArmor по-прежнему держит базу" "sudo aa-status: mariadbd в списке enforce. Нужные папки - в /etc/apparmor.d/local/mariadbd, выключать профиль не надо" eval 'up && locked'
chk "Разрешения AppArmor - две строки про свою папку в local/" "Файл пакета /etc/apparmor.d/mariadbd не правим, строк с /srv там быть не должно. В local/mariadbd - только папка данных, а не /** и не весь /srv" eval 'up && aaown'
chk "Без диска /srv/db служба не запустится" "sudo systemctl edit mariadb: раздел [Unit], RequiresMountsFor=/srv/db. Файл писали сами, а не через edit - sudo systemctl daemon-reload" disk
chk "Служба ждёт сеть" "Там же: Wants=network-online.target и After=network-online.target. Без них база после перезагрузки может не найти адрес 10.20.0.12" net
chk "Старых данных и копий папки базы нет" "Сначала убедитесь, что @@datadir - /srv/db/mariadb/. Потом sudo find / -xdev -name ibdata1: всё, что не в папке данных, удалите вместе с папкой" eval 'up && ondisk "$(now datadir)" && ! strays'
chk "Папка данных закрыта от посторонних" "Хозяин - mysql, остальным внутрь нельзя: sudo chmod -R o-rwx /srv/db/mariadb. Permission denied при верном хозяине лечат не правами, а строкой в AppArmor" eval 'up && shutd'
task 3 class u-2 "Три двери"
chk "База слушает 10.20.0.12, и после перезапуска тоже" "sudo ss -ltn 'sport = :3306'; bind-address = 10.20.0.12 в 90-office.cnf, раздел [mariadbd], потом restart. Адресом, а не именем: при загрузке имя может ещё не находиться" eval 'up && listens && bindok'
chk "Порт 3306 открыт для 10.20.0.1" "sudo ufw status numbered: разрешение для 10.20.0.1 на адрес 10.20.0.12, запрета выше него нет. Шаг 3.2" door
chk "Больше никому и ничего лишнего не открыто" "Правила для сети, туннеля, служебной сети и Anywhere удалите: sudo ufw delete НОМЕР. Правило для 10.20.0.1 - только порт 3306, а не все порты" narrow
task 3 class u-1 "Три двери"
chk "doors.txt: молчание, отказ, нет учётной записи" "Команда try три раза, с tee -a: до правила ufw, до bind-address и после" eval 'order "$W/doors.txt" "timed out|\(110\)" "refused|\(11[15]\)" && order "$W/doors.txt" "refused|\(11[15]\)" "1130"'
task 3 class u-3 "Три двери"
chk "С u-3 порт 3306 не виден" "sudo ufw status на u-2: лишнее правило. База - только для 10.20.0.1" eval 'ping -c 1 -W 2 $DB && ! nc -zw 3 $DB 3306 && ! nc -zw 3 192.168.83.12 3306'
task 4 class u-2 "База и две учётные записи"
chk "В таблице phones.staff три человека с телефонами" "sudo mariadb -t -e 'SELECT * FROM phones.staff'" staff
chk "phones входит только с 10.20.0.1" "SELECT user, host FROM mysql.user. Лишние записи с другим узлом удалите: DROP USER 'phones'@'УЗЕЛ'" app
chk "phones может только читать" "SHOW GRANTS FOR 'phones'@'10.20.0.1'. Лишнее: REVOKE ALL PRIVILEGES, GRANT OPTION FROM ..., потом GRANT SELECT" eval 'app && appg'
chk "dump входит только с самой u-2 и ничего не меняет" "'dump'@'localhost': SELECT, SHOW VIEW, TRIGGER на phones.* и ничего на *.*. Лишнее: REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'dump'@'localhost', потом GRANT заново" dumpu
chk "Входа для всех нет" "SELECT user, host FROM mysql.user: ни узла %, ни пустого имени, root - только localhost, у каждой записи есть пароль" clean
chk "У root нет пароля, других администраторов нет" "Пароль root не нужен: ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket. Записи с правами на *.*, кроме root: SHOW GRANTS FOR ..., потом DROP USER" eval 'up && ! rootpw && [ -z "$(admins)" ]'
chk "Паролей нет в истории команд и в файлах лабы" "Пароль в команде остаётся в ~/.bash_history, а файлы в ~/labs читают все. Смените его в консоли базы: ALTER USER ... IDENTIFIED BY '...'; новый впишите в файл через nano" eval 'up && ! leaked'
chk "users.txt: права записаны, хешей паролей нет" "Команда из шага 4.4 вместе с sed" eval 'has "$W/users.txt" "SELECT ON .phones..*TO .phones" && has "$W/users.txt" "TO .dump" && ! has "$W/users.txt" "\*[0-9A-F]{40}"'
task 5 class u-1 "Права проверяют отказом"
chk "Файл с паролем закрыт, но www-data его читает" "sudo chown root:www-data и sudo chmod 640 для $CNF. Папке - root и 755" shutf
chk "Пароля нет в папке сайта, в домашней папке и в файлах, открытых всем" "Пароль - только в $CNF. Найти: sudo grep -rlF 'ПАРОЛЬ' /var/www /home /srv /etc /tmp. Копии удалите. Пароль был в команде или в git - смените его: ALTER USER на u-2, потом $CNF" nocopy
chk "С этим паролем база пускает" "sudo mariadb --defaults-file=$CNF -e 'SELECT * FROM phones.staff'. Код ошибки сравните с таблицей из задания 3" reads
chk "Больше чтения приложению ничего нельзя" "Сначала пункт выше: без входа права не посмотреть. Потом SHOW GRANTS: только SELECT на phones" narrow
chk "rights.txt: чтение прошло, три отказа" "Цикл из шага 5.3" eval 'has "$W/rights.txt" "anna" && has "$W/rights.txt" "ERROR 1142.*INSERT" && has "$W/rights.txt" "ERROR 1142.*DROP" && has "$W/rights.txt" "ERROR 1142.*user"'
task 6 class u-1 "Справочник ходит в базу"
chk "Справочник отвечает 200 и показывает телефоны" "Сначала задание 5. Потом sudo tail -n 1 /var/log/nginx/phones.error.log. Class mysqli not found - нет пакета php8.5-mysql" eval '[ -n "$PW" ] && live'
chk "Телефоны берутся из базы" "/var/www/phones/index.php: программа из шага 6.2" indb
chk "Ошибку базы посетитель не видит" "В index.php: error_log(...) в журнал, посетителю - Sorry, no database. display_errors в программе и в настройках PHP выключен" eval 'indb && quiet'
chk "Старого списка телефонов на диске нет" "Сначала справочник должен работать. Потом sudo rm /srv/phones/staff.csv, копии тоже" eval 'live && indb && nocsv'
task 6 class u-3 "Справочник ходит в базу"
chk "after.txt: люди и телефоны те же" "before.txt снимают до переезда, after.txt - после: curl -s https://$PHONES/. Забыли before.txt - страница есть в записи прошлого занятия: sed -n '/^Phones/,/^Your address/p' ~/labs/14/php.txt" eval 'has "$W/after.txt" "anna.*101" && has "$W/before.txt" "anna.*101" && diff <(tr -d " \r" < "$W/before.txt" | sort) <(tr -d " \r" < "$W/after.txt" | sort)'
task 7 class u-2 "Копия базы"
chk "Файл с паролем dump читает только root, пароль верный" "sudo chmod 600 /etc/mysql/backup.cnf. Проверка: sudo mariadb-dump --defaults-file=/etc/mysql/backup.cnf --no-data phones" cnf
chk "Дамп целый: таблица, данные и последняя строка" "sudo tail -n 1 $DUMP: -- Dump completed on ... Снимите дамп заново, шаг 7.2" dumpok
chk "Дамп лежит на диске /srv/backup, посторонним закрыт" "sudo chmod 700 /srv/backup/db; findmnt /srv/backup" eval 'dumpok && closed && [ "$(sudo findmnt -n -o TARGET -T $DUMP)" = /srv/backup ]'
chk "Пароль dump и дамп - каждый в одном месте" "Пароль - только в /etc/mysql/backup.cnf, дамп - только в /srv/backup/db. Копии из домашней папки, /tmp и /etc удалите: sudo grep -rlE 'MariaDB dump|ПАРОЛЬ' /home /tmp /etc" eval 'dumpok && single'
chk "dump.txt: удача и неудача" "Последняя строка дампа, потом код команды с ошибкой в имени базы" eval 'has "$W/dump.txt" "^-- Dump completed" && has "$W/dump.txt" "^([^-].*)?[1-9]$"'
task 8 class u-2 "Восстановить и сравнить"
chk "restore.txt: контрольные суммы двух таблиц совпали" "В записи должны быть обе: CHECKSUM TABLE phones.staff, phones_test.staff. Разные - таблицу меняли после дампа: снимите дамп и повторите" sums
chk "Рабочая таблица на месте, проверочной базы нет" "sudo sh -c 'mariadb phones < $DUMP', DROP DATABASE phones_test" eval 'staff && [ "$(sql "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = \"phones\"")" = 1 ] && [ -z "$(sql "SHOW DATABASES LIKE \"phones\_test\"")" ] && [ -s "$W/restore.txt" ]'
task 8 class u-3 "Восстановить и сравнить"
chk "drop.txt: 503 без таблицы, потом 200" "curl -s -w '%{http_code}\\n' с tee -a: первый раз без таблицы, второй после восстановления" order "$W/drop.txt" '^50[0-9]([^0-9]|$)' '^200$'
task 9 class u-2 "Утро после коллеги"
chk "База запускается, в настройках нет ошибок" "Поломку запускали? sudo ~/lsa-labs/files/15/break.sh 9. Потом sudo journalctl -u mariadb -n 20 и файлы в /etc/mysql/mariadb.conf.d" eval '[ -e "$MARK/15-9" ] && up && conf_ok'
chk "База снова слушает 10.20.0.12" "sudo ss -ltn 'sport = :3306' и bind-address в файлах настроек" eval '[ -e "$MARK/15-9" ] && listens && bindok'
chk "Приложение снова может войти" "SELECT user, host FROM mysql.user: у phones узел 10.20.0.1. Создавали запись заново - верните GRANT SELECT" eval '[ -e "$MARK/15-9" ] && app && [ -n "$(grants phones "$APPH")" ]'
task 9 class u-3 "Утро после коллеги"
chk "Справочник отвечает 200" "Причина на u-1: sudo tail -n 1 /var/log/nginx/phones.error.log" eval '[ "$(page -o /dev/null -w "%{http_code}")" = 200 ] && [ -s "$W/drop.txt" ] && page | grep -q anna'
chk "В failures.md есть запись об опечатке" "Какая настройка не дала базе запуститься? ~/labs/15/failures.md" note 'con+ections'
chk "В failures.md есть запись об адресе" "Какой адрес слушала база?" note '127\.0\.0\.1|localhost|bind[-_]address'
chk "В failures.md есть запись об учётной записи" "Какой узел стоял у phones?" note '10\.20\.0\.11([^0-9]|$)'

task 11 home u-2 "Память для базы"
chk "buffer.txt: было 128, стало больше" "SELECT @@innodb_buffer_pool_size/1024/1024 до правки и после" order "$W/buffer.txt" '\| +128\.' '\| +(1[3-9][0-9]|[2-9][0-9][0-9])\.'
chk "Базе отдано 256 МБ, и после перезапуска тоже" "innodb_buffer_pool_size = 256M в 90-office.cnf, раздел [mariadbd], потом restart" eval 'up && [ "$(now innodb_buffer_pool_size)" -ge 200000000 ] && [ "$(now innodb_buffer_pool_size)" -le 1100000000 ] && same innodb_buffer_pool_size innodb-buffer-pool-size'
task 12 home u-2 "Кто кого ждёт"
chk "locks.txt: кто ждёт и кто держит" "Запрос из шага 12.3, пока второе окно висит" eval 'has "$W/locks.txt" "^\| +[0-9]+ \| UPDATE .*\| +[0-9]+ \|" && has "$W/locks.txt" "Sleep"'
chk "Учебной базы play нет" "DROP DATABASE play" eval 'up && [ -s "$W/locks.txt" ] && [ -z "$(sql "SHOW DATABASES LIKE \"play\"")" ]'
task 13 home u-3 "Туннель -L"
chk "tunnel.txt: напрямую закрыто, через туннель видна таблица" "Сначала nc на 10.20.0.12, потом mariadb -h 127.0.0.1 -P 3307, шаг 13.4" eval 'order "$W/tunnel.txt" "timed out" "phones@(u-1|10\.20\.0\.1|gateway).*anna"'
chk "Туннель закрыт, клиент базы удалён" "Ctrl+C в окне с ssh -N -L; sudo apt purge --autoremove mariadb-client" eval '[ -s "$W/tunnel.txt" ] && [ -z "$(ss -ltnH "sport = :3307")" ] && ! dpkg -s mariadb-client 2>/dev/null | grep -q "^Status: install ok"'
task 14 home u-1 "Туннель -R"
chk "reverse.txt: порт 9000 только для самой u-1, страница с u-3" "Шаг 14.3 при открытом туннеле" eval 'has "$W/reverse.txt" "127\.0\.0\.1:9000" && has "$W/reverse.txt" "черновик"'
chk "Туннель закрыт, запрет снят" "Ctrl+C на u-3; удалить 15-tunnels.conf, sshd -t, reload, шаг 14.7" eval '[ -s "$W/reverse.txt" ] && [ -z "$(ss -ltnH "sport = :9000")" ] && sudo sshd -T | grep -qx "allowtcpforwarding yes"'
task 14 home u-3 "Туннель -R: запрет"
chk "forbid.txt: сервер отказал в туннеле" "AllowTcpForwarding no на u-1, reload, потом новый ssh -R, шаг 14.6" has "$W/forbid.txt" 'remote port forwarding failed'
chk "На u-3 запрета нет, страница и туннели закрыты" "15-tunnels.conf создают только на u-1. Ctrl+C в окнах с python3 и ssh -N" eval '[ -s "$W/forbid.txt" ] && sudo sshd -T | grep -qx "allowtcpforwarding yes" && [ -z "$(ss -ltnH "sport = :8000 or sport = :1080")" ]'
task 15 home u-1 "Туннель -D"
chk "socks.txt: тот же запрос с u-3 и со шлюза" "Один curl напрямую, второй через --proxy, шаг 15.2, потом сразу 15.3" order "$W/socks.txt" '^10\.20\.0\.13 ' '^(10\.20\.0\.1|192\.168\.83\.11|127\.0\.0\.1) '
task 16 star u-2 "PostgreSQL"
chk "pg.txt: база и копия совпали" "pg_dump -Fc, pg_restore в другую базу, шаг 17.2" eval '[ "$(grep -cE "^(pgphones|pg_test)\|" "$W/pg.txt")" = 2 ] && [ "$(cut -d"|" -f2- "$W/pg.txt" | sort -u | wc -l)" = 1 ]'
task 17 star u-2 "PostgreSQL: уборка"
chk "Службы и порта 5432 на сервере нет" "apt purge 'postgresql*', правило ufw удалить" eval '[ -s "$W/pg.txt" ] && [ -z "$(ss -ltnH "sport = :5432")" ] && ! fw "^(10\.20\.0\.12 )?5432"'
task 17 star u-1 "PostgreSQL: сеть"
chk "pg.txt: таблица видна с u-1" "Три двери: listen_addresses, pg_hba.conf, ufw" has "$W/pg.txt" 'anna +\| 101'
