# Занятие 9. DNS и DHCP
need_sudo
OWN=/etc/netplan/60-office.yaml
OPT=/etc/bind/named.conf.options
KEA=/etc/kea/kea-dhcp4.conf
MARK=/var/lib/lsa-labs
MAC=00:15:5d:53:20:0d
note()   { has "$W/failures.md" "$1"; }
ask()    { dig +time=3 +tries=1 "$@"; }
code()   { local c=$1; shift; ask "$@" | grep -q "status: $c,"; }          # код ответа
short()  { local a=$1; shift; ask +short "$@" | grep -qx -- "$a"; }         # такая строка есть в ответе
zone()   { ask @10.20.0.1 "$1" "${2:-A}"; }
kea()    { sudo grep -vE '^[[:space:]]*(//|#)' "$KEA" | tr -d '[:space:]' | tr 'A-Z' 'a-z' | grep -qE "$1"; }
up()     { systemctl -q is-active "$1" && systemctl -q is-enabled "$1"; }
# named слушает офис и eth0 и не слушает eth1, дверь в сеть за пределами офиса
listen() { local a; a=$(sudo ss -Hlntp 'sport = :53' | grep '"named"' | awk '{print $4}'); grep -qx '10.20.0.1:53' <<< "$a" && grep -qx '192.168.83.11:53' <<< "$a" && ! grep -qF "$(ip -4 -o addr show dev eth1 | awk '{sub("/.*", "", $4); print $4; exit}'):53" <<< "$a"; }
# Kea слушает eth2 и только её: адреса чужим сетям не раздаём
only()   { local s; up kea-dhcp4-server && s=$(sudo ss -H0lp | grep '"kea-dhcp4"') && grep -q ':eth2 ' <<< "$s" && ! grep -qE ':(eth0|eth1) ' <<< "$s" && ! kea '"interfaces":\[[^]]*("eth[01]|"\*)'; }
resv()   { kea "\"hw-address\":\"$MAC\"" && kea '"ip-address":"10\.20\.0\.13"'; }
# клиента узнаём только по MAC: при загрузке u-3 просит адрес дважды и называет себя по-разному
bymac()  { kea '"match-client-id":false'; }
lease()  { sudo sh -c 'cat /var/lib/kea/kea-leases4.csv*' | awk -F, -v m="$MAC" '$1 == "10.20.0.13" && $2 == m && $4 > 0 { f = 1 } END { exit !f }'; }
dora()   { awk '/DHCPDISCOVER/ && !d { d = NR } /DHCPOFFER/ && d && !o { o = NR } /DHCPREQUEST/ && o && !r { r = NR } /DHCPACK/ && r { ok = 1 } END { exit !ok }' "$1"; }
client() { sudo test -f "$OWN" && mode "$OWN" '600 root' && resolvectl dns "$1" | grep -qw '10.20.0.1' && resolvectl domain "$1" | grep -qE '~\.( |$)'; }
name()   { timeout 10 getent ahostsv4 "$1" | grep -q "^$2 "; }
dhcp()   { [ "$(sudo netplan get ethernets.eth2.dhcp4)" = true ] && ip -4 -o addr show dev eth2 | grep -q ' 10\.20\.0\.' && ip route show default dev eth2 | grep -q 'via 10.20.0.1 proto dhcp'; }
fixed()  { [ -e "$MARK/09-9" ] && up named && sudo named-checkconf && short 10.20.0.12 @10.20.0.1 www.office.internal; }
# номер зоны на сервере больше того, что был в первом ответе из wiki.txt
serial() { local old new; old=$(awk '/SOA/ { print $7; exit }' "$W/wiki.txt") && new=$(ask +short @10.20.0.1 office.internal SOA | cut -d' ' -f3) && [ -n "$old" ] && [ -n "$new" ] && [ "$new" -gt "$old" ]; }
# первая запись файла $1 подходит под $2, а последняя - под $3
change() { [ -s "$1" ] && grep -E "$2|$3" "$1" | awk -v a="$2" -v b="$3" 'NR == 1 && $0 ~ a { x = 1 } { y = ($0 ~ b) } END { exit !(x && y) }'; }

