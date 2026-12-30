# Занятие 7. Сеть сервера
need_sudo
OWN=/etc/netplan/60-office.yaml
jrn()    { sudo journalctl --no-pager -o cat "$@"; }
# команду запускали через sudo; COMMAND= нужен, чтобы не найти в журнале саму эту проверку
ran()    { local c=$1; shift; jrn -t sudo "$@" -g "COMMAND=[^ ]*$c" | grep -q .; }
note()   { has "$W/failures.md" "$1"; }
cards()  { local c; for c in "$@"; do [ -e "/sys/class/net/$c" ] || return 1; done; }
addr()   { ip -4 -o addr show dev "$1" | grep -qF " $2 "; }
own()    { sudo test -f "$OWN" && mode "$OWN" '600 root' && sudo netplan get "$1" | grep -qF "$2"; }
# с занятия 9 адрес u-3 приходит по DHCP: тот же, но в файле стоит dhcp4: true
ownip()  { own "$1.addresses" "$2" || { sudo test -f "$OWN" && mode "$OWN" '600 root' && sudo grep -qE '^[^#]*dhcp4: *(true|yes)' "$OWN" && [ "$(sudo netplan get "$1.dhcp4")" = true ]; }; }
opt()    { local c; for c in "$@"; do [ "$(sudo netplan get "$c.optional")" = true ] || return 1; done; }
plug()   { has "$W/link.txt" '^eth2 +DOWN .*NO-CARRIER' && has "$W/link.txt" 'Link detected: no' && grep -E '^eth2 +DOWN' "$W/link.txt" | grep -v NO-CARRIER | grep -qv ',UP'; }
masks()  { has "$W/mask.txt" '^10\.20\.0\.1 via .* dev eth1' && has "$W/mask.txt" '^10\.20\.0\.1 dev eth2 '; }
svc()    { local e; e=$(systemctl show office-stat -p ExecStart --value) && [ -n "$e" ] && [[ "$e" != *127.0.0.1* ]]; }
wrong()  { ran 'netplan try' && addr eth0 192.168.83.11/24 && sudo netplan get ethernets.eth0.addresses | grep -qF 192.168.83.11/24 && ! sudo grep -rqF 192.168.83.111 /etc/netplan --include='*.yaml'; }
dns()    { [ -e /var/lib/lsa-labs/07-7 ] && ! sudo grep -rqF 192.0.2.53 /etc/netplan --include='*.yaml' && timeout 6 getent hosts ubuntu.com; }
bond()   { local b=/sys/class/net/bond0/bonding; grep -q active-backup $b/mode && grep -qw eth2 $b/slaves && grep -qw eth3 $b/slaves && ! grep -q 'MII Status: down' /proc/net/bonding/bond0; }
fom()    { grep -q active /sys/class/net/bond0/bonding/fail_over_mac; }
failed() { has "$W/bond.txt" 'Currently Active Slave: eth3' && has "$W/bond.txt" 'MII Status: down'; }
after()  { local c='ip addr add 10\.20\.0\.222'; ran "$c" && no ran "$c" -b && ! ip -4 -o addr | grep -qF 10.20.0.222 && addr bond0 10.20.0.12/24; }

