# Занятие 17. Ansible и Git
need_sudo
MARK=/var/lib/lsa-labs
SSHF=/etc/ssh/sshd_config.d/30-office.conf
note()    { has "$W/failures.md" "$1"; }
inst()    { local p; for p in "$@"; do dpkg-query -W -f '${Status}\n' "$p" 2>/dev/null | grep -q 'ok installed' || return 1; done; }

if [ "$NODE" = u-1 ] || [ "$NODE" = u-2 ]; then
  EFF=$(sudo sshd -T 2>/dev/null)
  eff()   { grep -qix "$1" <<< "$EFF"; }
  num()   { awk -v k="$1" '$1 == k { print $2 }' <<< "$EFF"; }
  tries() { local n; n=$(num maxauthtries); [ -n "$n" ] && [ "$n" -ge 2 ] && [ "$n" -le 5 ]; }
  # файл на месте, sshd с ним согласен, вход по-прежнему только по ключам
  sshok() { sudo test -s $SSHF && sudo sshd -t && tries && eff 'passwordauthentication no' && eff 'permitrootlogin no'; }
  # sshd -T читает файлы, а не службу: служба должна быть перечитана после последней правки
  fresh() { local f t r; sudo test -s $SSHF || return
    f=$(sudo sh -c 'stat -c %Y /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf' | sort -n | tail -n 1) && [ -n "$f" ] || return
    t=$(date -d "$(systemctl show ssh -P ActiveEnterTimestamp)" +%s) || return
    r=$(sudo journalctl -u ssh -b --no-pager -o short-unix -g '^Received SIGHUP' | awk '{ sub(/\..*/, "", $1); r = $1 } END { print r + 0 }')
    [ "$t" -ge "$f" ] || [ "$r" -ge "$f" ]; }
  # Fail2Ban пропускает оба адреса: спрашиваем саму службу
  ban()   { local l; l=$(sudo fail2ban-client get sshd ignoreip | grep -oE '[0-9]+\.[0-9.]+(/[0-9]+)?'); grep -qxF 192.168.83.0/24 <<< "$l" || { grep -qxE '192\.168\.83\.1(/32)?' <<< "$l" && grep -qxE '192\.168\.83\.13(/32)?' <<< "$l"; }; }
  # правки руками были, и после них настройки снова такие, как в плейбуке
  back()  { [ -s $MARK/17-7 ] && sshok && [ "$(sudo stat -c %Y $SSHF)" -ge "$(cat $MARK/17-7)" ] && inst tree && { [ "$NODE" = u-2 ] || ban; }; }
fi

