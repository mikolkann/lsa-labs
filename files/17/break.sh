#!/bin/bash
# Поломки к занятию 17. Запускать с sudo:
#   break.sh 7        правки руками для задания 7: на u-1 и на u-2
#   break.sh 9        коммиты коллеги для задания 9: на u-3
#   break.sh N off    убрать всё, что создала поломка
# Не читайте файл до решения: в нём ответы.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите с sudo" >&2; exit 1; }
N=${1:-} OFF=${2:-} MARK=/var/lib/lsa-labs NODE=$(hostname -s)
usage() { sed -n '2,5s/^# *//p' "$0"; exit 1; }
[ -z "$OFF" ] || [ "$OFF" = off ] || usage
cd /
mkdir -p "$MARK"
SSHF=/etc/ssh/sshd_config.d/30-office.conf JAIL=/etc/fail2ban/jail.local OLD=$MARK/17-7.d
has() { dpkg-query -W -f '${Status}' "$1" 2>/dev/null | grep -q 'ok installed'; }

case "$N" in
7)
  case "$NODE" in u-1|u-2) ;; *) echo "Эта поломка - для u-1 и u-2, а вы на $NODE" >&2; exit 1 ;; esac
  if [ "$OFF" = off ]; then
    if [ -d "$OLD" ]; then
      # возвращаем только то, что до сих пор испорчено: новые правки плейбука не трогаем
      if [ "$NODE" = u-1 ]; then
        ! grep -qxF 'MaxAuthTries 50' "$SSHF" || cp "$OLD/30-office.conf" "$SSHF"
        if ! grep -qE '^ignoreip.*192\.168\.83\.13' "$JAIL"; then sed -i -E '/^ignoreip/ s/$/ 192.168.83.13/' "$JAIL"; systemctl reload fail2ban; fi
      else
        [ -e "$SSHF" ] || cp -p "$OLD/30-office.conf" "$SSHF"
        has tree || DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get install -y -q tree > /dev/null
      fi
      sshd -t && systemctl reload ssh
      rm -rf "$OLD"
    fi
    rm -f "$MARK/17-7"
    echo "Убрано."; exit 0
  fi
  # вторая попытка подряд: поломка ещё на месте, а копия прежнего состояния уже снята
  if [ -s "$MARK/17-7" ] && [ -d "$OLD" ]; then
    if [ "$NODE" = u-1 ]; then
      if grep -qxF 'MaxAuthTries 50' "$SSHF" 2>/dev/null || ! grep -qE '^ignoreip.*192\.168\.83\.13' "$JAIL"; then again=1; fi
    elif [ ! -e "$SSHF" ] || ! has tree; then again=1
    fi
    [ -z "${again:-}" ] || { echo "Поломка уже запущена и ещё не исправлена: второй раз не нужно. Вернуть всё как было: break.sh 7 off"; exit 0; }
  fi
  [ -s "$SSHF" ] || { echo "Нет файла $SSHF: сначала задания 3 и 4, на обоих серверах" >&2; exit 1; }
  if [ "$NODE" = u-1 ]; then
    grep -qE '^ignoreip.*192\.168\.83\.13' "$JAIL" || { echo "В $JAIL нет адреса u-3: сначала задание 6" >&2; exit 1; }
  else
    has tree || { echo "Программы tree на u-2 нет: сначала задание 4" >&2; exit 1; }
  fi
  rm -rf "$OLD"; install -d -m 700 "$OLD"
  cp -p "$SSHF" "$OLD/"
  if [ "$NODE" = u-1 ]; then
    if grep -qi '^MaxAuthTries' "$SSHF"; then sed -i -E 's/^MaxAuthTries.*/MaxAuthTries 50/I' "$SSHF"; else echo 'MaxAuthTries 50' >> "$SSHF"; fi
    sed -i -E '/^ignoreip/ s/[ ,]*192\.168\.83\.13(\/32)?//' "$JAIL"
    systemctl reload fail2ban
  else
    rm "$SSHF"
    DEBIAN_FRONTEND=noninteractive dpkg --purge tree > /dev/null
  fi
  sshd -t && systemctl reload ssh
  date +%s > "$MARK/17-7"
  echo "Готово. Коллега всё «починил» и никому не сказал."
  ;;
9)
  [ "$NODE" = u-3 ] || { echo "Эта поломка - для u-3, а вы на $NODE" >&2; exit 1; }
  U=${SUDO_USER:-localadmin}; [ "$U" != root ] || U=localadmin
  H=$(getent passwd "$U" | cut -d: -f6) D=$(getent passwd "$U" | cut -d: -f6)/ansible
  as() { runuser -u "$U" -- env HOME="$H" "$@"; }
  g()  { as git -C "$D" "$@"; }
  if [ "$OFF" = off ]; then
    if [ -s "$MARK/17-9" ]; then
      old=$(cut -d' ' -f2 "$MARK/17-9")
      now=$(g rev-parse HEAD)
      if [ -n "$(g status --porcelain --untracked-files=no)" ]; then
        f="$H/ansible-$(date +%H%M%S).diff"; g diff HEAD | as tee "$f" > /dev/null
        echo "Незаписанные правки сохранены в $f"
      fi
      g reset -q --hard "$old"
      echo "Репозиторий снова как до поломки. То, что было сейчас, - в коммите $(cut -c1-7 <<< "$now")"
    fi
    rm -f "$MARK/17-9"
    echo "Убрано."; exit 0
  fi
  g rev-parse -q --verify HEAD > /dev/null 2>&1 || { echo "В $D нет репозитория с коммитом: сначала задание 8" >&2; exit 1; }
  [ -z "$(g status --porcelain --untracked-files=no)" ] || { echo "В $D есть незаписанные правки: git status, потом git commit" >&2; exit 1; }
  if [ -s "$MARK/17-9" ] && [ "$(g log --format=%an "$(cut -d' ' -f2 "$MARK/17-9")..HEAD" 2>/dev/null | grep -c Коллега)" -ge 3 ]; then
    echo "Поломка уже была, второй раз не нужно. Начать заново: break.sh 9 off"; exit 0
  fi
  cd "$D"
  { grep -qE '^ +- +tree *$' office.yml && grep -qE '^u-2( |$)' inventory.ini && grep -qE '^ +notify:' office.yml; } ||
    { echo "office.yml или inventory.ini не как в лабе: нужны строки «- tree», «notify:» и «u-2»" >&2; exit 1; }
  as ansible-playbook office.yml --syntax-check > /dev/null 2>&1 || { echo "Плейбук уже с ошибкой: ansible-playbook office.yml --syntax-check" >&2; exit 1; }
  old=$(g rev-parse HEAD)
  c()  { g -c user.name='Коллега' -c user.email=kollega@office.internal commit -q -m "$1" -- "$2"; }
  as sed -i -E '0,/^( +)- +tree *$/s//\1- tree\n\1- iotop-c/' office.yml
  c 'Программы: iotop-c, видно, кто грузит диск' office.yml
  as sed -i -E '0,/^u-2( .*)?$/s//u-2 ansible_port=2222/' inventory.ini
  c 'Инвентарь: порт для u-2' inventory.ini
  as sed -i -E '0,/^( +) notify:/s//\1notify:/' office.yml
  c 'Плейбук: выровнял отступы' office.yml
  echo "$(date +%s) $old" > "$MARK/17-9"
  echo "Готово. Коллега сделал три коммита и ушёл домой."
  ;;
*) usage ;;
esac
