# Занятие 1. Сервер и SSH
[ "$NODE" = u-3 ] || need_sudo
key="$HOME/.ssh/id_ed25519"
bykey()   { [ "$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o IdentitiesOnly=yes -i "$key" "localadmin@$1" hostname)" = "$1" ]; }
alias_ok() { ssh -G "$1" | grep -qx "hostname $2" && [ "$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$1" hostname)" = "$2" ]; }
same()    { # разница пустая И rsync сработал: при ошибке связи вывод тоже пустой
  local d; [ -s "$W/site/news.html" ] || return
  d=$(rsync -rcn --delete --out-format=%n -e "ssh -o BatchMode=yes -o ConnectTimeout=5 -i $key" "$W/site/" localadmin@u-2:site/) && [ -z "$d" ]
}
duty_rule() { sudo cat /etc/sudoers.d/duty | grep -v '^#' | grep -q 'systemctl restart cron'; }
narrow()  { sudo test -s /etc/sudoers.d/duty && ! sudo grep -v '^#' /etc/sudoers.d/duty | grep -qE '\*|NOPASSWD|\) *(NOPASSWD: *)?ALL|ALL *$'; }
eff()     { sudo sshd -T | grep -qix "$1"; }
applied() { # служба перечитала настройки после последней правки файла
  local f; f=$(stat -c %Y /etc/ssh/sshd_config.d/10-lsa.conf) || return
  sudo journalctl -u ssh -b -o short-unix --no-pager | grep -E 'Reloaded|Started' | awk -v f="$f" '$1+0 >= f {ok=1} END {exit !ok}'
}

task 2 class u-3 "Первый вход"
chk "Ключ сервера u-1 записан в known_hosts" "Войдите на u-1 с u-3 и ответьте yes, сверив отпечаток" ssh-keygen -F u-1
task 3 class u-3 "Вход по ключу"
chk "Пара ключей ed25519 создана" "Чем создают ключи: man ssh-keygen" test -s "$key.pub"
chk "Вход на u-1 без пароля" "Открытый ключ должен лежать на u-1: ssh-copy-id" bykey u-1
chk "Вход на u-2 без пароля" "Открытый ключ должен лежать на u-2: ssh-copy-id" bykey u-2
task 4 class u-3 "Короткие имена"
chk "gw ведёт на u-1" "Посмотрите, что получилось: ssh -G gw" alias_ok gw u-1
chk "srv ведёт на u-2" "Посмотрите, что получилось: ssh -G srv" alias_ok srv u-2
task 5 class u-3 "Копирование rsync"
chk "Каталог site на u-2 такой же, как на u-3" "Сравните: rsync с --delete --dry-run покажет разницу" same
task 6 class u-2 "Дежурный"
chk "Пользователь duty есть, оболочка bash" "getent passwd duty" bash -c 'getent passwd duty | grep -q "/bin/bash$"'
chk "duty не входит в группу sudo" "Полные права ему нужны были только для опыта" bash -c 'id duty && ! id -nG duty | grep -qw sudo'
task 7 class u-2 "Точечное правило sudo"
chk "Правило в /etc/sudoers.d/duty разрешает restart cron" "Проверьте имя файла и команду" duty_rule
chk "Лишнего не разрешено: ни ALL, ни звёздочек" "Нужны только две точные команды" narrow
chk "Права файла 0440, владелец root" "sudo ls -l /etc/sudoers.d/" mode /etc/sudoers.d/duty "440 root"
chk "Все файлы sudoers без ошибок" "sudo visudo -c покажет файл и строку" sudo visudo -c
task 8 class u-1 "Настройка sshd"
chk "Вход root закрыт" "Что действует на самом деле: sudo sshd -T" eff "permitrootlogin no"
chk "ClientAliveInterval 60" "Побеждает первое значение по порядку файлов" eff "clientaliveinterval 60"
chk "Служба перечитала настройки" "После правки нужен reload" applied
task 9 class u-1 "Сломанный sshd"
chk "Поломка была: ошибка настроек есть в журнале" "Сначала сломайте: шаги 9.1 и 9.2" bash -c 'sudo journalctl -u ssh --no-pager | grep -q "Bad configuration option"'
chk "Настройки sshd без ошибок" "sudo sshd -t назовёт файл и строку" sudo sshd -t
chk "Служба ssh работает" "systemctl status ssh" systemctl is-active ssh
task 9 class u-3 "Запись о поломке"
chk "В failures.md есть запись о sshd" "Симптом, как нашли, причина, как исправили: ~/labs/01/failures.md" has "$W/failures.md" 'typo|PermiRoot|sshd'

task 11 home u-2 "sudoedit"
chk "В /etc/motd есть имя сервера u-2" "Правьте через sudoedit" has /etc/motd 'u-2'
task 12 home u-3 "Копия настроек через scp"
chk "Файл 10-lsa.conf лежит в ~/labs/01/backup" "scp берёт файл с сервера так же, как кладёт" has "$W/backup/10-lsa.conf" 'PermitRootLogin'
task 13 home u-1 "Ключ перестал работать"
chk "В журнале есть отказ из-за прав" "Сначала сломайте: шаг 13.1" bash -c 'sudo journalctl -u "ssh*" --no-pager | grep -q "bad ownership or modes"'
chk "Права на ~/.ssh снова 700" "sshd не верит каталогу, в который пишут все" mode "$HOME/.ssh" "700 localadmin"
task 13 home u-3 "Запись о поломке"
chk "В failures.md есть запись о правах" "Что написал sshd в журнал?" has "$W/failures.md" '777|700|(^|[^с])[Пп]рав|modes'
task 14 home u-2 "tmux"
chk "Программа доработала до конца без вас" "В tmux.log должно быть 60 строк" bash -c '[ "$(wc -l < ~/labs/01/tmux.log)" -ge 60 ]'
task 16 star u-3 "Ключ с паролем"
chk "Ключ id_pass закрыт паролем" "Пароль спрашивает ssh-keygen при создании ключа" bash -c '[ -s ~/.ssh/id_pass ] && ! ssh-keygen -y -P "" -f ~/.ssh/id_pass'
