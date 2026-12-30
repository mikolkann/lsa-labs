# Занятие 10. Безопасность
need_sudo
MARK=/var/lib/lsa-labs
KEYS=/etc/ssh/sshd_config.d/20-keys.conf
SITE=http://localhost:8080
FW=$(sudo ufw status verbose 2>/dev/null)
note()   { has "$W/failures.md" "$1"; }
fw()     { grep -qE "$1" <<< "$FW"; }
on()     { fw '^Status: active' && fw '^Default: deny \(incoming\)' && systemctl -q is-enabled ufw; }
APP='( \([^#]*\))?'                                                    # ufw allow OpenSSH: "22/tcp (OpenSSH)"
# порт $1 открыт адресам $2; второй вариант - открыт на карте $3. Правило без proto tcp тоже годится
to()     { local p=$1; [[ $p != */tcp ]] || p="${p%/tcp}(/tcp)?"; fw "^$p$APP +(ALLOW|LIMIT) IN +$2( |\$)" || { [ -n "${3:-}" ] && fw "^$p on $3 +(ALLOW|LIMIT) IN +Anywhere"; }; }
# порт $1 открыт на всех картах ещё кому-то, кроме адресов $2
extra()  { grep -E "^$1(/tcp|/udp)?$APP +(ALLOW|LIMIT) IN " <<< "$FW" | grep -qvE " IN +($2)( |\$)"; }
VPN='10\.13\.0\.(0/(2[4-9]|3[0-2])|2(/32)?)'                             # туннель WireGuard, с занятия 13
ssh_ok() { on && to 22/tcp '192\.168\.83\.0/24' eth0 && ! extra 22 "192\.168\.83\.[0-9/]+|$VPN"; }
zbx_ok() { on && to 10050/tcp '192\.168\.83\.14' && ! extra 10050 '192\.168\.83\.14'; }
eff()    { sudo sshd -T | grep -qix "$1"; }
# спрашиваем сам sshd, какие способы входа он предлагает: так видно, перечитал ли он настройки
bykeys() { sudo sshd -t && eff 'passwordauthentication no' && eff 'permitrootlogin no' && ssh -o BatchMode=yes -o ConnectTimeout=5 -o PreferredAuthentications=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null localadmin@127.0.0.1 2>&1 | grep -qE 'denied \(publickey(,gssapi[a-z-]*)*\)\.'; }
member() { id -nG "$1" | grep -qw sshusers; }
duty()   { [ "$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -i ~/.ssh/duty_ed25519 duty@u-2 hostname)" = u-2 ]; }
jail()   { sudo fail2ban-client "$@"; }
banned() { jail status sshd | grep 'Banned IP list' | grep -qw -- "$1"; }
web()    { [ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$SITE$1")" = "$2" ]; }
locked() { sudo cat "/proc/$(systemctl show -p MainPID --value office-web)/attr/current" | grep -qE '^office-web.*\(enforce\)' && ! sudo grep -qE '^[^#]*flags=.*complain' /etc/apparmor.d/office-web && systemctl cat office-web | grep -q '^AppArmorProfile=office-web'; }
# в файле $1 строка с $2 раньше строки с $3
order()  { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }

