# Занятие 2. Службы и расписание
[ "$NODE" = u-3 ] || need_sudo
prop()   { systemctl show -p "$2" --value "$1"; }        # prop служба свойство
is()     { [ "$(prop "$1" "$2")" = "$3" ]; }
jr()     { local u=$1; shift; sudo journalctl -u "$u" --no-pager -o cat | grep -qE "$1"; }
page()   { curl -fs -m 5 "http://$1/" | grep -q Office; }
own()    { is office-web User office || return; local p; p=$(prop office-web MainPID); [ "${p:-0}" -gt 0 ] && [ "$(stat -c %U "/proc/$p")" = office ]; }
port()   { # systemd принял файлы, и команда ровно одна
  is office-web LoadState loaded && [ "$(systemctl show -p ExecStart office-web | grep -c '^ExecStart=')" -eq 1 ] &&
    systemctl show -p ExecStart office-web | grep -q 'http.server 8080 '
}
dropin() { prop "$1" DropInPaths | grep -q '/etc/systemd/system/'; }
clean()  { # свой файл есть, файл пакета не изменён
  dropin chrony && [[ "$(prop chrony FragmentPath)" == /usr/lib/* ]] && ! dpkg -V chrony | grep -q 'chrony\.service'
}
alive()  { is chrony Restart on-failure && systemctl is-active chrony; }
gone()   { jr lab-broken 'status=200/CHDIR' && is lab-broken LoadState not-found; }
sees()   { office-check 1; [ $? -eq 1 ]; }
timer()  { systemctl is-enabled office-check.timer && systemctl is-active office-check.timer; }
cronok() { crontab -l | grep -v '^ *#' | grep 'disk\.log' | grep -qF '\%'; }
daily()  { local l; l=$(crontab -l | grep -v '^ *#' | grep 'disk\.log') && ! grep -qE '^ *\*' <<< "$l"; }
verified() { local f="$W/typo.service"; [ -s "$f" ] && grep -q '^Restart=on-failure' "$f" && grep -q '^WantedBy=' "$f" && ! systemd-analyze verify "$f" 2>&1 | grep -q 'typo\.service'; }

task 1 class u-2 "Своя служба office-web"
chk "Служба запускается при загрузке" "Чем отличаются start и enable?" systemctl is-enabled office-web
chk "Служба работает" "systemctl status office-web" systemctl is-active office-web
chk "Работает от пользователя office" "Строка User= в разделе [Service]" own
task 2 class u-2 "Упала - поднимется сама"
chk "Служба поднимается после сбоя" "Строка Restart= и daemon-reload после правки" is office-web Restart on-failure
chk "Сбой был, systemd поднял службу" "Убейте процесс службы сигналом 9: шаг 2.1" jr office-web 'status=9/KILL'
task 3 class u-2 "Дополнение для chrony"
chk "chrony работает и поднимается после сбоя" "Что действует: systemctl show -p Restart chrony" alive
chk "Настройка в drop-in, файл из пакета не изменён" "Нужен отдельный файл: systemctl edit. Файлы в /usr/lib не правят" clean
task 4 class u-2 "Порт 8080 через drop-in"
chk "Порт задан в drop-in" "systemctl cat office-web покажет все файлы службы" dropin office-web
chk "Команда запуска одна, с портом 8080" "ExecStart - список: старую команду сначала стирают" port
chk "Страница открывается на порту 8080" "После правки нужен restart" page localhost:8080
task 4 class u-3 "Страница по сети"
# с занятия 10 файрвол u-2 пускает на сайт только из офисной сети
chk "http://u-2:8080/ открывается с u-3" "Работает ли служба на u-2? Тот ли порт?" eval 'page u-2:8080 || page 10.20.0.12:8080'
task 5 class u-2 "Три ошибки в юните"
chk "Первая ошибка найдена: 217/USER" "Запустите lab-broken и посмотрите журнал" jr lab-broken 'status=217/USER'
chk "Вторая ошибка найдена: 203/EXEC" "Исправляйте по одной, после каждой запускайте" jr lab-broken 'status=203/EXEC'
chk "Третья найдена: 200/CHDIR, учебная служба удалена" "Остановить, стереть файл, daemon-reload" gone
task 5 class u-3 "Запись об ошибках в юните"
chk "В failures.md есть запись о lab-broken" "Симптом, как нашли, причина, как исправили: ~/labs/02/failures.md" has "$W/failures.md" 'lab-broken|217|203'
task 6 class u-2 "Порт занят"
chk "Служба падала из-за занятого порта" "Займите порт 8080 во втором окне: шаг 6.1" jr office-web 'Address already in use'
chk "Сейчас office-web работает" "Кто держит порт: sudo ss -tlnp" systemctl is-active office-web
task 6 class u-3 "Запись о занятом порте"
chk "В failures.md есть запись о порте" "Что написала сама программа?" has "$W/failures.md" '[Пп]орт|Address already|8080'
task 7 class u-2 "Скрипт проверки"
chk "office-check говорит, что всё в порядке" "Запустите office-check: он назовёт проблему" office-check
chk "office-check видит проблему и возвращает код 1" "Проверьте с порогом 1: office-check 1; echo \$?" sees
task 8 class u-2 "Таймер"
chk "Таймер включён и работает" "Включают таймер, а не службу: office-check.timer" timer
chk "Таймер сработал" "Подождите до 5 минут: systemctl list-timers" bash -c '[ -n "$(systemctl show -p LastTriggerUSec --value office-check.timer)" ]'
chk "Служба office-check нашла поломку" "Остановите office-web и запустите службу office-check: шаг 8.6" jr office-check 'ПРОБЛЕМА: страница'
chk "Последняя проверка прошла успешно" "journalctl -u office-check: что не так сейчас?" bash -c 'systemctl cat office-check && ! systemctl is-failed office-check'
task 9 class u-2 "cron"
chk "Знак % в crontab экранирован" "Для cron это конец строки, перед ним нужна обратная черта" cronok
chk "Команда сработала: строка с датой в disk.log" "Ждите начала минуты, потом journalctl -u cron" has "$W/disk.log" '^20[0-9]{2}-[0-9]{2}-[0-9]{2} +[0-9]+%'
chk "Расписание раз в день, а не каждую минуту" "Первое поле - минута, второе - час" daily

task 11 home u-1 "Кто умеет reload"
chk "В reload.txt верные ответы для ssh и cron" "systemctl show -p CanReload" bash -c 'grep -qx "ssh yes" ~/labs/02/reload.txt && grep -qx "cron no" ~/labs/02/reload.txt'
task 12 home u-2 "Опечатки в юните"
chk "verify молчит про typo.service" "systemd-analyze verify ~/labs/02/typo.service" verified
task 13 star u-2 "Сообщить о сбое"
chk "При сбое запускается alert@" "Строка OnFailure= в разделе [Unit]" bash -c 'systemctl show -p OnFailure --value office-check | grep -q "^alert@"'
chk "Сообщение о сбое есть в журнале" "Остановите office-web и запустите office-check" bash -c 'sudo journalctl -t alert --no-pager -o cat | grep -q office-check'