task 1 class u-3 "Кто ответил на вопрос"
chk "dig.txt: полный ответ dig и отказ NXDOMAIN" "dig example.org и dig nosuch.ubuntu.com" eval 'has "$W/dig.txt" "status: NOERROR" && has "$W/dig.txt" "^;; SERVER: 127\.0\.0\.53" && has "$W/dig.txt" "status: NXDOMAIN"'
task 2 class u-1 "Кому отвечает u-1"
chk "named слушает офис и eth0, но не eth1" "listen-on в $OPT, sudo ss -lntp | grep named" listen
chk "Офису u-1 находит любые имена" "dig @10.20.0.1 example.org" code NOERROR @10.20.0.1 example.org
chk "Чужим - отказ REFUSED" "allow-query и allow-recursion" eval 'code NOERROR @10.20.0.1 example.org && code REFUSED -b 192.168.83.11 @192.168.83.11 example.org'
task 2 class u-3 "Кому отвечает u-1"
chk "refused.txt: офису ответ, соседу по eth0 - отказ" "dig @10.20.0.1 и dig @192.168.83.11" eval 'has "$W/refused.txt" "status: NOERROR" && has "$W/refused.txt" "status: REFUSED"'
task 3 class u-1 "Своя зона"
chk "u-1 - хозяин зоны office.internal" "флаг aa: dig @10.20.0.1 office.internal SOA" eval 'zone office.internal SOA | grep -qE "^;; flags: qr aa" && short u-1.office.internal. @10.20.0.1 office.internal NS'
chk "В зоне есть u-1, u-2, u-3 и www" "sudo named-checkzone office.internal ФАЙЛ, sudo rndc reload" eval 'short 10.20.0.1 @10.20.0.1 u-1.office.internal && short 10.20.0.12 @10.20.0.1 u-2.office.internal && short 10.20.0.13 @10.20.0.1 u-3.office.internal && short 10.20.0.12 @10.20.0.1 www.office.internal'
chk "Служба named включена, в настройках нет ошибок" "sudo named-checkconf" eval 'up named && [ -z "$(sudo named-checkconf 2>&1)" ]'
task 4 class u-2 "Офис спрашивает u-1"
chk "На bond0 сервер 10.20.0.1 и домен ~., запись в 60-office.yaml" "resolvectl status bond0" eval 'client bond0 && sudo netplan get bonds.bond0.nameservers.addresses | grep -qF 10.20.0.1'
chk "Имена офиса и интернета находятся" "getent ahostsv4 www.office.internal, потом example.org" eval 'client bond0 && name www.office.internal 10.20.0.12 && name example.org "[0-9.]*"'
task 5 class u-1 "Чужая внутренняя зона"
chk "Имена corp.internal находятся через u-1" "sudo journalctl -u named -n 20 сразу после dig" eval 'short 192.168.83.14 @10.20.0.1 ipa.corp.internal && ask +short @10.20.0.1 _ldap._tcp.corp.internal SRV | grep -q " 389 ipa\.corp\.internal\.$"'
task 5 class u-2 "Чужая внутренняя зона"
chk "corp.txt: сначала SERVFAIL, потом адрес" "dig ipa.corp.internal до и после" change "$W/corp.txt" 'status: SERVFAIL' '192\.168\.83\.14'
task 6 class u-1 "Две ошибки в одной строке"
chk "wiki.office.internal ведёт на www" "точка в конце имени" short www.office.internal. @10.20.0.1 wiki.office.internal
task 6 class u-2 "Две ошибки в одной строке"
chk "wiki.txt: имя зоны приписано дважды, потом исправлено" "dig wiki.office.internal до и после" change "$W/wiki.txt" 'CNAME.*office\.internal\.office\.internal\.' 'CNAME.*[[:space:]]www\.office\.internal\.$'
chk "Номер зоны после правки вырос" "SOA, третье поле. В журнале u-1 было serial unchanged" serial
task 7 class u-1 "DHCP для офиса"
chk "Kea работает, включена и слушает только eth2" "sudo ss -0lp | grep kea" only
chk "Сеть, пул и настройки для клиентов" "subnet, pools, option-data в $KEA" eval 'kea "\"subnet\":\"10\.20\.0\.0/24\"" && kea "\"pool\":\"10\.20\.0\.100-10\.20\.0\.1[0-9][0-9]\"" && kea "\"routers\",\"data\":\"10\.20\.0\.1\"" && kea "\"domain-name-servers\",\"data\":\"10\.20\.0\.1\""'
chk "dora.txt: четыре шага, DISCOVER, OFFER, REQUEST, ACK" "sudo journalctl -u kea-dhcp4-server" eval 'dora "$W/dora.txt" && has "$W/dora.txt" "DHCPACK.* to 10\.20\.0\.1[0-9][0-9]:"'
task 7 class u-2 "DHCP только для офиса"
chk "only.txt: в офисе адрес предложили, на eth0 никто не ответил" "sudo timeout 10 dhcpcd -T -L -4 КАРТА" eval 'has "$W/only.txt" "bond0: offered 10\.20\.0\.[0-9]+ from 10\.20\.0\.1$" && has "$W/only.txt" "eth0: soliciting" && ! has "$W/only.txt" "eth0: offered"'
task 7 class u-3 "DHCP для офиса"
chk "eth2 получает адрес, шлюз и DNS от u-1" "dhcp4: true в 60-office.yaml, networkctl status eth2" eval 'dhcp && client eth2'
task 8 class u-1 "Постоянный адрес из DHCP"
chk "Адрес 10.20.0.13 закреплён за картой u-3 и выдан ей" "reservations и match-client-id в $KEA, MAC: ip link show eth2 на u-3" eval 'resv && bymac && lease && only'
chk "resv.txt: на старый адрес сервер ответил отказом NAK" "журнал Kea после networkctl renew" eval 'has "$W/resv.txt" DHCPNAK && has "$W/resv.txt" "DHCPACK.* to 10\.20\.0\.13:"'
task 8 class u-3 "Постоянный адрес из DHCP"
chk "u-3 снова 10.20.0.13, но теперь от DHCP" "sudo networkctl renew eth2. Адрес из пула после перезагрузки: на u-1 нет match-client-id" eval 'dhcp && ip -4 -o addr show dev eth2 | grep -qF " 10.20.0.13/24 "'
task 9 class u-1 "Утро после правок"
chk "DNS работает, ошибка в настройках исправлена" "sudo named-checkconf покажет файл и строку" fixed
chk "Резервация снова подходит u-3" "сравните MAC в $KEA и в журнале Kea" eval '[ -e "$MARK/09-9" ] && resv && only'
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись о corp.internal" "Симптом, как нашли, причина, как исправили: ~/labs/09/failures.md" note 'SERVFAIL|DNSSEC|validate-except'
chk "В failures.md есть запись о DNS, который не запустился" "В каком файле была ошибка?" note 'named\.conf\.local|named-checkconf'
chk "В failures.md есть запись о резервации" "Что было не так в MAC-адресе?" note '53:20:d0|[Рр]езервац|reservation'

