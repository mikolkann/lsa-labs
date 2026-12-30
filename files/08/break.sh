#!/bin/bash
# Поломки к занятию 8. Запускать с sudo:
#   break.sh N        сломать для задания N
#   break.sh N off    убрать всё, что создала поломка N
# Не читайте файл до решения: в нём ответы. Сеть, по которой вы вошли, поломки не трогают.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs NFT=/etc/nftables.conf SYS=/etc/sysctl.d/99-security.conf
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
node() { [ "$(hostname -s)" = "$1" ] || { echo "Эта поломка - для $1, а вы на $(hostname -s)" >&2; exit 1; }; }
mark() { mkdir -p "$MARK"; date +%s > "$MARK/08-$N"; }
drop_mtu() {
  systemctl stop lab08-web 2> /dev/null || true
  local n; for n in client rtr server; do ip netns del $n 2> /dev/null || true; done
  rm -rf /srv/lab08
}

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  7) node u-2
     nft 'destroy table inet lab08; table inet lab08 { chain input { type filter hook input priority filter; tcp dport 8082 drop; }; }'
     mark; echo "Готово. Проверяйте порты 8080, 8081 и 8082 на 10.20.0.12." ;;
  7off) node u-2
     nft destroy table inet lab08; rm -f "$MARK/08-7"; echo "Убрано." ;;
  8) node u-1
     nft 'destroy table ip lab08; table ip lab08 { chain output { type filter hook output priority filter; icmp type time-exceeded drop; }; }'
     mark; echo "Готово. Посмотрите путь с u-3 ещё раз." ;;
  8off) node u-1
     nft destroy table ip lab08; rm -f "$MARK/08-8"; echo "Убрано." ;;
  9) node u-1
     grep -q 'dnat to 10\.20\.0\.12' "$NFT" || { echo "Сначала сделайте задания 4-6: нет проброса в $NFT" >&2; exit 1; }
     sed -i 's/dnat to 10\.20\.0\.12\b/dnat to 10.20.0.21/' "$NFT"
     systemctl reload nftables
     cat > "$SYS" <<'E9'
# Security hardening, audit 12/2026
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.ip_forward = 0
E9
     sysctl -q --system
     mark; echo "Готово. Ночью кто-то навёл порядок на шлюзе." ;;
  9off) node u-1
     sed -i 's/dnat to 10\.20\.0\.21\b/dnat to 10.20.0.12/' "$NFT"
     rm -f "$SYS" "$MARK/08-9"; sysctl -q --system; systemctl reload nftables; echo "Убрано." ;;
  13) node u-3
     drop_mtu
     mkdir -p /srv/lab08; echo hello > /srv/lab08/small.txt; head -c 200000 /dev/urandom > /srv/lab08/big.bin
     for n in client rtr server; do ip netns add $n; ip -n $n link set lo up; done
     ip link add c0 netns client type veth peer name r0 netns rtr
     ip link add s0 netns server type veth peer name r1 netns rtr
     ip -n client addr add 10.99.1.2/24 dev c0; ip -n rtr addr add 10.99.1.1/24 dev r0
     ip -n server addr add 10.99.2.2/24 dev s0; ip -n rtr addr add 10.99.2.1/24 dev r1
     ip -n client link set c0 up; ip -n server link set s0 up
     ip -n rtr link set r0 up; ip -n rtr link set r1 up; ip -n rtr link set r0 mtu 1200
     ip -n client route add default via 10.99.1.1; ip -n server route add default via 10.99.2.1
     ip netns exec rtr sysctl -qw net.ipv4.ip_forward=1
     ip netns exec rtr nft 'table inet fw { chain output { type filter hook output priority filter; icmp type destination-unreachable drop; }; }'
     systemd-run -q --unit=lab08-web -p NetworkNamespacePath=/run/netns/server \
       /usr/bin/python3 -m http.server 80 --bind 10.99.2.2 --directory /srv/lab08
     sleep 1
     mark; echo "Готово. На u-3 три «компьютера»: client 10.99.1.2, rtr и server 10.99.2.2." ;;
  13off) node u-3
     drop_mtu; rm -f "$MARK/08-13"; echo "Убрано." ;;
  *) usage ;;
esac
