#!/bin/bash
# Приёмка офиса глазами сотрудника. Запускать на u-3 от localadmin, без sudo.
# Идёт снизу вверх: сеть, имена, вход, файлы, сайты. Первый FAIL сверху - ближе всего к причине.
# Только смотрит. Закрыто ли лишнее, скрипт не проверяет: это работа администратора.
[ "$(hostname -s)" = u-3 ] || { echo "Запускать на u-3, а вы на $(hostname -s)" >&2; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "Запустите без sudo" >&2; exit 2; }
export LC_ALL=C.UTF-8
ok=0 bad=0
# t СЛОЙ "что проверяем" команда - FAIL печатает последнюю строку ответа
t() {
  local layer=$1 what=$2 out; shift 2
  if out=$("$@" 2>&1 < /dev/null); then ok=$((ok + 1)); printf 'OK    %-6s %s\n' "$layer" "$what"
  else bad=$((bad + 1)); printf 'FAIL  %-6s %s -- %s\n' "$layer" "$what" "$(tail -n 1 <<< "$out" | cut -c1-90)"; fi
}
ANNA=(timeout 20 ssh -i "$HOME/.ssh/anna_ed25519" -o BatchMode=yes -o ConnectTimeout=5)
address() { ip -4 -br addr show eth2 | grep -F 10.20.0.13/ || { ip -4 -br addr show eth2; return 1; }; }
gateway() { ping -c 1 -W 2 10.20.0.1 && ip route get 1.1.1.1 | grep -F 'via 10.20.0.1'; }
name()    { local a; a=$(dig +short +time=2 +tries=1 "$1" | tail -n 1); [ "$a" = "$2" ] || { dig +time=2 +tries=1 "$1" | grep -oE 'status: [A-Z]+|no servers could be reached'; return 1; }; }
site()    { local c; c=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$1") || return; [ "$c" = 200 ] || { echo "код ответа $c"; return 1; }; }
files()   { "${ANNA[@]}" anna@u-3 'f=/srv/team/.accept.$$; echo ok > $f && rm $f'; }
phone()   { local p; p=$(curl -sS -m 10 https://phones.office.internal/) || return; grep -q 'anna.*101' <<< "$p" || { grep . <<< "$p" | tail -n 1; return 1; }; }
login()   { "${ANNA[@]}" anna@u-3 true && "${ANNA[@]}" anna@u-2 true; }
zabbix()  { curl -sS -m 10 -o /dev/null -w '%{http_code}' http://192.168.83.14:8080/ | grep -x 200; }

resolvectl flush-caches   # иначе u-3 ответит из памяти, и поломку DNS не видно до пяти минут
echo "Приёмка $(date '+%F %T')"
t NET   'у компьютера свой адрес в офисе, 10.20.0.13'       address
t NET   'шлюз отвечает, интернет идёт через него'            gateway
t DNS   'portal.office.internal -> 10.20.0.1'                name portal.office.internal 10.20.0.1
t DNS   'ipa.corp.internal -> 192.168.83.14'                 name ipa.corp.internal 192.168.83.14
t DNS   'имена из интернета находятся'                       getent ahostsv4 example.org
t NET   'сайт в интернете открывается'                       site https://example.org
t LOGIN 'anna входит на u-3 и u-2'                           login
t FILES 'anna пишет в общую папку'                           files
t WEB   'портал: HTTPS, сертификат верный'                   site https://portal.office.internal/
t WEB   'справочник показывает телефоны'                     phone
t MON   'Zabbix открывается'                                 zabbix
echo "итог: OK $ok, FAIL $bad"
[ "$bad" -eq 0 ]
