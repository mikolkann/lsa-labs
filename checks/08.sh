# Занятие 8. Сервер как шлюз
need_sudo
OWN=/etc/netplan/60-office.yaml
MARK=/var/lib/lsa-labs
note()   { has "$W/failures.md" "$1"; }
# первая строка файла $1, где есть $2, раньше первой строки, где есть $3
order()  { [ -s "$1" ] && awk -v a="$2" -v b="$3" '$0 ~ a && !x { x = NR } $0 ~ b && !y { y = NR } END { exit !(x && y && x < y) }' "$1"; }
fwd()    { [ "$(sysctl -n net.ipv4.ip_forward)" = 1 ] && [ "$(sudo systemd-analyze cat-config sysctl.d | grep -E '^ *net[./]ipv4[./]ip_forward *=' | tail -n 1 | tr -d ' ' | cut -d= -f2)" = 1 ]; }
rule()   { sudo nft list table ip office | grep -qE "$1"; }        # работает сейчас
saved()  { sudo grep -qE "^[^#]*$1" /etc/nftables.conf; }          # записано в файл
MASQ='10\.20\.0\.0/24 oifname "?eth1"? masquerade'
DNAT='tcp dport 8080 dnat to 10\.20\.0\.12'
stop()   { systemctl cat nftables | awk -F= '/^ExecStop=/ { s = $2 } END { exit !(s !~ /flush ruleset/) }' && no saved 'flush ruleset'; }
gate()   { sudo test -f "$OWN" && mode "$OWN" '600 root' && sudo netplan get "$1" | grep -qE 'via: "?10\.20\.0\.1"?$'; }
# с занятия 9 маршрут u-3 приходит по DHCP вместе с адресом
dgate()  { sudo test -f "$OWN" && mode "$OWN" '600 root' && [ "$(sudo netplan get "$1.dhcp4")" = true ] && ip route show default dev "${1##*.}" | grep -q 'via 10\.20\.0\.1 proto dhcp'; }
via()    { ip route get 1.1.1.1 | grep -q "via 10.20.0.1 dev $1 "; }
site()   { curl -fsS -m 6 --retry 2 -o /dev/null "$1"; }
rebooted() { local up; has "$W/reboot.txt" 'ip_forward = 1' && has "$W/reboot.txt" "$MASQ" && has "$W/reboot.txt" "$DNAT" && up=$(date -d "$(head -n 1 "$W/reboot.txt")" +%s) && [ "$up" -gt "$(stat -c %Y /etc/sysctl.d/90-gateway.conf)" ]; }
fixed()  { [ -e "$MARK/08-9" ] && fwd && rule "$DNAT" && saved "$DNAT"; }

