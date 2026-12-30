#!/bin/bash
# Поломки к занятию 11. Запускать на u-2 с sudo:
#   break.sh 9        сломать для задания 9
#   break.sh 9 off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы. Вход localadmin поломка не трогает.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs CONF=/etc/sssd/conf.d/50-speed.conf
usage() { sed -n '2,4s/^# *//p' "$0"; exit 1; }
[ "$(hostname -s)" = u-2 ] || { echo "Эти поломки - для u-2, а вы на $(hostname -s)" >&2; exit 1; }

[ -z "$OFF" ] || [ "$OFF" = off ] || usage
case "$N$OFF" in
  9) [ -s /etc/sssd/sssd.conf ] && systemctl -q is-active sssd || { echo "Сначала сделайте задание 2: u-2 не в домене или SSSD не работает" >&2; exit 1; }
     printf '# faster logins\n[domain/corp.internal]\nentry_cache_timeout = 14400\n' > "$CONF"
     chown root:root "$CONF"; chmod 644 "$CONF"
     systemctl restart sssd 2> /dev/null || true
     mkdir -p "$MARK"; date +%s > "$MARK/11-9"
     echo "Готово. Коллега ускорил вход и ушёл домой." ;;
  9off) rm -f "$CONF" "$MARK/11-9"; systemctl reset-failed sssd 2> /dev/null || true; systemctl restart sssd
     echo "Убрано." ;;
  *) usage ;;
esac
