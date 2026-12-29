# Занятие 3. Журналы и время
[ "$NODE" = u-3 ] || need_sudo
F=$PWD/files/03/web.log
LOG=/var/log/office/web.log
RULE=/etc/logrotate.d/office
jt()     { sudo journalctl -t "$1" --no-pager -o cat | grep -qE "$2"; }
window() { # от первой строки 10:15 до первой строки 10:20
  [ "$(sed -n 1p "$W/window.log" | grep -c 'T10:15')" = 1 ] && tail -n 1 "$W/window.log" | grep -q 'T10:20' && [ "$(wc -l < "$W/window.log")" -eq 50 ]
}
clean()  { [ "$(wc -l < "$W/web-clean.log")" -eq "$(wc -l < "$F")" ] && ! grep -qE '192\.168\.' "$W/web-clean.log" && grep -q '/new.html' "$W/web-clean.log"; }
top()    { sed -n 1p "$W/$1" | grep -qE "^ *$2 $3\$"; }
limit()  { # действует последнее значение, и journald уже перезапущен с ним
  [ "$(systemd-analyze cat-config systemd/journald.conf | grep '^SystemMaxUse=' | tail -n 1)" = SystemMaxUse=200M ] &&
    sudo journalctl -u systemd-journald -o cat --no-pager | grep '^System Journal' | tail -n 1 | grep -q 'max 200M'
}
own_cfg() { [ -n "$(sudo grep -ls '^SystemMaxUse=' /etc/systemd/journald.conf.d/*.conf)" ]; }
ident()  { [ "$(systemctl show -p SyslogIdentifier --value office-web)" = office-web ] && systemctl is-active office-web; }
cfg()    { sudo grep -ls "office-web" /etc/rsyslog.d/*.conf && sudo rsyslogd -N1; }
live()   { # новый запрос доходит до web.log и не попадает в syslog
  local m="check-$RANDOM$RANDOM" i
  curl -s -m 5 -o /dev/null "http://localhost:8080/?$m" || return
  for i in 1 2 3 4 5; do sudo grep -q "$m" "$LOG" && break; sleep 1; done
  sudo grep -q "$m" "$LOG" && ! sudo grep "office-web\[" /var/log/syslog | grep -q "$m"
}
back()   { # поломка была, и после неё rsyslog снова пишет общий журнал
  jt rsyslogd 'could not interpret master config' && cfg && sudo tail -n 1 /var/log/syslog | grep -q "^$(date -u +%Y-%m-%d)"
}
rule()   { sudo test -s "$RULE" && sudo logrotate -d "$RULE" 2>&1 | grep -q "^rotating pattern: $LOG .*(7 rotations)" && ! sudo logrotate -d "$RULE" 2>&1 | grep -qE '^error|unknown option'; }
turned() { sudo grep -q "\"$LOG\"" /var/lib/logrotate/status && sudo test -s "$LOG.1"; }
post()   { sudo grep -v '^ *#' "$RULE" | sed -n '/postrotate/,/endscript/p' | grep -qE 'rsyslog-rotate|HUP.*rsyslog'; }
fd()     { # rsyslog держит открытым web.log, а не web.log.1
  local l; l=$(sudo ls -l "/proc/$(systemctl show -p MainPID --value rsyslog)/fd") && grep -q "$LOG\$" <<< "$l" && ! grep -q "$LOG\.[0-9]" <<< "$l"
}
stepped() { jt chronyd 'System clock was stepped by -?[0-9]{3,}\.'; }
synced() { stepped && [ "$(timedatectl show -p NTPSynchronized --value)" = yes ] && systemctl is-active chrony; }
packed() { rule && sudo grep -qE '^ *compress' "$RULE" && sudo grep -qE '^ *delaycompress' "$RULE" && [ -n "$(sudo find /var/log/office -name 'web.log*.gz')" ]; }
shop()   { local o; o=$(logrotate -d -s /dev/null "$W/shop.conf" 2>&1) && ! grep -qE '^error|unknown option' <<< "$o" && grep -qE '^rotating pattern: .*after 1 days .*\(5 rotations\)' <<< "$o"; }

task 1 class u-2 "sed: нужный кусок журнала"
chk "window.log: записи с 10:15 до 10:20" "sed -n печатает только то, что вы просите; границы - два шаблона через запятую" window
chk "web-clean.log: все строки на месте, адресов нет" "Адрес - это 192.168.83. и число. Замена делается командой s" clean
task 2 class u-2 "awk: колонки и счёт"
chk "top-404.txt: какую страницу чаще всего не находят" "Номер колонки с кодом ответа и колонки со страницей; самое частое - первой строкой" top top-404.txt 23 /new.html
chk "top-ip.txt: кто прислал больше всего запросов" "Считайте только строки с GET" top top-ip.txt 60 192.168.83.77
task 3 class u-2 "Кто ломится по SSH"
chk "В журнале есть попытки с чужими именами" "Попробуйте войти с u-3 как admin" bash -c 'sudo journalctl -t sshd-session --no-pager -o cat | grep -q "^Invalid user"'
chk "ssh-top.txt: попытки посчитаны по адресам" "В какой колонке адрес?" has "$W/ssh-top.txt" '^ *[0-9]+ 192\.168\.83\.13$'
task 4 class u-2 "Лимит журнала"
chk "Лимит в своём файле, файл пакета не изменён" "Каталог /etc/systemd/journald.conf.d" own_cfg
chk "journald работает с лимитом 200M" "После правки нужен restart systemd-journald" limit
task 5 class u-2 "Свой файл для страницы офиса"
chk "Служба пишет в журнал под именем office-web" "Строка SyslogIdentifier= в drop-in и restart" ident
chk "Правило для office-web есть, настройки rsyslog без ошибок" "sudo rsyslogd -N1 назовёт файл и строку" cfg
chk "Новый запрос виден в /var/log/office/web.log и только там" "Правило в /etc/rsyslog.d, за ним & stop, потом restart rsyslog" live
task 6 class u-2 "Опечатка в rsyslog"
chk "Поломка была, теперь /var/log/syslog снова пишется" "Сначала сломайте: шаг 6.2. Потом проверка настроек и restart" back
task 7 class u-2 "Правило ротации"
chk "Правило для web.log без ошибок, хранить 7 копий" "sudo logrotate -d /etc/logrotate.d/office" rule
chk "Ротация была: есть web.log.1" "Не ждите сутки: logrotate -f" turned
task 8 class u-2 "postrotate"
chk "В правиле есть команда для rsyslog" "Как это сделано в /etc/logrotate.d/rsyslog?" post
chk "rsyslog пишет в web.log, а не в старую копию" "Какой файл открыт: sudo lsof /var/log/office/web.log*" fd
task 8 class u-3 "Записи о поломках"
chk "В failures.md есть запись о rsyslog" "Симптом, как нашли, причина, как исправили: ~/labs/03/failures.md" has "$W/failures.md" 'rsyslog|syslog'
chk "В failures.md есть запись о ротации" "Куда писала служба после ротации?" has "$W/failures.md" 'web\.log\.1|postrotate|logrotate'
task 9 class u-1 "Часы отстали"
chk "chrony исправил большую ошибку часов" "Остановите chrony и сдвиньте часы: шаг 9.3" stepped
chk "После этого часы снова синхронизированы" "Работает ли chrony? Подождите минуту и посмотрите chronyc -n sources: нужна строка с ^*" synced

task 11 home u-2 "Сжатие старых копий"
chk "Старые копии сжаты, последняя - нет" "Нужны compress и delaycompress и две ротации" packed
task 12 home u-3 "Чистка журнала"
chk "В vacuum.txt размер до и после" "journalctl --disk-usage до и после чистки" bash -c '[ "$(grep -c "take up" ~/labs/03/vacuum.txt)" -ge 2 ]'
task 13 home u-2 "Три ошибки в правиле"
chk "shop.conf без ошибок: каждый день, 5 копий" "logrotate -d -s state shop.conf покажет строки с ошибками" shop
task 14 home u-3 "Часовой пояс"
chk "В timezone.txt одно и то же время в двух поясах" "date и date -u подряд" bash -c 'grep -q "+03" ~/labs/03/timezone.txt && grep -q UTC ~/labs/03/timezone.txt'
chk "Пояс сервера снова UTC" "timedatectl set-timezone" bash -c '[ -s ~/labs/03/timezone.txt ] && [ "$(date +%z)" = +0000 ]'
task 15 home u-3 "copytruncate"
chk "Копии есть, программа писала в тот же файл" "Ротацию запускают, пока ticker работает" bash -c 'cd ~/labs/03 && [ -s ticker.log ] && [ -s ticker.log.1 ] && grep -q copytruncate ticker.conf'
chk "Пропуски строк посчитаны в gaps.txt" "Склейте копии от старой к новой и сравните номера соседних строк" has "$W/gaps.txt" 'последняя'
task 16 star u-1 "Лог-сервер"
chk "Записи с u-2 дошли до u-1" "Файл /var/log/remote/u-2.log" bash -c 'sudo grep -q " u-2 " /var/log/remote/u-2.log'
chk "Записи собраны, приём снова закрыт" "Порт 514 без пароля и шифрования держать открытым не надо" bash -c 'sudo test -s /var/log/remote/u-2.log && ! sudo ss -tln | grep -q ":514 "'
