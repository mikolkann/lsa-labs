#!/usr/bin/env bash
# Проверка заданий курса «Linux: администрирование на Ubuntu».
#   ./check.sh 1         всё занятие 1 на этой ВМ
#   ./check.sh 1 home    только домашние задания
#   ./check.sh 1 7       только задание 7
# Скрипт только смотрит и ничего не исправляет. Запускать от localadmin, без sudo.
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 2
. ./lib.sh

usage() { sed -n '3,5s/^# *//p' check.sh; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
[[ "$1" =~ ^[0-9]{1,2}$ ]] || usage
L=$(printf '%02d' "$((10#$1))")
[ -f "checks/$L.sh" ] || { echo "Для занятия $1 проверок пока нет. Обновите репу: git pull"; exit 2; }
ONLY=${2:-all}
[[ "$ONLY" =~ ^(all|class|home|[0-9]{1,2})$ ]] || usage
[ "$(id -u)" -ne 0 ] || { echo "Запустите без sudo: ./check.sh $1"; exit 2; }

W="$HOME/labs/$L"
printf '%sЗанятие %s%s   ВМ %s   %s\n' "$B" "$((10#$L))" "$N" "$NODE" "$(date '+%F %H:%M')"
. "./checks/$L.sh"

echo
if [ "$MAX" -eq 0 ] && [ "$STARS" -eq 1 ]; then
  echo "Задание по желанию, на итог не влияет."
elif [ "$MAX" -eq 0 ]; then
  echo "На $NODE проверять нечего."
else
  echo "${B}Готово на $NODE: $GOT из $MAX${N}"
fi
[ -z "$OTHER" ] || printf 'Остальное проверьте на других ВМ:%s\n' "$OTHER"
[ "$GOT" -eq "$MAX" ] || { echo "Исправьте пункты с ✗ и запустите проверку ещё раз."; exit 1; }
