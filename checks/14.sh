# Занятие 14. Веб: Nginx, прокси, PHP-FPM, HTTPS
need_sudo
MARK=/var/lib/lsa-labs
note()    { has "$W/failures.md" "$1"; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
PORTAL=portal.office.internal PHONES=phones.office.internal
IP=10.20.0.1
# запрос к u-1 по имени $1, путь $2, дальше ключи curl. Адрес задан, чтобы ошибка в DNS не мешала
get()     { local n=$1 p=$2 h; shift 2; h=${n#*://}; curl -s -m 8 --resolve "$h:80:$IP" --resolve "$h:443:$IP" --resolve "$PHONES:443:$IP" "$@" "$n$p"; }
code()    { get "$1" "$2" -kL -o /dev/null -w '%{http_code}'; }

if [ "$NODE" = u-1 ]; then
  # --- настройка Nginx: блок server - одна строка
  T=$(sudo nginx -T 2>&1)
  NGX=$(sed 's/#.*//' <<< "$T" | tr -s ' \t\r\n' ' ' | sed 's/[{};]/&\n/g' |
    awk '{ sub(/^ +/, "") } /^server ?\{/ && !on { on = 1; d = depth; s = "" } on { s = s $0 " " } /\{$/ { depth++ } /^\}/ { depth--; if (on && depth == d) { print s; on = 0 } }')
  site()    { grep -E "server_name [^;]*$1[ ;]" <<< "$NGX" | grep -E "$2"; }
  conf_ok() { sudo nginx -t; }
  # журнал ошибок сайта $1
  elog()    { site "$1" 'error_log /' | grep -oE 'error_log /[^ ;]+' | awk '{ print $2 }' | sort -u; }
  # папки, из которых Nginx отдаёт файлы: /var/www и всё, что названо в root и alias
  ROOTS=$({ echo /var/www; grep -oE '(^| )(root|alias) /[^ ;]+' <<< "$NGX" | awk '{ print $2 }'; } | sort -u)
  # заголовки с адресом посетителя. proxy_set_header в location отменяет все, что стоят уровнем выше
  HDR='include ([^;]*/)?proxy_params;|proxy_set_header +X-(Forwarded-For|Real-IP) '
  hdr()     { local s l; s=$(site "$PORTAL" 'proxy_pass ' | head -n 1); [ -n "$s" ] || return 1
    l=$(grep -oE 'location [^{]*\{[^{}]*proxy_pass [^{}]*\}' <<< "$s" | head -n 1)
    if grep -qE 'proxy_set_header|proxy_params' <<< "$l"; then grep -qE "$HDR" <<< "$l"; else grep -qE "$HDR" <<< "$s"; fi; }
  # Nginx прочитал файлы после последней правки: рабочие процессы новее файлов
  fresh()   { local n w; n=$(sudo find /etc/nginx -path /etc/nginx/tls -prune -o -printf '%T@\n' | sort -n | tail -n 1); w=$(ps -o etimes= -C nginx | sort -n | head -n 1)
    [ -n "$w" ] && [ $(( $(date +%s) - w + 2 )) -ge "${n%.*}" ]; }
  FW=$(sudo ufw status verbose 2>/dev/null)
  fw()      { grep -qE "$1" <<< "$FW"; }
  # порт $1 открыт: карта $2 или сеть $3
  APP='( \([^#]*\))?'
  to()      { fw "^([0-9.]+ )?([0-9]+,)*$1(,[0-9]+)*(/tcp)?$APP on $2 +ALLOW IN +(Anywhere|$3)( |\$)" || fw "^([0-9.]+ )?([0-9]+,)*$1(,[0-9]+)*(/tcp)?$APP +ALLOW IN +$3( |\$)"; }
  # открыто лишнее: всем сразу, на eth1, слишком большой сети, диапазон портов или все порты
  wide()    { fw "^([0-9.]+ )?([0-9]+,)*(80|443)(,[0-9]+)*(/tcp|/udp)?$APP( on eth1)? +(ALLOW|LIMIT) IN +(Anywhere|[0-9.]+/([0-9]|1[0-9]))( |\$)" || fw "^([0-9.]+ )?([0-9]+,)*[0-9]+:[0-9]+[^ ]*$APP( on [a-z0-9]+)? +(ALLOW|LIMIT) IN " || fw "^Anywhere( on [a-z0-9]+)? +(ALLOW|LIMIT) IN "; }
  fwon()    { fw '^Status: active' && fw '^Default: deny \(incoming\)'; }
  # запрет для 80 или 443 выше разрешения: правило есть, а порт закрыт
  shut()    { fw "^([0-9.]+ )?([0-9]+,)*(80|443)(,[0-9]+)*(/tcp)?$APP( on [a-z0-9]+)? +(DENY|REJECT) IN "; }
  ports()   { fwon && ! shut && for p in 80 443; do to $p eth0 '192\.168\.83\.0/24' && to $p eth2 '10\.20\.0\.0/24' && to $p wg0 '10\.13\.0\.(0/(2[4-9]|3[0-2])|2)' || return 1; done; }
  name()    { [ "$(dig +short +time=3 +tries=1 @$IP "$1" | tail -n 1)" = $IP ]; }
  # --- PHP
  FPM=$(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{ print $1 }' | sort -V | tail -n 1)
  VER=${FPM#php}; VER=${VER%-fpm.service}
  POOL=$([ -n "$FPM" ] && sudo "php-fpm$VER" -tt 2>&1 | sed -n 's/^.*NOTICE: *//p' | tr -d '\t' | sed 's/ = /=/')
  pool()    { sed -n "s/^$1=//p" <<< "$POOL" | head -n 1; }
  # после перезапуска сокет будет доступен www-data, и только ей
  # порт вместо сокета - только для самой машины: listen = 9000 слушает все адреса
  local_fpm() { local l; l=$(pool listen); [ -n "$l" ] && { [[ "$l" == /* ]] || [[ "$l" =~ ^(127\.[0-9.]+|localhost|\[::1\]):[0-9]+$ ]]; }; }
  sock()    { [ -n "$POOL" ] && { [[ "$(pool listen)" != /* ]] || { [[ "$(pool 'listen\.mode')" != *[2367] ]] && { [ "$(pool 'listen\.owner')" = www-data ] || [ "$(pool 'listen\.group')" = www-data ]; }; }; }; }
  # PHP-FPM перезапущен после последней правки
  pfresh()  { local n s; n=$(sudo find /etc/php/"$VER"/fpm -type f -printf '%T@\n' | sort -n | tail -n 1); s=$(date -d "$(systemctl show -P ExecMainStartTimestamp "$FPM")" +%s)
    [ $(( s + 2 )) -ge "${n%.*}" ] || [ "$(date -d "$(systemctl show -P StateChangeTimestamp "$FPM")" +%s)" -ge "${n%.*}" ]; }
  page()    { local b; b=$(get "$PHONES" / -kL); grep -q '^[[:space:]]*Phones' <<< "$b" && grep -q 'anna' <<< "$b" && ! grep -q '<?php' <<< "$b"; }
  # текст программы не лежит в папке сайта под именем, которое Nginx отдаст как обычный файл
  nosrc()   { [ -z "$(sudo timeout 10 grep -RlsF '<?php' $ROOTS | grep -v '\.php$')" ]; }
  # телефоны: посторонним закрыты, www-data только читает, из папок сайтов не скачать ни под каким именем
  data()    { local f=/srv/phones/staff.csv l
    [ -z "$(sudo find /var/www -name '*.csv')" ] || return 1
    sudo test -e $f || return 0
    [ -z "$(sudo find $f -perm /007)" ] && [ -z "$(sudo find /srv/phones \( -perm /002 -o -user www-data -perm /200 -o -group www-data -perm /020 \))" ] || return 1
    l=$(sudo head -n 1 $f); [ -z "$l" ] || ! sudo timeout 10 grep -RqsF -- "$l" $ROOTS; }
  # --- сертификат
  CRT=$(site "$PORTAL" 'listen [^;]*443' | grep -oE 'ssl_certificate [^;]+' | awk '{ print $2 }' | head -n 1)
  KEY=$(site "$PORTAL" 'listen [^;]*443' | grep -oE 'ssl_certificate_key [^;]+' | awk '{ print $2 }' | head -n 1)
  [ -n "$CRT" ] || CRT=$(grep -oE '^ *ssl_certificate [^;]+' <<< "$T" | awk '{ print $2 }' | head -n 1)
  [ -n "$KEY" ] || KEY=$(grep -oE '^ *ssl_certificate_key [^;]+' <<< "$T" | awk '{ print $2 }' | head -n 1)
  [[ "$CRT" == /* ]] || CRT=${CRT:+/etc/nginx/$CRT}
  [[ "$KEY" == /* ]] || KEY=${KEY:+/etc/nginx/$KEY}
  tls()     { openssl s_client -connect $IP:443 -servername "$1" -verify_hostname "$1" -verify_return_error -CAfile /etc/ipa/ca.crt < /dev/null 2>/dev/null; }
  serial()  { openssl x509 -noout -serial; }
  same()    { local a; a=$(tls "$PORTAL" | serial) && [ -n "$a" ] && [ "$a" = "$(sudo cat "$CRT" | serial)" ]; }
  TRACK=$([ -n "$CRT" ] && sudo getcert list -f "$CRT" 2>/dev/null)
  track()   { grep -q 'status: MONITORING' <<< "$TRACK" && grep -q 'auto-renew: yes' <<< "$TRACK" && systemctl -q is-enabled certmonger; }
  hook()    { grep -qE 'post-save command: .*((reload|restart|try-reload-or-restart|reload-or-restart) nginx|nginx -s reload)' <<< "$TRACK"; }
  # закрытый ключ: только root, и папку меняет только root. Копий нет ни в домашних папках, ни рядом с сайтами,
  # ни во временных; в /etc копия допустима, если закрыта так же
  lax()     { [ -n "$(sudo find "$@" \( -perm /077 -o ! -user root \))" ]; }
  secret()  { local k f
    [ -n "$KEY" ] && sudo test -s "$KEY" || return 1
    k=$(sudo readlink -f "$KEY")
    ! lax "$k" && [ -z "$(sudo find "$(dirname "$k")" -maxdepth 0 \( -perm /022 -o ! -user root \))" ] || return 1
    ! sudo sed -n 5p "$k" | sudo timeout 10 grep -RqsF -f - /home /var/www /srv /tmp /var/tmp /opt $ROOTS || return 1
    while read -r f; do [ "$(sudo readlink -f "$f")" = "$k" ] || ! lax "$f" || return 1; done < <(sudo sed -n 5p "$k" | sudo timeout 10 grep -RlsF -f - /etc/nginx /etc/ssl)
    return 0; }
  redir()   { get "http://$1" '/a?b=1' -o /dev/null -w '%{http_code} %{redirect_url}' | grep -qE "^30[1278] https://$1(:443)?/a\?b=1$"; }
  # чужое имя: ни заводской страницы, ни наших сайтов
  # переадресация на https годится, если и там сайта нет: идём по ней до конца
  alien()   { local c u; for u in "http://$IP/" "http://unknown.example/"; do
      c=$(curl -skL -m 5 -o /dev/null -w '%{http_code}' --resolve "unknown.example:80:$IP" --resolve "unknown.example:443:$IP" "$u") && { [[ "$c" =~ ^4..$ ]] || return 1; }; done; return 0; }
  alien443() { [[ "$(curl -sk -m 5 -o /dev/null -w '%{http_code}' --resolve "unknown.example:443:$IP" https://unknown.example/)" =~ ^(000|4..)$ ]] && [ -n "$(tls "$PORTAL" | serial)" ]; }
  up()      { systemctl -q is-active nginx; }
  slow()    { site "$PORTAL" proxy_pass | grep -q . && ! grep -oE 'proxy_(read|connect|send)_timeout [^;]+' <<< "$T" | awk '{ print $2 }' | grep -qvE '^([0-9]|[1-5][0-9]|60)s?$|^1m$'; }
  back()    { local a; a=$(curl -s -m 5 http://10.20.0.12:8080/) && [ -n "$a" ] && [ "$(get "$PORTAL" / -kL)" = "$a" ]; }
fi
if [ "$NODE" = u-2 ]; then
  FW=$(sudo ufw status verbose 2>/dev/null)
  # u-1 приходит с 10.20.0.1: порт 8080 открыт ей, и запрета выше нет. Выключенный ufw - забота проверки 10
  gate()    { ! grep -q '^Status: active' <<< "$FW" || { grep -qE '^8080(/tcp)?( \([^#]*\))?( on bond0)? +(ALLOW|LIMIT) IN +(Anywhere|10\.20\.0\.0/24|10\.20\.0\.1)( |$)' <<< "$FW" && ! grep -qE '(DENY|REJECT) IN +10\.20\.0\.(1|0/24)( |$)' <<< "$FW"; }; }
fi

task 1 class u-1 "Веб-сервер и закрытая дверь"
chk "Nginx работает, настройка без ошибок, после перезагрузки запустится" "sudo nginx -t, потом sudo systemctl enable --now nginx" eval 'up && conf_ok && systemctl -q is-enabled nginx'
chk "Порты 80 и 443 открыты ПК, офису и VPN" "sudo ufw status verbose: для каждого порта 192.168.83.0/24, eth2 и wg0. Шаг 1.3. Правил DENY и REJECT для этих портов нет" ports
chk "Никому лишнему 80 и 443 не открыты" "Правила без from и без карты, на eth1 или с большой сетью удалите: sudo ufw status numbered, sudo ufw delete НОМЕР" eval 'fwon && fw "443" && ! wide'
task 1 class u-3 "Веб-сервер и закрытая дверь"
chk "first.txt: сначала тишина, потом 200" "curl до правила ufw и после, tee -a" order "$W/first.txt" 'curl: \(28\)' '^HTTP/1\.1 200'
task 2 class u-1 "Два сайта на одном адресе"
chk "Имена portal и phones ведут на u-1" "Зона office.internal: две записи CNAME u-1, номер в SOA больше прежнего, sudo rndc reload" eval 'name $PORTAL && name $PHONES'
chk "Оба сайта включены, повторов нет" "ls -l /etc/nginx/sites-enabled: ссылки на portal и phones. sudo nginx -t не должен писать conflicting server name: уберите лишнюю копию" eval 'conf_ok && site $PORTAL . && site $PHONES . && ! grep -q "conflicting server name" <<< "$T"'
chk "Nginx прочитал последние правки" "Файлы новее, чем работающий Nginx: sudo nginx -t && sudo systemctl reload nginx" eval 'conf_ok && site $PORTAL . && fresh'
chk "У каждого сайта свой журнал ошибок" "Строка error_log в каждом блоке server с сайтом, файлы разные: portal.error.log и phones.error.log" eval '[ -n "$(elog $PORTAL)" ] && [ -n "$(elog $PHONES)" ] && [ "$(elog $PORTAL)" != "$(elog $PHONES)" ]'
task 2 class u-3 "Два сайта на одном адресе"
chk "sites.txt: по двум именам две разные страницы" "Цикл curl из шага 2.5" eval 'has "$W/sites.txt" "^portal: " && has "$W/sites.txt" "^phones: "'
task 3 class u-1 "Чужое имя"
chk "По адресу и по чужому имени сайта нет" "Блок с default_server и return 444, ссылка sites-enabled/default удалена. Шаг 3.2" eval 'up && site $PORTAL . && alien'
task 3 class u-3 "Чужое имя"
chk "default.txt: заводская страница, потом пустой ответ" "curl http://10.20.0.1/ до правки и после" order "$W/default.txt" 'Welcome to nginx' 'curl: \(52\)'
task 4 class u-1 "403 и 404"
chk "why.txt: в журнале три разные причины" "sudo tail -n 3 /var/log/nginx/phones.error.log" eval 'has "$W/why.txt" "is forbidden" && has "$W/why.txt" "13: Permission denied" && has "$W/why.txt" "2: No such file"'
chk "Правила офиса открываются" "sudo chmod 644 /var/www/phones/rules.html. Папкам нужно 755" eval '[ "$(code $PHONES /rules.html)" = 200 ]'
chk "Отказ 403 вылечили, но лишнего не открыли" "Прав 777 и 666 нет (sudo find /var/www -perm /002): папкам 755, файлам 644. Владелец - root, не www-data: sudo chown -R root:root /var/www/phones. Нет autoindex on. В nginx.conf строка user www-data, не root" eval '[ -d /var/www/phones ] && [ -z "$(sudo find /var/www ! -type l \( -perm /002 -o -user www-data -perm /200 -o -group www-data -perm /020 \))" ] && ! grep -qE "^[^#]*(autoindex +on|user +root)" <<< "$T"'
task 4 class u-3 "403 и 404"
chk "codes.txt: 403, 403, 404, потом 200" "Три адреса до chmod и rules.html после" eval 'has "$W/codes.txt" "^403 docs/" && has "$W/codes.txt" "^404 nope.html" && order "$W/codes.txt" "^403 rules.html" "^200 rules.html"'
task 5 class u-1 "Портал за прокси"
chk "Портал показывает страницу с u-2" "proxy_pass http://10.20.0.12:8080; Код и причина: sudo tail /var/log/nginx/portal.error.log" back
chk "Программе передают адрес посетителя" "Строка include proxy_params; рядом с proxy_pass, в том же location. Свой proxy_set_header в location отменяет те, что стоят выше" hdr
chk "who.txt: Nginx знает настоящий адрес" "sudo tail -n 1 /var/log/nginx/portal.access.log после запроса с u-3" has "$W/who.txt" '^(10\.20\.0\.1[0-9]+|192\.168\.83\.[0-9]+|10\.13\.0\.2) .*"GET '
task 5 class u-2 "Портал за прокси"
chk "headers.txt: адрес посетителя пришёл в заголовке" "tcpdump на bond0, порт 8080, пока u-3 открывает портал" has "$W/headers.txt" 'X-(Real-IP|Forwarded-For): *(10\.20\.0\.1[0-9]|192\.168\.83\.|10\.13\.)'
task 6 class u-3 "502 и 504"
chk "upstream.txt: 502 сразу, 504 через 5 секунд" "Два запроса: служба остановлена, служба на паузе. Второй раз тоже 502 - программу остановили раньше, чем она открыла порт: на u-2 kill -s CONT, через 2 секунды kill -s STOP и снова запрос" order "$W/upstream.txt" '^502 за 0' '^504 за [1-9]'
task 6 class u-1 "502 и 504"
chk "upstream.txt: отказ в соединении и молчание" "sudo tail -n 2 /var/log/nginx/portal.error.log" eval 'has "$W/upstream.txt" "Connection refused" && has "$W/upstream.txt" "timed out.*while reading"'
chk "Таймауты прокси не больше минуты" "proxy_connect_timeout и proxy_read_timeout: 5s, не 600s" slow
task 6 class u-2 "502 и 504"
chk "Программа office-web снова отвечает" "Нет headers.txt - сначала задание 5. Потом sudo systemctl kill -s CONT office-web, sudo systemctl start office-web. Отвечать она должна и u-1: порт 8080 открыт сети 10.20.0.0/24, запрета для 10.20.0.1 нет (sudo ufw status numbered)" eval 'curl -sf -m 5 http://10.20.0.12:8080/ && [ -e "$W/headers.txt" ] && gate'
chk "После перезагрузки она запустится сама" "Нет headers.txt - сначала задание 5. Потом sudo systemctl enable office-web" eval 'systemctl -q is-enabled office-web && [ -e "$W/headers.txt" ]'
task 7 class u-1 "Справочник на PHP"
chk "PHP-FPM работает и запустится после перезагрузки" "systemctl list-units 'php*'. Потом sudo systemctl enable --now php8.5-fpm. Если вместо сокета порт - только для себя: listen = 127.0.0.1:9000, а не 9000" eval '[ -n "$FPM" ] && systemctl -q is-active $FPM && systemctl -q is-enabled $FPM && local_fpm'
chk "Справочник показывает телефоны, а не текст программы" "Нет location для .php - виден текст. 502 - смотрите phones.error.log. Копии программы с другим именем (index.php.bak) в папке сайта быть не должно: её отдадут текстом" eval 'page && nosrc'
chk "Файл с телефонами не скачать, посторонним он закрыт" "Место - /srv/phones, и root сайта туда не ведёт. Ни копий, ни ссылок в папке сайта. sudo chown root:www-data и sudo chmod 640 файлу, папке /srv/phones - root и 755" eval '[ -n "$FPM" ] && [ -d /var/www/phones ] && data'
task 7 class u-3 "Справочник на PHP"
chk "php.txt: текст программы, потом 200, потом 502" "Три запроса с tee -a: до location, после, при остановленной PHP-FPM" eval 'order "$W/php.txt" "^[[:space:]]*<\?php" "^HTTP/1\.1 200" && order "$W/php.txt" "^[[:space:]]*Phones" "^502"'
task 8 class u-1 "HTTPS"
chk "Сертификат выдала FreeIPA, в нём оба имени" "sudo ipa-getcert list, строка dns: portal и phones. Нет имени - stop-tracking и повторить шаг 8.3" eval 'tls $PORTAL | serial && tls $PHONES | serial'
chk "Сертификат продлится сам" "sudo ipa-getcert list: MONITORING, auto-renew: yes, в строке certificate - файл ${CRT:-из настройки Nginx}. Копию в другой папке никто не продлит: в ssl_certificate пишите тот файл, за которым следит certmonger" track
chk "После продления Nginx перечитает сертификат" "sudo ipa-getcert start-tracking -f $CRT -k $KEY -C 'systemctl reload nginx'" hook
chk "Сайт отдаёт тот сертификат, что лежит в файле" "sudo systemctl reload nginx" same
chk "Закрытый ключ видит только root, копий нет" "sudo ls -l ${KEY:-/etc/nginx/tls}: -rw------- root, папка - root и 755. Копию ключа (в домашней папке, в /tmp, рядом с сайтом, .bak с другими правами) удалите, сертификат выпустите заново" secret
chk "С http:// посетителя отправляют на тот же адрес с https://" "Блок listen 80 каждого сайта: return 301 https://\$host\$request_uri;" eval 'redir $PORTAL && redir $PHONES'
chk "По чужому имени на 443 наших сайтов не видно" "В 00-default: listen 443 ssl default_server; ssl_reject_handshake on;" alien443
task 8 class u-3 "HTTPS"
chk "https.txt: переадресация и проверенный сертификат" "curl -sIL и curl -sv из шага 8.5" eval 'order "$W/https.txt" "^HTTP/1\.1 301" "^HTTP/[0-9.]+ 200" && has "$W/https.txt" "issuer: .*CORP\.INTERNAL" && has "$W/https.txt" "certificate verified|verify ok"'
chk "Оба сайта открываются отсюда по https без ключа -k" "curl -v https://$PORTAL/ - на каком шаге остановилось: имя, порт или сертификат? Строку insecure из ~/.curlrc и имена сайтов из /etc/hosts уберите: имена даёт DNS" eval 'curl -q -sf -m 8 https://$PORTAL/ && curl -q -sf -m 8 https://$PHONES/ | grep -q "^[[:space:]]*Phones" && ! grep -qsE "^[[:space:]]*(-k|(--)?insecure)" ~/.curlrc && ! getent -s files hosts $PORTAL $PHONES'
chk "В матрице занятия 10 есть порты 80 и 443" "~/labs/10/matrix.txt, две строки, порты по возрастанию: 192.168.83.11 22 80 443 8080 и 10.20.0.1 53 80 443" eval 'has ~/labs/10/matrix.txt "^192\.168\.83\.11 22 80 443 8080 *$" && has ~/labs/10/matrix.txt "^10\.20\.0\.1 53 80 443 *$"'
task 9 class u-1 "Утро после коллеги"
chk "Портал отвечает 200" "Поломку запускали? sudo ~/lsa-labs/files/14/break.sh 9. Потом sudo tail -n 1 /var/log/nginx/portal.error.log: куда шёл запрос, строка upstream" eval '[ -e "$MARK/14-9" ] && back'
chk "Справочник отвечает 200" "sudo tail -n 1 /var/log/nginx/phones.error.log. 404 - исправьте строку root; папку /var/www/phones не переименовывайте, ссылку /var/www/phone не ставьте. 502 - сокет" eval '[ -e "$MARK/14-9" ] && page && [ -d /var/www/phones ] && ! [ -e /var/www/phone ] && ! [ -L /var/www/phone ]'
chk "Справочник будет отвечать и после перезагрузки" "Права на сокет задают в www.conf: listen.owner = www-data, listen.group = www-data. Потом sudo systemctl restart php8.5-fpm. chmod и chown на сам сокет живут до перезапуска" eval '[ -e "$MARK/14-9" ] && sock && pfresh'
task 9 class u-3 "Утро после коллеги"
chk "В failures.md есть запись о 504" "На какой порт шёл запрос? ~/labs/14/failures.md" note '8008'
chk "В failures.md есть запись о 404" "В какой папке Nginx искал файл?" note '/var/www/phone([^s]|$)'
chk "В failures.md есть запись о 502" "Чей был сокет?" eval 'note "502" && note "listen\.(owner|group)|www\.conf|[Сс]окет.*root|root.*[Сс]окет|sock.*root|root.*sock"'

task 11 home u-3 "Запрос руками"
chk "http.txt: один адрес, два сайта" "Цикл с openssl s_client: меняется строка Host" eval 'has "$W/http.txt" "^HTTP/1\.1 200" && has "$W/http.txt" "^<h1>Office" && has "$W/http.txt" "^[[:space:]]*Phones"'
task 12 home u-1 "Адрес переехал"
chk "/tel ведёт на справочник" "location = /tel в блоке портала с портом 443, потом reload" eval 'get "https://$PORTAL" /tel -k -o /dev/null -w "%{http_code} %{redirect_url}" | grep -qE "^30[1278] https?://$PHONES/"'
task 12 home u-3 "Адрес переехал"
chk "redirect.txt: сначала 302, потом 200" "curl -sIL https://$PORTAL/tel" eval 'order "$W/redirect.txt" "^HTTP/1\.1 30[1278]" "^HTTP/1\.1 200" && has "$W/redirect.txt" "^Location: https?://phones"'
task 13 home u-1 "File not found"
chk "fnf.txt: сначала отказал PHP, потом Nginx" "nope.php с fastcgi.conf и со snippets/fastcgi-php.conf" order "$W/fnf.txt" '^File not found' '404 Not Found'
chk "Настройка возвращена: страницу без файла отклоняет Nginx" "include snippets/fastcgi-php.conf; в location для .php, потом reload" eval 'page && get $PHONES /nope.php -kL | grep -q "<title>404"'
task 14 home u-1 "Новый сертификат, старый ответ"
chk "cert.txt: номера разные, потом одинаковые" "Функция nums после продления без команды и с командой" eval '[ -s "$W/cert.txt" ] && awk -F= "/serial=/ { n[++i] = \$2 } END { exit !(i >= 4 && n[1] != n[2] && n[i-1] == n[i] && n[i] != n[2]) }" "$W/cert.txt"'
chk "Команда после продления возвращена" "sudo ipa-getcert start-tracking -f $CRT -k $KEY -C 'systemctl reload nginx'" eval 'hook && same'
task 15 home u-1 "reload и restart с ошибкой"
chk "reload.txt: после reload сайт жив, после restart нет" "systemctl is-active и curl после каждой команды" eval 'order "$W/reload.txt" "^active" "^[[:space:]]*Phones" && order "$W/reload.txt" "^[[:space:]]*Phones" "^(failed|inactive)" && has "$W/reload.txt" "curl: \(7\)"'
chk "Файл возвращён, Nginx работает" "sudo nginx -t назовёт строку. Потом sudo systemctl start nginx" eval 'up && conf_ok && page && [ -s "$W/reload.txt" ]'
