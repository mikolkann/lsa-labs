# Занятие 5. Загрузка, восстановление, обновления
need_sudo
OLDWGET=1.25.0-2ubuntu4                                             # версия wget из выпуска 26.04
jrn()    { sudo journalctl --no-pager -o cat "$@"; }
boots()  { sudo journalctl --no-pager -o export "$@" | sed -n 's/^_BOOT_ID=//p' | sort -u; }   # загрузки, где есть такие записи
menu()   { # меню видно, на экране ВМ есть сообщения загрузки, система с этими настройками загружалась
  local g; g=$(sudo cat /boot/grub/grub.cfg) || return
  grep -qE 'set timeout_style=menu' <<< "$g" && grep -qE 'set timeout=[1-9]' <<< "$g" && ! grep -qE 'set timeout=0' <<< "$g" || return
  grep -E '^\s*linux\s' <<< "$g" | grep -v recovery | head -n 1 | grep -oE 'console=\S+' | tail -n 1 | grep -qx 'console=tty1'
}
screen() { grep -oE 'console=\S+' /proc/cmdline | tail -n 1 | grep -qx 'console=tty1'; }
reset()  { # пароль сменили в той загрузке, где работал режим восстановления
  local a b; a=$(boots _COMM=passwd -g 'password changed for localadmin'); b=$(boots -t systemd -g '^Started (rescue|friendly-recovery)\.service')
  [ -n "$a" ] && [ -n "$b" ] && grep -qxF "$a" <<< "$b"
}
emerg()  { [ -n "$(boots -t systemd -g '^Started emergency\.service')" ]; }
# сетевую папку из занятия 12 root может не прочитать (Permission denied): к /etc/fstab это не относится.
# Другие ошибки сетевых строк - настоящие: например, нет папки, куда подключать
verified() { sudo findmnt --verify 2>&1 | awk 'FNR == NR { if ($3 ~ /^(nfs4?|cifs)$/) net[$2]; next } { seen = 1 } /^\// { t = $1 } /\[E\]/ && !((t in net) && /Permission denied/) { bad = 1 } /parse error at|[1-9][0-9]* parse error/ { bad = 1 } END { exit bad || !seen }' /etc/fstab -; }
repaired() { emerg && ! grep -q '^[^#].*/srv/old' /etc/fstab && verified && [ "$(systemctl is-system-running)" = running ]; }
aptlog() { zgrep -ahE "$1" /var/log/apt/history.log*; }
upgraded() { aptlog '^Commandline: .*\b(full-upgrade|dist-upgrade)\b' | grep -q .; }
healthy()  { upgraded && [ -z "$(systemctl --failed --no-legend --plain)" ]; }
policy() { # автообновления включены, без самовольной перезагрузки, ядро не трогают
  local c; c=$(apt-config dump) || return
  grep -qE '^APT::Periodic::Unattended-Upgrade "[1-9]' <<< "$c" && grep -qE '^APT::Periodic::Update-Package-Lists "[1-9]' <<< "$c" &&
    grep -qiE '^Unattended-Upgrade::Automatic-Reboot "(false|0|no)"' <<< "$c" && grep -qE '^Unattended-Upgrade::Package-Blacklist:: "\^?linux-' <<< "$c" &&
    systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer
}
rolled() { aptlog '^Downgrade: .*\bwget:' | grep -qF "$OLDWGET" && has "$W/hold.txt" '^wget$'; }
unheld() { [ -s "$W/hold.txt" ] && [ -z "$(apt-mark showhold)" ] && dpkg --compare-versions "$(dpkg-query -W -f '${Version}' wget)" gt "$OLDWGET"; }
kernels() { dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'linux-image-[0-9]*' | sed -n 's/^.i  *linux-image-//p' | sort -V; }
newest() { [ "$(uname -r)" = "$(kernels | tail -n 1)" ]; }
two()    { [ "$(kernels | wc -l)" -ge 2 ] && newest; }
oldboot() { # после нового ядра была загрузка в более старое, сейчас снова самое новое
  sudo journalctl _TRANSPORT=kernel --no-pager -o cat -g '^Linux version' | awk '{print $3}' |
    { prev=; while read -r v; do [ -n "$prev" ] && [ "$v" != "$prev" ] && [ "$(printf '%s\n%s\n' "$v" "$prev" | sort -V | head -n 1)" = "$v" ] && exit 0; prev=$v; done; exit 1; } &&
    newest && ! sudo grub-editenv list | grep -q '^next_entry=.'
}
window() { has "$W/upgrade.log" 'COMMAND_EXIT_CODE="0"' && has "$W/upgrade.log" 'full-upgrade|dist-upgrade' && [ -s "$W/before.txt" ] && [ -s "$W/after.txt" ] && ! cmp -s "$W/before.txt" "$W/after.txt"; }
alive()  { window && newest && [ -z "$(systemctl --failed --no-legend --plain)" ] && curl -fsS -m 5 -o /dev/null http://localhost:8080/ && [ "$(findmnt -rno TARGET -t ext4,xfs | grep -c '^/srv/')" -ge 4 ]; }
secur()  { sudo cat /var/log/unattended-upgrades/unattended-upgrades.log | grep -qE 'Packages that will be upgraded|No packages found that can be upgraded'; }
purged() { zgrep -hE ' (remove|purge) linux-image-[0-9]' /var/log/dpkg.log* | grep -q . && newest && [ "$(find /boot -name 'vmlinuz-*' | wc -l)" -eq "$(kernels | wc -l)" ]; }
panic()  { [ -s "/boot/initrd.img-$(kernels | tail -n 1)" ] && [ ! -e "$W/initrd.img" ] && sudo journalctl --no-pager -o cat -t sudo -g 'COMMAND=.*update-initramfs -[cu]' | grep -q . && newest; }

task 1 class u-1 "Меню GRUB"
chk "Меню появляется, сообщения загрузки идут на экран ВМ" "Свой файл в /etc/default/grub.d, потом sudo update-grub" menu
task 2 class u-1 "Увидеть меню"
chk "u-1 загрузилась с новыми настройками" "Перезагрузите u-1. Что показывает cat /proc/cmdline?" screen
task 3 class u-1 "Сброс пароля"
chk "Пароль localadmin сменили в режиме восстановления" "systemd.unit=rescue.target в конце строки linux, потом passwd" reset
task 4 class u-1 "Сервер не загрузился"
chk "Аварийный режим был, причина в /etc/fstab убрана" "Что говорит sudo findmnt --verify? Перезагрузили после правки?" repaired
task 5 class u-1 "Обновить сервер"
chk "Список обновлений сохранён в upgradable.txt" "Сначала apt update, потом apt list --upgradable" has "$W/upgradable.txt" 'Listing|upgradable'
chk "Обновление прошло, упавших служб нет" "Журнал: /var/log/apt/history.log. Службы: systemctl --failed" healthy
task 6 class u-1 "Автообновления"
chk "Включены, сами не перезагружают, ядро не трогают" "Что получилось в сумме: apt-config dump | grep Unattended" policy
task 7 class u-1 "Вернуть и заморозить версию"
chk "wget вернули к версии выпуска и заморозили" "apt list --all-versions wget, потом apt-mark hold; список - в hold.txt" rolled
chk "Заморозка снята, wget снова новый" "apt-mark showhold должен молчать" unheld
task 8 class u-1 "Ядра"
chk "Ядер не меньше двух, работает самое новое" "Новое ядро включается после перезагрузки: uname -r" two
task 9 class u-1 "Загрузиться в старое ядро"
chk "Старое ядро загружали один раз, сейчас снова новое" "Имя пункта в grub-reboot - точно как в grub.cfg" oldboot
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о пароле" "Симптом, как нашли, причина, как исправили: ~/labs/05/failures.md" has "$W/failures.md" 'rescue|passwd'
chk "В failures.md есть запись об аварийном режиме" "Какая строка в /etc/fstab мешала загрузке?" has "$W/failures.md" 'fstab'
chk "В failures.md есть запись о ядре или версии пакета" "Что вы вернули назад и как?" has "$W/failures.md" 'grub-reboot|hold|[Яя]дро'

for n in u-2 u-3; do
  task 11 home $n "Меню и автообновления"
  chk "Меню GRUB включено, $n с ним загружалась" "Те же два файла, что на u-1, потом update-grub и перезагрузка" eval 'menu && screen'
  chk "Автообновления настроены как на u-1" "Файл должен лежать в /etc/apt/apt.conf.d" policy
done
task 12 home u-2 "Окно обслуживания"
chk "Есть журнал обновления и списки пакетов до и после" "script пишет в журнал код возврата: нужен 0" window
chk "Новое ядро, службы и диски на месте" "systemctl --failed, findmnt -t ext4,xfs, curl localhost:8080" alive
task 13 home u-3 "Безопасность или всё"
chk "Обновления безопасности поставил unattended-upgrade" "Журнал: /var/log/unattended-upgrades/" secur
chk "Остальное поставлено, упавших служб нет" "Нужен full-upgrade" healthy
task 14 home u-2 "Сколько шла загрузка"
chk "boot.txt: время загрузки и цепочка ожидания" "systemd-analyze и systemd-analyze critical-chain" eval 'has "$W/boot.txt" "Startup finished" && has "$W/boot.txt" "@.*s"'
task 15 home u-3 "Убрать старое ядро"
chk "Лишнее ядро удалено, работает самое новое" "Сначала загрузитесь в новое ядро" purged
task 16 star u-1 "Kernel panic"
chk "initramfs собран заново, новое ядро загружается" "update-initramfs -c -k версия" panic