task 1 class u-2 "Что открыто"
chk "open.txt: список служб, среди них забытая на 8090" "sudo ss -tulpn, пока office-stat работает" has "$W/open.txt" '0\.0\.0\.0:8090 .*python3'
task 1 class u-3 "Что открыто"
chk "scan.txt: полный список портов u-1, u-2 и u-3" "nmap без -p- смотрит не все порты" eval 'has "$W/scan.txt" "^8090/tcp +open" && [ "$(grep -c "^10050/tcp *open" "$W/scan.txt")" -ge 3 ]'
task 2 class u-2 "Матрица доступа"
chk "Ненужная служба office-stat остановлена" "Лишнее сначала выключают, потом закрывают" eval 'has "$W/open.txt" ":8090 " && no systemctl -q is-active office-stat'
task 2 class u-3 "Матрица доступа"
chk "matrix.txt: четыре адреса и порты, которые должны быть открыты" "Строка: адрес, потом порты через пробел" eval 'has "$W/matrix.txt" "^192\.168\.83\.11 22( 80 443)? 8080 *$" && has "$W/matrix.txt" "^192\.168\.83\.12 22( 445)? *$" && has "$W/matrix.txt" "^10\.20\.0\.1 53( 80 443)? *$" && has "$W/matrix.txt" "^10\.20\.0\.12( 445)?( 2049)? 8080 *$"'
task 3 class u-3 "Запереть себя и выбраться"
chk "Таймер сам выключил файрвол" "systemd-run --unit=ufw-rollback, журнал: journalctl -u ufw-rollback" eval 'sudo journalctl -u ufw-rollback --no-pager -o cat | grep -q "Firewall stopped"'
chk "ufw включён, вход по SSH только из 192.168.83.0/24" "sudo ufw status verbose" ssh_ok
chk "Zabbix по-прежнему видит u-3" "Порт 10050, адрес 192.168.83.14" zbx_ok
task 4 class u-2 "Файрвол на u-2"
chk "ufw включён, вход по SSH только из 192.168.83.0/24" "sudo ufw status verbose" ssh_ok
chk "Сайт открыт офису и только ему" "Порт 8080, сеть 10.20.0.0/24" eval 'on && to 8080/tcp "10\.20\.0\.0/24" bond0 && ! extra 8080 "10\.20\.0\.[0-9/]+|$VPN"'
chk "blocked.txt: файрвол не пускал Zabbix, теперь пускает" "sudo journalctl -k -g 'UFW BLOCK'" eval 'has "$W/blocked.txt" "SRC=192\.168\.83\.14 .*DPT=10050" && zbx_ok'
task 4 class u-3 "Файрвол на u-2"
chk "after.txt: сайт u-2 открыт в офисной сети и закрыт в служебной" "nmap по двум адресам u-2" eval 'has "$W/after.txt" "^8080/tcp +open" && has "$W/after.txt" "^8080/tcp +filtered" && has "$W/after.txt" "^22/tcp +filtered"'
task 5 class u-1 "Файрвол на шлюзе"
chk "ufw включён, вход по SSH только из 192.168.83.0/24" "sudo ufw status verbose" ssh_ok
chk "DNS открыт офису и Zabbix, но не всем" "Порт 53: карта eth2 и адрес 192.168.83.14" eval 'on && { fw "^53 on eth2 +ALLOW IN" || to 53 "10\.20\.0\.0/24"; } && { to 53/tcp "192\.168\.83\.14" || to 53 "192\.168\.83\.14"; } && ! extra 53 "192\.168\.83\.14|10\.20\.0\.0/24|$VPN" && ! fw "^53(/tcp|/udp)? on eth[01] +ALLOW IN +Anywhere"'
chk "Zabbix по-прежнему видит u-1" "Порт 10050, адрес 192.168.83.14" zbx_ok
chk "Чужие пакеты пересылаются только в двух случаях" "ufw route: из офиса в интернет и к сайту на 10.20.0.12" eval 'on && fw "^Anywhere on eth1 +ALLOW FWD +(Anywhere|10\.20\.0\.0/24) on eth2" && fw "^10\.20\.0\.12 8080/tcp( on eth2)? +ALLOW FWD +Anywhere on eth0" && ! fw "allow \(routed\)"'
chk "NAT цел" "sudo nft list table ip office" eval 'on && sudo nft list table ip office | grep -q "dnat to 10\.20\.0\.12" && sudo nft list table ip office | grep -q "oifname \"eth1\" masquerade"'
task 5 class u-3 "Файрвол на шлюзе"
chk "gw.txt: ping проходил, а сайт нет, потом сайт открылся" "ping и curl до правил ufw route и после" eval 'has "$W/gw.txt" " 0% packet loss" && order "$W/gw.txt" "curl: \(28\)" "^HTTP/[0-9.]+ 200"'
task 6 class u-1 "Вход только по ключам"; chk "sshd не принимает пароли и root" "sudo sshd -T, потом reload. Чей файл прочитан первым?" bykeys
task 6 class u-2 "Вход только по ключам"
chk "sshd не принимает пароли и root" "sudo sshd -T, потом reload. Чей файл прочитан первым?" bykeys
chk "Входят только члены группы sshusers: localadmin и duty" "AllowGroups и id duty" eval 'eff "allowgroups sshusers" && member localadmin && member duty'
task 6 class u-3 "Вход только по ключам"
chk "sshd не принимает пароли и root" "sudo sshd -T, потом reload. Чей файл прочитан первым?" bykeys
chk "Дежурный входит на u-2 по своему ключу" "ssh -i ~/.ssh/duty_ed25519 duty@u-2" duty
task 7 class u-1 "Fail2Ban"
chk "Защита sshd работает, 3 попытки" "sudo fail2ban-client status sshd, свои настройки - /etc/fail2ban/jail.local" eval 'systemctl -q is-enabled fail2ban && [ "$(jail get sshd maxretry)" = 3 ]'
chk "Ваш ПК в списке исключений" "ignoreip, адрес 192.168.83.1" eval 'jail get sshd ignoreip | grep -qE " 192\.168\.83\.(1|0/24)$"'
chk "u-2 была заблокирована, сейчас нет" "sudo grep Ban /var/log/fail2ban.log, снять: unbanip" eval 'sudo zcat -f /var/log/fail2ban.log* | grep -qE "\[sshd\] Ban 192\.168\.83\.12$" && ! banned 192.168.83.12'
task 7 class u-2 "Fail2Ban"
chk "who.txt: за пробросом все посетители - 10.20.0.1" "последние строки /var/log/office/web.log" has "$W/who.txt" ' 10\.20\.0\.1 .*"GET '
task 8 class u-2 "AppArmor"
chk "aa.txt: чего просила служба, пока профиль только записывал" "Режим complain, в журнале ядра ALLOWED" eval 'has "$W/aa.txt" "/etc/mime\.types" && has "$W/aa.txt" "/srv/backup/office\.tar\.gz"'
chk "office-web работает под профилем, режим enforce" "sudo aa-status, AppArmorProfile= в drop-in" locked
chk "Сайт открывается, копия офиса - нет, хотя ссылка на неё есть" "Что служба читает по ссылке /srv/office/copy.tar.gz?" eval 'locked && [ -L /srv/office/copy.tar.gz ] && web / 200 && web /copy.tar.gz 404'
task 9 class u-2 "Утро после коллеги"
chk "Сайт снова открывается с ПК" "sudo ufw status numbered: какое правило сработает первым?" eval '[ -e "$MARK/10-9" ] && on && ! fw "(DENY|REJECT) IN +10\.20\.0\.1( |\$)" && to 8080/tcp "10\.20\.0\.0/24" bond0'
chk "Документы открываются, профиль по-прежнему enforce" "sudo journalctl -k -g DENIED" eval '[ -e "$MARK/10-9" ] && locked && web /docs/price.html 200 && web /copy.tar.gz 404'
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о шлюзе" "Симптом, как нашли, причина, как исправили: ~/labs/10/failures.md" note 'ufw route|FWD|[Пп]ересыл|routed'
chk "В failures.md есть запись о блокировке 10.20.0.1" "Кто приходит на u-2 с этого адреса?" note '10\.20\.0\.1\.?([^0-9.]|$)'
chk "В failures.md есть запись о документах" "Кто не дал службе прочитать файл?" note '[Aa]pp[Aa]rmor|DENIED|[Пп]рофил'