task 0 class u-1 "Новая карта"; chk "Карта eth2 стоит" "Stand-Net.ps1 -Add на Windows" cards eth2
task 0 class u-2 "Новые карты"; chk "Карты eth2 и eth3 стоят" "Stand-Net.ps1 -Add на Windows" cards eth2 eth3
task 0 class u-3 "Новая карта"; chk "Карта eth2 стоит" "Stand-Net.ps1 -Add на Windows" cards eth2
task 1 class u-1 "Карта и кабель"
chk "link.txt: карта без кабеля и карта, которую выключили" "ip -br link show eth2 и sudo ethtool eth2 в обоих случаях" plug
task 2 class u-3 "Маска и сосед"
chk "mask.txt: с неверной маской пакет уходил в eth1, с верной - в eth2" "ip route get 10.20.0.1 до и после" masks
chk "mask.txt: соседа 10.20.0.99 нет" "ping, потом ip neigh show dev eth2" has "$W/mask.txt" '^10\.20\.0\.99 .*(FAILED|INCOMPLETE)'
task 3 class u-2 "Порт слушает, а снаружи не открыть"
chk "Служба office-stat принимает запросы не только от самой u-2" "ss -tln: какой адрес перед :8090?" svc
task 4 class u-1 "Постоянный адрес"
chk "Адрес 10.20.0.1/24 на eth2, записан в 60-office.yaml, права 600" "sudo netplan get, ls -l /etc/netplan" eval 'addr eth2 10.20.0.1/24 && own ethernets.eth2.addresses 10.20.0.1/24'
chk "Загрузка не ждёт эту карту" "optional: true у eth2" opt ethernets.eth2
task 4 class u-3 "Постоянный адрес"
chk "Адрес 10.20.0.13/24 на eth2, записан в 60-office.yaml, права 600" "sudo netplan get, ls -l /etc/netplan" eval 'addr eth2 10.20.0.13/24 && ownip ethernets.eth2 10.20.0.13/24'
chk "Загрузка не ждёт эту карту" "optional: true у eth2" opt ethernets.eth2
chk "u-1 отвечает по офисной сети" "ping 10.20.0.1" ping -c 1 -W 2 10.20.0.1
task 5 class u-1 "Ошибка, которая откатится сама"
chk "netplan try запускали, а в файле снова верный адрес eth0" "try возвращает настройку, но не файл" wrong
task 6 class u-3 "Кто отвечает на вопрос об имени"
chk "dns.txt: u-2 знает /etc/hosts, но не DNS-сервер" "getent hosts u-2, dig +short @1.1.1.1 u-2" eval 'has "$W/dns.txt" "^192\.168\.83\.12 +u-2" && has "$W/dns.txt" "сервер не знает"'
task 7 class u-3 "DNS сломан, сеть жива"
chk "Имена снова находятся, лишней настройки в /etc/netplan нет" "resolvectl status eth1: чей это адрес?" dns
task 8 class u-2 "Два кабеля - одна сеть"
chk "bond0 из eth2 и eth3, режим active-backup, оба линка работают" "cat /proc/net/bonding/bond0" bond
chk "Адрес 10.20.0.12/24 на bond0, записан в 60-office.yaml, права 600" "sudo netplan get bonds" eval 'addr bond0 10.20.0.12/24 && own bonds.bond0.addresses 10.20.0.12/24'
chk "У каждой карты остаётся свой MAC" "fail-over-mac-policy; bond0 после правки надо создать заново" fom
chk "Загрузка не ждёт ни карты, ни bond0" "optional: true в трёх местах" opt ethernets.eth2 ethernets.eth3 bonds.bond0
chk "bond.txt: без кабеля eth2 работала eth3" "cat /proc/net/bonding/bond0, пока кабель выдернут" failed
task 8 class u-3 "Офисная сеть работает"
chk "Сайт офиса открывается по офисной сети" "curl http://10.20.0.12:8080/" curl -fsS -m 5 -o /dev/null http://10.20.0.12:8080/
task 9 class u-2 "Что пережило перезагрузку"
chk "После перезагрузки bond0 на месте, а временного адреса нет" "Адрес .222 добавляют командой ip, потом reboot" after
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о порте 8090" "Симптом, как нашли, причина, как исправили: ~/labs/07/failures.md" note 'office-stat|8090'
chk "В failures.md есть запись об ошибке в адресе" "Что вернул netplan try, а что нет?" note 'netplan try|50-cloud-init'
chk "В failures.md есть запись о DNS" "Какой адрес стоял вместо DNS-сервера?" note '192\.0\.2\.53|70-dns'

task 11 home u-3 "ip - до первого netplan apply"
chk "temp.txt: адрес .113 был и пропал" "ip -br addr show eth2 до и после netplan apply" awk '/^eth2/ { n++; a[n] = /10\.20\.0\.113\// } END { exit !(n >= 2 && a[1] && !a[n]) }' "$W/temp.txt"
task 12 home u-2 "Страховка таймером"
chk "rollback.txt: адрес .112 стоял, потом таймер вернул .12" "systemd-run --on-active=60 --unit=net-rollback" awk '/^bond0/ { n++; b[n] = /10\.20\.0\.112\//; g[n] = /10\.20\.0\.12\// } END { exit !(n >= 2 && b[1] && g[n] && !b[n]) }' "$W/rollback.txt"
chk "Таймер отработал, в файле снова 10.20.0.12" "journalctl -u net-rollback" eval 'jrn -u net-rollback -g "^Started " | grep -q . && own bonds.bond0.addresses 10.20.0.12/24 && ! sudo grep -qF 10.20.0.112 "$OWN"'
task 13 star u-3 "VLAN"
chk "vlan.txt: в кадре видна метка vlan 10" "sudo tcpdump -e -n -i eth2 vlan" has "$W/vlan.txt" 'vlan 10,.*10\.20\.10\.'
task 14 star u-3 "Мост"
chk "bridge.txt: два порта моста пересылают кадры" "bridge link show master br-lab" eval '[ "$(grep -c "master br-lab state forwarding" "$W/bridge.txt")" -ge 2 ]'
