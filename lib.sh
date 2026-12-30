# lib.sh - общие функции проверок. Сам по себе не запускается.
export LC_ALL=C.UTF-8
NODE=$(hostname -s)
GOT=0; MAX=0; STARS=0; SKIP=1; KIND=class; OTHER=
if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'; else G=; R=; Y=; B=; N=; fi

# task НОМЕР class|home|star ВМ "название" - дальше идут проверки этого задания
task() {
  local num=$1 kind=$2 node=$3 name=$4 label
  KIND=$kind; SKIP=1
  case "$ONLY" in
    all) ;;
    class) [ "$kind" = class ] || return ;;
    home)  [ "$kind" != class ] || return ;;
    *)     [ "$((10#$ONLY))" -eq "$num" ] || return ;;
  esac
  if [ "$node" != "$NODE" ]; then OTHER+=$'\n'"  задание $num - $node"; return; fi
  SKIP=0
  case "$kind" in home) label=' (дома)' ;; star) label=' ★' ;; *) label= ;; esac
  printf '\n%s%s. %s%s%s\n' "$B" "$num" "$name" "$label" "$N"
}

# chk "что проверяем" "подсказка" команда [аргументы...]
chk() {
  local what=$1 hint=$2; shift 2
  [ "$SKIP" -eq 0 ] || return 0
  if [ "$KIND" = star ]; then
    STARS=1
    if "$@" >/dev/null 2>&1 </dev/null; then printf '  %s★ %s%s\n' "$G" "$what" "$N"
    else printf '  %s☆ %s%s (по желанию)\n      %s\n' "$Y" "$what" "$N" "$hint"; fi
    return 0
  fi
  MAX=$((MAX + 1))
  if "$@" >/dev/null 2>&1 </dev/null; then
    GOT=$((GOT + 1)); printf '  %s✓%s %s\n' "$G" "$N" "$what"
  else
    printf '  %s✗ %s%s\n      %s\n' "$R" "$what" "$N" "$hint"
  fi
  return 0
}

need_sudo() {
  sudo -n true 2>/dev/null && return
  echo "Часть проверок требует sudo: система спросит ваш пароль."
  sudo -v || { echo "Без sudo это занятие не проверить."; exit 2; }
}
has()  { [ -s "$1" ] && grep -qE -- "$2" "$1"; }   # файл содержит шаблон
no()   { ! "$@"; }                                 # условие не выполняется
mode() { [ "$(sudo stat -c '%a %U' "$1")" = "$2" ]; }