task 1 class u-3 "Сеть за соседом"
chk "route.txt: без маршрута пакет уходил в eth1, с маршрутом - через 10.20.0.12" "ip route get 10.99.0.1 до и после" order "$W/route.txt" '^10\.99\.0\.1 via .* dev eth1' '^10\.99\.0\.1 via 10\.20\.0\.12 dev eth2'
task 2 class u-1 "Сервер пересылает чужие пакеты"
chk "forward.txt: пакет вышел в eth1 с адресом офиса" "tcpdump на u-1, пока на u-3 идёт ping 1.1.1.1. NAT ещё нет" has "$W/forward.txt" 'eth1 +Out IP 10\.20\.0\.13 > 1\.1\.1\.1'
task 3 class u-1 "NAT"
chk "nat.txt: наружу пакет вышел уже с адресом самой u-1, и ответ вернулся" "tcpdump на u-1 после включения NAT" eval 'has "$W/nat.txt" "eth2 +In +IP 10\.20\.0\.13 > 1\.1\.1\.1" && has "$W/nat.txt" "eth1 +Out +IP [0-9.]+ > 1\.1\.1\.1" && ! has "$W/nat.txt" "eth1 +Out +IP 10\.20\." && has "$W/nat.txt" "eth2 +Out +IP 1\.1\.1\.1 > 10\.20\.0\.13"'
chk "Правило masquerade для 10.20.0.0/24 работает" "sudo nft list table ip office" rule "$MASQ"
task 4 class u-1 "Настройка, которая останется"
chk "Пересылка включена и записана в /etc/sysctl.d" "Какой файл побеждает: sudo systemd-analyze cat-config sysctl.d | grep ip_forward" fwd
chk "NAT записан в /etc/nftables.conf, служба nftables включена" "systemctl is-enabled nftables" eval 'saved "$MASQ" && systemctl -q is-enabled nftables && systemctl -q is-active nftables'
chk "Служба не стирает чужие правила" "flush ruleset не должно быть ни в файле, ни в ExecStop: systemctl cat nftables" stop
task 4 class u-2 "Маршрут через шлюз"
chk "Маршрут через 10.20.0.1 записан в 60-office.yaml и работает" "ip route get 1.1.1.1, sudo netplan get bonds" eval 'gate bonds.bond0 && via bond0'
chk "Сайты открываются через шлюз" "ping 10.20.0.1, потом ping 1.1.1.1, потом curl" eval 'via bond0 && site https://example.org'
task 4 class u-3 "Маршрут через шлюз"
chk "Маршрут через 10.20.0.1 записан в 60-office.yaml и работает" "ip route get 1.1.1.1, sudo netplan get ethernets" eval '{ gate ethernets.eth2 || dgate ethernets.eth2; } && via eth2'
chk "Сайты открываются через шлюз" "ping 10.20.0.1, потом ping 1.1.1.1, потом curl" eval 'via eth2 && site https://example.org'
task 5 class u-1 "Проброс порта"
chk "Порт 8080 проброшен на 10.20.0.12, правило есть и в файле" "цепочка prerouting в /etc/nftables.conf" eval 'rule "$DNAT" && saved "$DNAT"'
chk "Ответ возвращается через шлюз" "masquerade для проброшенных соединений" eval 'rule "ct status dnat masquerade" && saved "ct status dnat masquerade"'
task 5 class u-2 "Куда ушёл ответ"
chk "reply.txt: запрос пришёл в bond0, а ответ ушёл в eth0" "tcpdump на u-2, пока страница не открывается" eval 'has "$W/reply.txt" "bond0 +In +IP 192\.168\.83\.13?\.[0-9]+ > 10\.20\.0\.12\.8080" && has "$W/reply.txt" "eth0 +Out +IP 10\.20\.0\.12\.8080 > 192\.168\.83\.13?\."'
task 5 class u-3 "Проброс порта"
chk "Сайт офиса открывается по адресу шлюза" "curl http://192.168.83.11:8080/" site http://192.168.83.11:8080/
task 6 class u-1 "Шлюз перезагрузили"
chk "reboot.txt: после перезагрузки пересылка, NAT и проброс на месте" "uptime -s, sysctl и nft list table ip office сразу после входа" rebooted
task 7 class u-2 "Открыт, закрыт, молчит"
chk "Лишнего правила на порту 8082 больше нет" "sudo nft list ruleset" eval '[ -e "$MARK/08-7" ] && ! sudo nft list ruleset | grep -q "dport 8082"'
task 7 class u-3 "Открыт, закрыт, молчит"
chk "ports.txt: три порта, три разных ответа" "nc -zv -w 3 на 8080, 8081 и 8082" eval 'has "$W/ports.txt" " 8080 port .*succeeded" && has "$W/ports.txt" "port 8081 .*refused" && has "$W/ports.txt" "port 8082 .*timed out"'
task 8 class u-1 "Звёздочки - ещё не потери"
chk "Шлюз снова отвечает на mtr" "break.sh 8 off" eval '[ -e "$MARK/08-8" ] && ! sudo nft list table ip lab08'
task 8 class u-3 "Звёздочки - ещё не потери"
chk "mtr.txt: первый шаг молчит, а до 1.1.1.1 пакеты доходят" "mtr -rn после break.sh 8" eval 'has "$W/mtr.txt" "1\.\|-- \?\?\? +100" && awk "\$2 == \"1.1.1.1\" && \$3 + 0 < 100 { f = 1 } END { exit !f }" "$W/mtr.txt"'
task 9 class u-1 "Авария на шлюзе"
chk "Обе поломки найдены и исправлены, исправления переживут перезагрузку" "tcpdump: дошёл ли пакет до u-1 и вышел ли из неё?" fixed
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о пробросе и пути ответа" "Симптом, как нашли, причина, как исправили: ~/labs/08/failures.md" note 'reply|eth0|masquerade'
chk "В failures.md есть запись о пересылке" "Какой файл её выключил?" note 'ip_forward|99-security'
chk "В failures.md есть запись о неверном адресе" "Какой адрес стоял в пробросе?" note '10\.20\.0\.21'

task 11 home u-3 "Шлюз выключен"
chk "nogw.txt: путь через шлюз, потом в обход, потом снова через шлюз" "ip route get 1.1.1.1 в трёх случаях" awk '/^1\.1\.1\.1 via/ { n++; g[n] = /via 10\.20\.0\.1 / } END { exit !(n >= 3 && g[1] && !g[2] && g[n]) }' "$W/nogw.txt"
chk "Маршрут снова идёт через u-1" "sudo netplan apply вернёт маршрут из файла" via eth2
task 12 home u-1 "Проброс для одного"
chk "stat.txt: порт 8090 был открыт только для ПК" "ip saddr перед tcp dport 8090" has "$W/stat.txt" 'ip saddr 192\.168\.83\.1 tcp dport 8090 dnat to 10\.20\.0\.12'
chk "Временный проброс убран, постоянный работает" "Уберите строку из файла и сделайте reload" eval '! rule "dport 8090" && ! saved "dport 8090" && rule "$DNAT"'
task 13 star u-3 "MTU"
chk "mtu.txt: 1172 байта проходят, 1173 - нет" "ping -M do -s" eval 'has "$W/mtu.txt" "^1172 .*проходит" && has "$W/mtu.txt" "^1173 .*нет ответа"'
chk "mtu.txt: после исправления большой файл скачался целиком" "nft list в rtr, потом curl" has "$W/mtu.txt" '^big: 200000'