if [ "$NODE" = u-3 ]; then
  D="$HOME/ansible" PB="$HOME/ansible/office.yml"
  ans()    { ( cd "$D" && ANSIBLE_NOCOLOR=1 ANSIBLE_HOST_KEY_CHECKING=True timeout 60 "$@" ); }
  g()      { git -C "$D" "$@"; }
  # ответили оба сервера
  pong()   { [ "$(ans ansible servers -m ping | grep -c 'SUCCESS')" -ge 2 ]; }
  # оба сервера в списке, u-4 - нет
  only12() { local l; l=$(ans ansible-inventory --list) && jq -e '[._meta.hostvars // {} | to_entries[] | "\(.key) \(.value.ansible_host // "")"] + [.. | .hosts? // empty | arrays | .[]] | (any(test("u-1|\\.11"))) and (any(test("u-2|\\.12"))) and (any(test("u-4|\\.14")) | not)' <<< "$l"; }
  syntax() { [ -s "$PB" ] && ans ansible-playbook office.yml --syntax-check; }
  # у задачи с настройками SSH есть validate, и каждый notify попадает в существующий обработчик
  wired()  { python3 - "$PB" <<'PY'
import sys, yaml
class L(yaml.SafeLoader): pass
L.add_multi_constructor('!', lambda l, s, n: None)
plays = yaml.load(open(sys.argv[1], encoding='utf-8'), L)
lst = lambda x: x if isinstance(x, list) else [x]
val = seen = False
def walk(ts):
    for t in ts or []:
        yield t
        for k in ('block', 'rescue', 'always'):
            yield from walk(t.get(k))
for p in plays:
    names = set()
    for h in p.get('handlers') or []:
        names |= {h.get('name')} | set(lst(h.get('listen') or []))
    for t in walk((p.get('pre_tasks') or []) + (p.get('tasks') or [])):
        s = str({k: v for k, v in t.items()})
        if 'sshd_config.d' in s:
            seen = True
            val = val or 'validate' in s
            if not t.get('notify'): sys.exit(1)
        for n in lst(t.get('notify') or []):
            if n not in names: sys.exit(1)
sys.exit(0 if val and seen else 1)
PY
  }
  # итоги запусков в файле $1: по строке на запуск, вид «u-1=3 u-2=0» (сколько изменено) или «u-2=!» (ошибка)
  recaps() { [ -s "$1" ] && awk '/^PLAY RECAP/ { if (l != "") print l; l = ""; r = 1; next } r && / ok=[0-9]/ { match($0, /changed=[0-9]+/); c = substr($0, RSTART + 8, RLENGTH - 8); if ($0 !~ /unreachable=0/ || $0 !~ /failed=0/) c = "!"; l = l $1 "=" c " " ; next } r && NF { r = 0 } END { if (l != "") print l }' "$1"; }
  bothzero() { grep -qE '^[^ ]+=0 [^ ]+=0 $'; }
  # сначала один сервер, потом оба
  one2all()  { recaps "$W/first.txt" | awk 'NF == 1 && /=[1-9]/ { a = 1 } a && NF >= 2 && !/!/ { ok = 1 } END { exit !ok }'; }
  repeated() { recaps "$W/repeat.txt" | head -n 1 | bothzero && recaps "$W/repeat.txt" | tail -n 1 | bothzero; }
  newvalue() { has "$W/repeat.txt" '^\+LoginGraceTime +30' && has "$W/repeat.txt" '^-LoginGraceTime' && recaps "$W/repeat.txt" | grep -q '=[1-9]'; }
  drifted()  { has "$W/drift.txt" '^-MaxAuthTries 50' && has "$W/drift.txt" '^\+ignoreip' && recaps "$W/drift.txt" | head -n 1 | grep -qE '=[1-9][0-9]* [^ ]+=[1-9]' && recaps "$W/drift.txt" | tail -n 1 | bothzero; }
  # на серверах лежит ровно то, что в проекте
  same()     { local s n; [ -s "$D/files/30-office.conf" ] || return; s=$(sha256sum < "$D/files/30-office.conf" | cut -c1-64); n=$(ans ansible servers -a "sha256sum $SSHF" | grep -c "^$s"); [ "$n" -ge 2 ]; }
  commits()  { [ "$(g rev-list --count HEAD)" -ge "$1" ]; }
  tracked()  { local f; for f in ansible.cfg inventory.ini office.yml files/30-office.conf; do g ls-files --error-unmatch "$f" || return 1; done; }
  clean()    { commits 1 && [ -z "$(g status --porcelain)" ]; }
  author()   { [ -n "$(g config user.name)" ] && [ -n "$(g config user.email)" ]; }
  # пароль become ни в файлах, ни в истории, ни в настройках рядом. Зашифрованный vault - можно
  nosecret() { [ -s "$PB" ] && commits 1 || return
    local re='(ansible_)?(become|sudo|ssh)_?(pass|password)["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?[^[:space:]"'\''!{$]|ansible_password["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?[^[:space:]"'\''!{$]'
    ! g log --all -p --format= | grep -qiE "^[+-].*($re)" && ! grep -rqiE --exclude-dir=.git "$re" "$D" && ! has "$HOME/.ansible.cfg" "$re" &&
      ! grep -qE '^[^#]*(echo|printf|<<<)[^#]*(become-pass|BECOME_PASS)|ANSIBLE_BECOME_PASS(WORD)?=[^[:space:]]' "$HOME/.bash_history" "$HOME/.bashrc" "$HOME/.profile"; }
  typo()     { commits 2 && grep -qE '^ *- *"?lsof' "$PB" && ! g log --format=%s | grep -q 'Програмы'; }
  # старт поломки 9 - предок нынешнего коммита, три коммита коллеги на месте
  OLD9=$(cut -d' ' -f2 $MARK/17-9 2>/dev/null)
  kept()     { [ -n "$OLD9" ] && g merge-base --is-ancestor "$OLD9" HEAD && [ "$(g log --format=%an "$OLD9..HEAD" | grep -c Коллега)" -ge 3 ]; }
  fixed()    { kept && clean && syntax && ! ans ansible-inventory --list | grep -q 2222 && pong; }
  useful()   { kept && grep -qE '^ *- *"?iotop-c' "$PB" && [ "$(ans ansible servers -m shell -a 'dpkg-query -W -f "\${Status}" iotop-c' | grep -c 'ok installed')" -ge 2 ]; }
  ignored()  { g ls-files --error-unmatch .gitignore && g check-ignore -q my-pass.txt && g check-ignore -q office.key; }
  pushed()   { local r; r=$(GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=5' g ls-remote "$(g remote | head -n 1)" HEAD "refs/heads/$(g branch --show-current)" | cut -f1 | tail -n 1); [ -n "$r" ] && [ "$r" = "$(g rev-parse HEAD)" ] && g remote -v | grep -qE 'u-2|\.12:'; }
  hidden()   { local f="$W/handler.txt"; has "$f" 'failed to validate' && has "$f" 'non-zero return code' && recaps "$f" | awk '/=!/ { n++; next } n >= 2 && /=0/ { ok = 1 } END { exit !ok }' && has "$f" 'CHANGED => \{|SIGHUP|RUNNING HANDLER'; }
  restored() { [ -s "$W/handler.txt" ] && clean && ! grep -q 'bin/false' "$PB" && same; }
fi

task 1 class u-3 "Список серверов"
chk "Ansible достучался до обоих серверов" "Работайте в ~/ansible. ansible servers -m ping | tee ~/labs/17/ping.txt" eval 'has "$W/ping.txt" pong && pong'
chk "В инвентаре u-1 и u-2, а u-4 нет" "ansible-inventory --graph" only12

task 2 class u-3 "Одна команда на всех серверах"
chk "В all.txt ответы обоих серверов" "uptime и df -h / через ansible servers -a" eval '[ "$(grep -c "load average" "$W/all.txt")" -ge 2 ] && [ "$(grep -c "/dev/" "$W/all.txt")" -ge 2 ]'
chk "Без пароля sudo отказал, с ключом -K ответил root" "Ключ -b, потом -b -K; команда whoami" eval 'has "$W/all.txt" "authentication is required|[Pp]assword" && [ "$(grep -cx root "$W/all.txt")" -ge 2 ]'

task 3 class u-3 "Первый плейбук"
chk "Плейбук без синтаксических ошибок" "ansible-playbook office.yml --syntax-check в ~/ansible" syntax
chk "Файл SSH проверяется до замены, обработчик найдётся" "У задачи нужны validate и notify; имя в notify - буква в букву как у обработчика" wired
chk "В check.txt видно, что изменится" "Ключи --check --diff -K" eval 'has "$W/check.txt" "^\+MaxAuthTries" && recaps "$W/check.txt" | grep -q "=[1-9]"'

for n in u-1 u-2; do
  task 4 class $n "Настройки из плейбука на $n"
  chk "Программы ncdu и tree стоят" "Плейбук запускали без --check? Что в итоговой строке для $n?" inst ncdu tree
  chk "Настройки SSH из плейбука действуют, вход только по ключам" "sudo sshd -t; sudo sshd -T | grep maxauthtries. Файл: $SSHF" sshok
  chk "SSH перечитал настройки" "Сработал ли обработчик? Перечитать самим: sudo systemctl reload ssh" fresh
done
task 4 class u-3 "Сначала один сервер, потом все"
chk "В first.txt запуск на одном сервере, потом на всех" "Ключ --limit, затем тот же запуск без него; второй раз tee -a" one2all

for n in u-1 u-2; do
  task 5 class $n "Новое значение на $n"
  chk "На вход даётся 30 секунд" "Меняем files/30-office.conf на u-3 и запускаем плейбук" eval 'sudo test -s $SSHF && [ "$(num logingracetime)" = 30 ]'
done
task 5 class u-3 "Второй запуск и новое значение"
chk "Повтор ничего не изменил, последний запуск - тоже" "Первый и последний запуск в repeat.txt: changed=0 на обоих серверах" repeated
chk "В repeat.txt разница перед правкой" "Ключи --check --diff после замены LoginGraceTime" newvalue

task 6 class u-1 "Fail2Ban не блокирует u-3"
chk "Служба пропускает ПК и u-3" "sudo fail2ban-client get sshd ignoreip" ban
task 6 class u-3 "Проверка исключения"
chk "Неудачные входы были, а u-1 всё равно пускает" "В ban.txt нужны отказы nosuch и последняя строка u-1" eval '[ "$(grep -c "Permission denied" "$W/ban.txt")" -ge 3 ] && tail -n 1 "$W/ban.txt" | grep -qx u-1'
chk "Правку сделал плейбук" "Второй раздел в office.yml: группа gateway, адрес 192.168.83.13" eval 'grep -v "^ *#" "$PB" | grep -qE "192\.168\.83\.(13|0/24)"'

for n in u-1 u-2; do
  task 7 class $n "Правки руками на $n"
  chk "Правки были, и плейбук их вернул" "sudo ~/lsa-labs/files/17/break.sh 7 на $n, потом плейбук на u-3" back
done
task 7 class u-3 "Кто-то поправил руками"
chk "В drift.txt разница, возврат и повтор с changed=0" "Сначала --check --diff, потом запуск, потом повтор; всё в один файл" drifted
chk "В failures.md есть отличия u-1" "Какие две настройки поменяли на u-1? ~/labs/17/failures.md" eval 'note "MaxAuthTries|попыт" && note "[Ii]gnoreip|[Ff]ail2[Bb]an"'
chk "В failures.md есть отличия u-2" "Чего не стало на u-2?" eval 'note "tree" && note "30-office|LoginGraceTime|настро"'

task 8 class u-3 "Плейбук в Git"
chk "Все файлы проекта в репозитории, автор указан" "git ls-files в ~/ansible; git config user.name" eval 'tracked && author'
chk "Коммитов не меньше двух, опечатка исправлена" "git log --oneline; последний коммит правит git commit --amend" typo
chk "Пароля нет ни в файлах, ни в истории" "Пароль вводим по запросу -K. Ищите: git log -p | grep -i pass" nosecret

for n in u-1 u-2; do
  task 9 class $n "Программа коллеги на $n"
  chk "Программа из полезного коммита стоит" "Полезный коммит оставляем и применяем плейбук" inst iotop-c
done
task 9 class u-3 "Откатить ошибку"
chk "Плохие коммиты отменены, история цела, плейбук исправен" "git revert, а не reset; потом git status и ansible servers -m ping" fixed
chk "Полезный коммит остался и применён" "iotop-c есть в office.yml и на обоих серверах" useful
chk "На серверах ровно то, что в проекте" "Запустите плейбук ещё раз: ansible-playbook office.yml -K" eval 'kept && same'
chk "В failures.md есть запись об отступе" "Что было не так в office.yml?" note '[Оо]тступ|YAML|yaml|пробел'
chk "В failures.md есть запись о порте" "Куда пытался зайти Ansible?" note '2222|[Пп]орт'

task 11 home u-3 "Секрет в истории"
chk "Токен нашёлся в истории после удаления" "В leak.txt: git ls-files, git log -S, git show" eval 'has "$W/leak.txt" "token = Lab17-Leak-1" && has "$W/leak.txt" "^[0-9a-f]{7,} "'
chk "Учебного репозитория больше нет" "rm -rf ~/play" eval '[ -s "$W/leak.txt" ] && [ ! -e ~/play ]'
chk "В рабочем репозитории есть .gitignore для секретов" "Проверка: git check-ignore -v vault-pass.txt. Файл .gitignore тоже в коммит" ignored

task 12 home u-2 "Общий репозиторий"
chk "Голый репозиторий с историей, посторонним закрыт" "git init --bare в /srv/git, потом git push с u-3" eval '[ "$(git -C /srv/git/ansible.git rev-parse --is-bare-repository)" = true ] && [ "$(git -C /srv/git/ansible.git rev-list --count --all)" -ge 2 ] && { [ -z "$(sudo find /srv/git -maxdepth 0 -perm /007)" ] || [ -z "$(sudo find /srv/git/ansible.git -maxdepth 0 -perm /007)" ]; }'
task 12 home u-3 "Копия репозитория"
chk "Все коммиты отправлены на u-2" "git status -sb; git push" pushed
chk "Копия совпала, лишняя папка убрана" "clone.txt и rm -rf ~/clone" eval 'has "$W/clone.txt" "копия совпала" && [ ! -e ~/clone ]'

task 13 home u-3 "Две ошибки, которые прячутся"
chk "В handler.txt отказ проверки, падение и зелёный повтор" "Три запуска с --limit u-2 и команда reload, всё в один файл" hidden
chk "Прежние настройки вернулись, репозиторий чистый" "git restore files office.yml, потом плейбук" restored

task 14 star u-2 "Было на Bash, стало на Ansible"
chk "Скрипт: проба, правка, повтор и отказ" "bash.txt: четыре запуска sshd-set" eval 'has "$W/bash.txt" "ничего не изменено" && has "$W/bash.txt" "применено" && has "$W/bash.txt" "уже так" && has "$W/bash.txt" "код [1-9]"'
chk "Файл скрипта из настроек убран" "sudo rm /etc/ssh/sshd_config.d/90-bash.conf" eval '[ -s "$W/bash.txt" ] && ! sudo test -e /etc/ssh/sshd_config.d/90-bash.conf'