task 11 home u-2 "Порядок правил"
chk "order.txt: запрет в конце списка, потом первым" "ufw status numbered до и после insert 1" eval 'order "$W/order.txt" "^\[ *[2-9]\] .*DENY IN +10\.20\.0\.13" "^\[ *1\] .*DENY IN +10\.20\.0\.13"'
chk "Учебный запрет убран" "sudo ufw delete" eval 'has "$W/order.txt" DENY && on && ! fw "DENY IN +10\.20\.0\.13"'
task 12 home u-1 "Заблокировали сами себя"
chk "selfban.txt: u-3 была в списке, потом список пуст" "fail2ban-client status sshd до и после unbanip" eval 'order "$W/selfban.txt" "Banned IP list:.*192\.168\.83\.13" "Banned IP list:[[:space:]]*$" && ! banned 192.168.83.13'
task 13 home u-2 "sudo без звёздочек"
chk "wild.txt: звёздочку в аргументах sudo не принял" "sudo visudo -c -f ФАЙЛ" has "$W/wild.txt" 'wildcards are not allowed'
chk "duty читает web.log и перезапускает office-web, больше ничего" "Точные команды в /etc/sudoers.d/duty-web, права 0440" eval 'mode /etc/sudoers.d/duty-web "440 root" && sudo visudo -c && sudo grep -q "/usr/bin/cat /var/log/office/web\.log" /etc/sudoers.d/duty-web && sudo grep -q "systemctl restart office-web" /etc/sudoers.d/duty-web && ! sudo grep -v "^#" /etc/sudoers.d/duty-web | grep -qE "\*|ALL *$"'
task 14 home u-3 "Сверка с матрицей"
chk "result.txt: скрипт нашёл лишний порт, потом всё совпало" "~/labs/10/scan.sh, временное правило для 8090 на u-2" eval 'bash -n "$W/scan.sh" && has "$W/result.txt" "^РАСХОЖДЕНИЕ 192\.168\.83\.12.*8090" && [ "$(tail -n 4 "$W/result.txt" | grep -c "^совпало ")" -eq 4 ]'
