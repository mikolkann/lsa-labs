# Занятие 13. VPN WireGuard
need_sudo
MARK=/var/lib/lsa-labs
CONF=/etc/wireguard/wg0.conf
note()    { has "$W/failures.md" "$1"; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
VPN='10\.13\.0\.(0/(2[4-9]|3[0-2])|2(/32)?)'      # адреса туннеля: сеть или один клиент

# --- настройки туннеля: файл без комментариев и пробелов, "раздел.ключ=значение"
FILE=$(sudo cat "$CONF" 2>/dev/null | sed 's/#.*//' | tr -d ' \t\r' | awk '/^\[/ { s = tolower($0); gsub(/[][]/, "", s); if (s == "peer") n++; next }
  /=/ { k = tolower(substr($0, 1, index($0, "=") - 1)); print s (s == "peer" ? n : "") "." k "=" substr($0, index($0, "=") + 1) }')
conf()    { grep -E "^$1\.$2=" <<< "$FILE" | cut -d= -f2- | paste -sd, -; }
PRIV=$(conf interface privatekey)
MYPUB=$(printf '%s\n' "$PRIV" | wg pubkey 2>/dev/null)
CONFPUB=$MYPUB                                    # пусто, если в файле осталось слово KEY
[ -n "$MYPUB" ] || { PRIV=$(sudo cat /etc/wireguard/wg0.key 2>/dev/null); MYPUB=$(printf '%s\n' "$PRIV" | wg pubkey 2>/dev/null); }
pubfile() { tr -d ' \r\n' < "$W/$1.pub" 2>/dev/null; }
# файлы WireGuard закрыты, закрытого ключа нет нигде в домашнем каталоге. Открытый ключ может лежать и открыто
PUBS=$(printf '%s\n' "$MYPUB"; conf 'peer[0-9]+' publickey | tr ',' '\n')
loose()   { local f; while IFS= read -r f; do grep -qxF -- "$(sudo cat "$f" < /dev/null | tr -d ' \r\n')" <<< "$PUBS" || return 0; done < <(sudo find /etc/wireguard -type f ! -name "*.pub" \( -perm /077 -o ! -user root \)); return 1; }
secret()  { [ -n "$MYPUB" ] && ! loose && ! printf '%s\n' "$PRIV" | grep -rqsF -f - ~; }
mine()    { [ -n "$MYPUB" ] && [ "$(pubfile "$NODE")" = "$MYPUB" ]; }

# --- файрвол
FW=$(sudo ufw status verbose 2>/dev/null)
fw()      { grep -qE "$1" <<< "$FW"; }
fwon()    { fw '^Status: active' && fw '^Default: deny \(incoming\)'; }
APP='( \([^#]*\))?'
# порт $1/tcp на u-2 открыт адресам туннеля. Годятся список портов, карта bond0 и адрес сервера вместо any
to()      { fw "^(10\.20\.0\.12 )?([0-9]+,)*$1(,[0-9]+)*(/tcp)?$APP( on bond0)? +(ALLOW|LIMIT) IN +$VPN( |\$)"; }
# порт $1 открыт всей карте bond0: так тоже можно, если он и офису открыт весь
card()    { fw "^(10\.20\.0\.12 )?([0-9]+,)*$1(,[0-9]+)*(/tcp)?$APP on bond0 +(ALLOW|LIMIT) IN +Anywhere( |\$)"; }
# порт $1 открыт всем или сети шире, чем туннель. Карту $2 не считаем
wide()    { grep -E "^([0-9.]+ )?([0-9]+,)*$1(,[0-9]+)*(/tcp|/udp)?$APP( on [a-z0-9]+)? +(ALLOW|LIMIT) IN " <<< "$FW" | grep -vE " on ${2:--} " | grep -qE " IN +(Anywhere|10\.0\.0\.0/[0-9]+|10\.13\.0\.0/(1?[0-9]|2[0-3]))( |\$)"; }

# адресам туннеля открыты сразу все порты
flood()   { fw "^Anywhere( on wg0| on bond0)? +(ALLOW|LIMIT) IN +10\.13\." || fw '^Anywhere on wg0 +(ALLOW|LIMIT) IN '; }

# --- u-1: сервер
RUN=$(sudo wg show wg0 dump 2>/dev/null)          # 1-я строка - сама u-1, дальше собеседники
port()    { awk 'NR == 1 { print $3 }' <<< "$RUN"; }
peers()   { awk 'NR > 1 { print $1, $4 }' <<< "$RUN"; }
server()  { [[ "$(conf interface address)" =~ ^10\.13\.0\.1/(2[4-9])$ ]] && [ "$(conf interface listenport)" = 51820 ] && [ "$(port)" = 51820 ] && [ -n "$CONFPUB" ] && [ "$(awk 'NR == 1 { print $2 }' <<< "$RUN")" = "$CONFPUB" ] && ip -4 -o addr show dev wg0 | grep -q ' 10\.13\.0\.1/'; }
# u-3 есть и в работе, и в файле; ей принадлежит только её адрес
peer_run()  { [ -n "$(pubfile u-3)" ] && grep -qxF "$(pubfile u-3) 10.13.0.2/32" <<< "$(peers)"; }
# собеседник один: в файле и в работе
one_file() { [ "$(grep -c '\.publickey=' <<< "$FILE")" = 1 ]; }
one_run()  { [ "$(peers | wc -l)" = 1 ]; }
# команды iptables и nft в PostUp из чужих инструкций: пересылку и подмену адреса они открывают мимо ufw
hook()    { grep -qiE '^interface\.(pre|post)up=.*(iptables|nft)' <<< "$FILE"; }
peer_file() { local n; [ -n "$(pubfile u-3)" ] && n=$(grep -F "=$(pubfile u-3)" <<< "$FILE" | grep -oE '^peer[0-9]+\.publickey' | cut -d. -f1) && [[ "$(conf "$n" allowedips)" =~ ^10\.13\.0\.2(/32)?$ ]]; }
FWD=$(grep ' ALLOW FWD ' <<< "$FW" | grep -v '(v6)')
route_ok() { grep -E '^(10\.20\.0\.(0/24|12)|Anywhere)( [0-9,]+(/tcp)?)? on eth2 +ALLOW FWD +' <<< "$FWD" | grep -qE " FWD +(Anywhere|$VPN) on wg0( |\$)" && ! fw 'allow \(routed\)' &&
  ! grep -E " FWD +.* on wg0( |\$)| FWD +10\.13\." <<< "$FWD" | grep -qvE '^[^ ]+( [0-9,]+(/tcp)?)? on eth2 +ALLOW' && ! grep -E '^(10\.20\.0\.0/24|Anywhere) on eth2 ' <<< "$FWD" | grep -qE ' FWD +Anywhere( +#|$)' &&
  ! grep -qE ' on wg0 +ALLOW FWD |^10\.13\.[^ ]+ .*ALLOW FWD ' <<< "$FWD" && ! hook; }
# подмена адреса: годятся только прежние правила - выход в интернет через eth1 и проброс (ct status dnat)
nat_no()  { ! sudo nft list ruleset 2>/dev/null | grep -E 'masquerade|snat' | grep -v 'ct status dnat' | grep -qE '10\.13\.|"wg0"|oifname "eth2"|^[^"]*$' && ! hook; }
# в acl записан один клиент: с его адреса отсюда не спросить. Смотрим, что записано и прочитал ли это BIND
acl_one() { local t; sudo named-checkconf -p 2>/dev/null | sed -n '/^acl "*office"* {/,/^};/p' | grep -qE '^[[:space:]]*10\.13\.0\.2(/32)?;' && t=$(sudo rndc status 2>/dev/null | sed -n 's/^last configured: //p') &&
  [ -n "$t" ] && [ "$(date -d "$t" +%s)" -ge "$(sudo sh -c 'stat -c %Y /etc/bind/named.conf*' | sort -n | tail -n 1)" ]; }
dns_ok()  { [ "$(dig +short +time=3 +tries=1 -b 10.13.0.1 @10.20.0.1 www.office.internal | tail -n 1)" = 10.20.0.12 ] || acl_one; }
dns_fw()  { fw "^(10\.20\.0\.1 |10\.13\.0\.1 )?53(/udp)?( on wg0)? +ALLOW IN +(Anywhere|$VPN)( |\$)" && { fw '^([0-9.]+ )?53(/udp)? on wg0 ' || fw "^([0-9.]+ )?53(/udp)? +ALLOW IN +$VPN"; } && ! fw '^([0-9.]+ )?53(/udp|/tcp)?( on eth[01])? +ALLOW IN +Anywhere'; }

# --- u-2: сервер в офисе
site_ok() { fwon && { to 8080 || card 8080; } && ! wide 8080 bond0 && ! flood; }
EXP=$(sudo exportfs -s 2>/dev/null | awk '$1 == "/srv/share/team" { sub(/^[^ ]+ +/, ""); print }')
EXF=$(sudo sh -c 'cat /etc/exports /etc/exports.d/*.exports 2>/dev/null' | sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' | grep -E '^[[:space:]]*"?/srv/share/team["[:space:]]')
exp_ok()  { grep -E "^$VPN\(" <<< "$EXP" | grep -qE '[(,]rw[,)]' && grep -qE "[[:space:]]$VPN\([^)]*rw" <<< "$EXF" && ! grep -qE '^(<world>|\*)|no_root_squash|10\.13\.0\.0/(1?[0-9]|2[0-3])\(' <<< "$EXP$EXF"; }
back()    { ip route get 10.13.0.2 | grep -q 'via 10\.20\.0\.1 dev bond0'; }
plans()   { ! sudo sh -c 'cat /etc/netplan/*.yaml' | sed 's/#.*//' | grep -A2 '10\.13\.0\.' | grep 'via:' | grep -qv '10\.20\.0\.1"\?$'; }

# --- u-3: клиент
peerkey() { [ -n "$(pubfile u-1)" ] && [ "$(conf 'peer[0-9]+' publickey)" = "$(pubfile u-1)" ] && [ "$(pubfile u-1)" != "$MYPUB" ]; }
# открытый ключ этой машины на u-1 тот же: спрашиваем саму u-1
there()   { mine && [ "$(ssh -o BatchMode=yes -o ConnectTimeout=5 gw cat labs/13/u-3.pub 2>/dev/null | tr -d ' \r\n')" = "$MYPUB" ]; }
endpoint() { [[ "$(conf 'peer[0-9]+' endpoint)" =~ ^(192\.168\.83\.11|u-1):51820$ ]]; }
allowed() { local a=",$(conf 'peer[0-9]+' allowedips),"; [[ "$a" == *,10.20.0.0/24,* ]] && [[ "$a" =~ ,10\.13\.0\.(0/(2[4-9])|1(/32)?), ]] && ! tr ',' '\n' <<< "$a" | grep -vE '^$|^10\.13\.0\.(0/(2[4-9]|3[0-2])|1(/32)?)$|^10\.20\.0\.0/24$' | grep -q .; }
office()  { ip route get 10.20.0.12 | grep -q ' dev eth2 '; }
folder()  { sudo -n -u anna timeout -k 2 25 "$@"; }

task 1 class u-3 "Едем домой"
chk "home.txt: пакет в офис ушёл в eth1, сайт не ответил, имя не нашлось" "ip route get и два curl сразу после Stand-Net.ps1 -Pull" eval 'has "$W/home.txt" "^10\.20\.0\.12 via .* dev eth1" && has "$W/home.txt" "curl: \(28\)" && has "$W/home.txt" "curl: \(6\).*www\.office\.internal"'
task 2 class u-1 "Ключи"
chk "Закрытый ключ видит только root, копий в домашнем каталоге нет" "sudo ls -l /etc/wireguard: у файлов -rw------- root. Лишние права: sudo chmod 600. Лишняя копия - удалить, ключ заменить" secret
chk "u-1.pub - открытый ключ из этого же туннеля" "Меняли ключ? Повторите шаги 2.2, 2.3 и 3.2" mine
task 2 class u-3 "Ключи"
chk "Закрытый ключ видит только root, копий в домашнем каталоге нет" "sudo ls -l /etc/wireguard: у файлов -rw------- root. Лишние права: sudo chmod 600. Лишняя копия - удалить, ключ заменить" secret
chk "Открытый ключ этой машины лежит и здесь, и на u-1" "~/labs/13/u-3.pub на двух машинах. Меняли ключ? Повторите шаги 2.2 и 2.3" there
task 3 class u-1 "Сервер"
chk "Адрес 10.13.0.1/24, порт 51820, в файле и в работе одно и то же" "sudo cat $CONF, sudo wg show. После правки Address или ListenPort - sudo systemctl restart wg-quick@wg0" server
chk "Собеседник u-3 записан в файл" "PublicKey из ~/labs/13/u-3.pub, AllowedIPs = 10.13.0.2/32. Шире нельзя: чужой адрес уйдёт этому клиенту. Раздел [Peer] один, лишний удалите" eval 'peer_file && one_file'
chk "Собеседник u-3 действует сейчас" "sudo wg show wg0 allowed-ips: одна строка, 10.13.0.2/32. Файл верный, а здесь нет - sudo systemctl reload wg-quick@wg0" eval 'peer_run && one_run'
chk "Туннель поднимется после перезагрузки" "sudo systemctl enable --now wg-quick@wg0" eval 'systemctl -q is-enabled wg-quick@wg0 && systemctl -q is-active wg-quick@wg0'
task 4 class u-1 "Клиент и закрытый порт"
chk "closed.txt: пакеты доходили, но их выбросил файрвол" "tcpdump и журнал ядра, пока правила для 51820 нет" eval 'has "$W/closed.txt" "> 192\.168\.83\.11\.51820: UDP, length 148" && has "$W/closed.txt" "UFW BLOCK.*DPT=51820"'
chk "Порт 51820/udp открыт" "sudo ufw status verbose: 51820/udp on eth0. Не tcp: WireGuard работает только по udp" eval 'fwon && fw "^(192\.168\.83\.11 )?51820(/udp)?( on eth0)? +ALLOW IN +(Anywhere|192\.168\.83\.(0/24|13))( |\$)"'
task 4 class u-3 "Клиент и закрытый порт"
chk "state.txt: сначала 0 B received, потом рукопожатие" "sudo wg show до правила ufw и после" order "$W/state.txt" 'transfer: 0 B received' 'latest handshake:'
chk "Собеседник - u-1: её ключ и её адрес" "PublicKey из ~/labs/13/u-1.pub, не свой. Endpoint = 192.168.83.11:51820" eval 'peerkey && endpoint'
chk "Адрес в туннеле 10.13.0.2, ключ подставлен" "Address = 10.13.0.2/24. Вместо KEY - закрытый ключ, шаг 4.2" eval '[ -n "$CONFPUB" ] && [[ "$(conf interface address)" =~ ^10\.13\.0\.2(/(2[4-9]|32))?$ ]]'
task 5 class u-1 "Туннель есть, офиса нет"
chk "Из туннеля пускаем только в офис" "sudo ufw status verbose, строки FWD: in on wg0 out on eth2. Нет out - откроется и интернет, нет in - откроется всем. Правило обратно, в wg0, не нужно: ответы проходят сами. PostUp с iptables тоже не нужен" eval 'fwon && route_ok'
task 5 class u-3 "Туннель есть, офиса нет"
chk "В туннель идут адреса туннеля и офиса, и только они" "AllowedIPs = 10.13.0.0/24, 10.20.0.0/24. Сеть 192.168.83.0/24 сюда нельзя: по ней идёт сам туннель" allowed
chk "path.txt: маршрут сменился с eth1 на wg0" "ip route get 10.20.0.12 до правки AllowedIPs и после" order "$W/path.txt" '^10\.20\.0\.12 via .* dev eth1' '^10\.20\.0\.12 dev wg0'
chk "path.txt: ping проходил, а сайт нет" "До правила ufw route" order "$W/path.txt" ' 0% packet loss' 'curl: \(28\)'
task 6 class u-2 "u-2 узнаёт гостя из дома"
chk "Сайт открыт адресам туннеля" "sudo ufw status verbose: 8080/tcp, 10.13.0.0/24. Правило без порта открывает всё, его удалите" site_ok
chk "SSH открыт адресам туннеля, но не всем" "sudo ufw status verbose: 22/tcp, 10.13.0.0/24" eval 'fwon && to 22 && ! wide 22 && ! flood'
chk "В журнале сайта виден настоящий адрес гостя" "curl http://10.20.0.12:8080/ из дома, потом sudo tail /var/log/office/web.log" eval 'sudo sh -c "zcat -f /var/log/office/web.log*" | grep -q " 10\.13\.0\.2 .*\"[A-Z]* / "'
task 6 class u-1 "u-2 узнаёт гостя из дома"
chk "Адрес гостя не подменяется" "sudo nft list ruleset | grep masquerade: для туннеля и для eth2 его быть не должно. Строки PostUp с iptables уберите из файла при остановленной службе: stop, правка, start" eval '[ -n "$RUN" ] && nat_no'
task 6 class u-3 "u-2 узнаёт гостя из дома"
chk "ssh.txt: вход на u-2 через туннель" "ssh 10.20.0.12, а не ssh srv: тот идёт по служебной сети" has "$W/ssh.txt" '^10\.13\.0\.2 [0-9]+ 10\.20\.0\.12 22'
task 7 class u-1 "Имена и общая папка"
chk "Порт 53 открыт туннелю, остальные нет" "sudo ufw status verbose: 53 on wg0. На eth0 и eth1 порт 53 не открываем. Правило без порта открывает всё, его удалите" eval 'fwon && dns_fw && ! flood'
chk "BIND отвечает адресам туннеля" "acl office в /etc/bind/named.conf.options, потом sudo rndc reload. Проверка: dig -b 10.13.0.1 @10.20.0.1 www.office.internal" dns_ok
task 7 class u-2 "Имена и общая папка"
chk "Папка отдаётся адресам туннеля на запись" "sudo exportfs -v: 10.13.0.0/24, rw. В /etc/exports то же самое, потом sudo exportfs -ra" exp_ok
chk "Порт 2049 открыт адресам туннеля" "sudo ufw status verbose: 2049/tcp, 10.13.0.0/24" eval 'fwon && { to 2049 || card 2049; } && ! wide 2049 bond0'
task 7 class u-3 "Имена и общая папка"
chk "При поднятом туннеле имена спрашиваем у u-1" "DNS = 10.20.0.1 в разделе [Interface]. Строка пропадает сама - уберите из файла SaveConfig" eval '[[ ",$(conf interface dns)," == *,10.20.0.1,* ]]'
chk "dns.txt: тишина, потом REFUSED, потом адрес" "dig после каждого шага, tee -a" eval 'order "$W/dns.txt" "no servers could be reached|timed out" "status: REFUSED" && order "$W/dns.txt" "status: REFUSED" "status: NOERROR"'
chk "team.txt: anna записала файл через туннель" "ls -l и ss -tn сразу после записи" eval 'has "$W/team.txt" " anna .*/srv/team/home\.txt" && has "$W/team.txt" "10\.13\.0\.2:[0-9]+ +10\.20\.0\.12:(2049|nfs)"'
task 8 class u-1 "Утро после коллеги"
chk "u-3 снова принадлежит 10.13.0.2, в файле и в работе" "sudo wg show wg0 allowed-ips. Правили файл - sudo systemctl reload wg-quick@wg0" eval '[ -e "$MARK/13-8" ] && peer_run && peer_file'
task 8 class u-2 "Утро после коллеги"
chk "Ответ гостю уходит через шлюз офиса, и после перезагрузки тоже" "ip route get 10.13.0.2; откуда маршрут: sudo grep -r 10.13 /etc/netplan" eval '[ -e "$MARK/13-8" ] && back && plans'
task 8 class u-3 "Утро после коллеги"
chk "В failures.md есть запись о рукопожатии" "Какой порт был закрыт? ~/labs/13/failures.md" note '51820'
chk "В failures.md есть запись о рукопожатии без ответа" "Какая строка настройки сервера была неверной?" note '[Aa]llowed ?-?[Ii][Pp]s'
chk "В failures.md есть запись о потерянном ответе" "Куда u-2 отправляла ответ?" note 'eth0|192\.168\.83\.1([^0-9]|$)|90-vpn|[Оо]братн'
task 9 class u-3 "Снова в офисе"
chk "office.txt: сначала wg0, потом eth2" "ip route get 10.20.0.12 до wg-quick down и после" order "$W/office.txt" '^10\.20\.0\.12 dev wg0' '^10\.20\.0\.12 dev eth2'
chk "Кабель вставлен, туннель выключен, в офис идём по кабелю" "Stand-Net.ps1 u-3 -Insert eth2 на ПК, sudo wg-quick down wg0" eval '[ -n "$FILE" ] && office && ! ip link show wg0'
chk "Туннель на ноутбуке не включается сам" "sudo systemctl disable wg-quick@wg0" eval '[ -n "$FILE" ] && ! systemctl -q is-enabled wg-quick@wg0'
chk "Папка /srv/team открывается" "Подождите до трёх минут или sudo ss -tK dst 10.20.0.12" eval '[ -n "$FILE" ] && folder ls /srv/team'

task 11 home u-1 "Что видно на проводе"
chk "wire.txt: снаружи только UDP, внутри ping" "tcpdump -i any 'udp port 51820 or icmp'" eval 'has "$W/wire.txt" "eth0 +In +IP 192\.168\.83\.13\.[0-9]+ > 192\.168\.83\.11\.51820: UDP" && has "$W/wire.txt" "wg0 +In +IP 10\.13\.0\.2 > 10\.13\.0\.1: ICMP echo request"'
task 12 home u-1 "Не тот ключ"
chk "key.txt: сначала Invalid MAC, потом Invalid handshake initiation" "sudo journalctl -k -g Invalid. Пусто - включите журнал, шаг 12.1" order "$W/key.txt" 'Invalid MAC of handshake' 'Invalid handshake initiation'
task 12 home u-3 "Не тот ключ"
chk "Верный файл возвращён, запасного не осталось" "sudo mv /etc/wireguard/wg0.good /etc/wireguard/wg0.conf" eval 'peerkey && ! sudo test -e /etc/wireguard/wg0.good'
task 13 home u-3 "Новый ноутбук без разрыва"
chk "reload.txt: reload без потерь, restart с потерями" "Два запуска ping -i 0.2 -c 150" order "$W/reload.txt" '150 packets transmitted.*, 0% packet loss' '150 packets transmitted.*([1-9][0-9.]*|0\.[0-9]*[1-9][0-9]*)% packet loss'
task 13 home u-1 "Новый ноутбук без разрыва"
chk "Остался один собеседник, u-3, в файле и в работе" "Удалите раздел ivan из файла, потом sudo systemctl reload wg-quick@wg0" eval 'peer_run && peer_file && one_file && one_run'
task 14 home u-1 "Шлюз перезагрузили"
chk "reboot.txt: туннель поднялся сам, клиент вернулся" "Сразу после входа на u-1: systemctl is-active, wg show, ufw status" eval 'order "$W/reboot.txt" "^active$" "latest handshake:" && has "$W/reboot.txt" "51820" && has "$W/reboot.txt" "ALLOW FWD"'

task 15 star u-3 "MTU"
chk "mtu.txt: файл не скачался, после уменьшения MTU скачался" "sudo ip link set wg0 mtu 1340 на u-1 и на u-3. После опыта - sudo nft delete table inet badlink" eval 'order "$W/mtu.txt" "файл: 0 " "файл: 2097152 " && ! sudo nft list table inet badlink'