task 11 home u-1 "Обратная зона"
chk "Адреса офиса превращаются в имена" "sudo named-checkzone 0.20.10.in-addr.arpa ФАЙЛ" eval 'short u-1.office.internal. @10.20.0.1 -x 10.20.0.1 && short u-2.office.internal. @10.20.0.1 -x 10.20.0.12 && short u-3.office.internal. @10.20.0.1 -x 10.20.0.13'
task 11 home u-2 "Обратная зона"
chk "ptr.txt: ответ dig -x для 10.20.0.13" "dig -x 10.20.0.13" has "$W/ptr.txt" '13\.0\.20\.10\.in-addr\.arpa\..*PTR.*u-3\.office\.internal\.'
task 12 home u-3 "Путь от корня и кэш"
chk "trace.txt: корень, потом org, потом example.org" "dig +trace example.org" eval 'has "$W/trace.txt" "^\..*NS.*root-servers\.net" && has "$W/trace.txt" "^org\..*NS" && has "$W/trace.txt" "^example\.org\..*IN[[:space:]]+A[[:space:]]"'
chk "ttl.txt: TTL уменьшался, после очистки кэша снова вырос" "dig @10.20.0.1 +noall +answer ipa.corp.internal, три раза" awk '$1 == "ipa.corp.internal." && $2 != last { t[++n] = last = $2 } END { for (i = 2; i <= n; i++) { if (t[i] < t[i-1]) d = 1; if (d && t[i] > t[i-1]) u = 1 } exit !(d && u) }' "$W/ttl.txt"
task 13 home u-1 "Служба active, а адресов нет"
chk "Kea сама пробует открыть карту ещё раз" "service-sockets-max-retries в $KEA" eval 'kea "\"service-sockets-max-retries\":[1-9]" && only'
chk "silent.txt: в журнале видно, что карта не открылась" "sudo journalctl -u kea-dhcp4-server | grep SOCKET" has "$W/silent.txt" 'OPEN_SOCKET_FAIL.*eth2|NO_SOCKETS_OPEN'
task 14 home u-1 "Адреса кончились"
chk "pool.txt: сервер писал, что выдать нечего" "sudo journalctl -u kea-dhcp4-server | grep FAIL_SUBNET" has "$W/pool.txt" 'ALLOC_FAIL'
chk "Пул снова большой" "pools в $KEA" eval '[ -e "$MARK/09-14" ] && kea "\"pool\":\"10\.20\.0\.100-10\.20\.0\.199\"" && only'
task 14 home u-2 "Адреса кончились"
chk "pool.txt: сначала тишина, потом адрес" "sudo timeout 10 dhcpcd -T -L -4 bond0" change "$W/pool.txt" 'SIGTERM' 'bond0: offered 10\.20\.0\.1'
