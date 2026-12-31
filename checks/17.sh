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
  # файл настроек меняет только root, лишних битов в правах нет
  fmode() { case "$(sudo stat -c '%a %U' $SSHF 2>/dev/null)" in '644 root'|'640 root'|'600 root'|'444 root'|'440 root'|'400 root') ;; *) return 1 ;; esac; }
  # sshd -T читает файлы, а не службу: служба должна быть перечитана после последней правки
  fresh() { local f t r; sudo test -s $SSHF || return
    f=$(sudo sh -c 'stat -c %Y /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf' | sort -n | tail -n 1) && [ -n "$f" ] || return
    t=$(date -d "$(systemctl show ssh -P ActiveEnterTimestamp)" +%s) || return
    r=$(sudo journalctl -u ssh -b --no-pager -o short-unix -g '^Received SIGHUP' | awk '{ sub(/\..*/, "", $1); r = $1 } END { print r + 0 }')
    [ "$t" -ge "$f" ] || [ "$r" -ge "$f" ]; }
  # Fail2Ban пропускает оба адреса: спрашиваем саму службу
  IGN=; [ "$NODE" != u-1 ] || IGN=$(sudo fail2ban-client get sshd ignoreip 2>/dev/null | grep -oE '[0-9]+\.[0-9.]+(/[0-9]+)?')
  ban()   { grep -qxF 192.168.83.0/24 <<< "$IGN" || { grep -qxE '192\.168\.83\.1(/32)?' <<< "$IGN" && grep -qxE '192\.168\.83\.13(/32)?' <<< "$IGN"; }; }
  # исключения - отдельные адреса. Целая сеть, кроме сети стенда, - это уже выключенная защита
  # 0.0.0.0/0 служба показывает как 0.0.0.0
  narrow() { [ -n "$IGN" ] && ! grep -vE '^127\.|^192\.168\.83\.0/24$|/32$' <<< "$IGN" | grep -qE '/|^0\.0\.0\.0$'; }
  # остальное в jail.local осталось как после занятия 10
  jail10() { systemctl -q is-enabled fail2ban && [ "$(sudo fail2ban-client get sshd maxretry)" = 3 ] && sudo fail2ban-client status sshd | grep -q 'Currently banned'; }
  # правки руками были, и после них настройки снова такие, как в плейбуке
  back()  { [ -s $MARK/17-7 ] && sshok && [ "$(sudo stat -c %Y $SSHF)" -ge "$(cat $MARK/17-7)" ] && inst tree && { [ "$NODE" = u-2 ] || ban; }; }
fi

if [ "$NODE" = u-3 ]; then
  D="$HOME/ansible" PB="$HOME/ansible/office.yml"
  ans()    { ( cd "$D" && ANSIBLE_NOCOLOR=1 ANSIBLE_HOST_KEY_CHECKING=True timeout 60 "$@" ); }
  g()      { git -C "$D" "$@"; }
  # ответили оба сервера
  PONG= NAMES= DRY=
  pong()   { [ -n "$PONG" ] || PONG=$(ans ansible servers -m ping | grep -c 'SUCCESS'); [ "$PONG" -ge 2 ]; }
  # как машины из инвентаря называют себя сами: строки «имя-в-инвентаре имя-машины»
  names()  { [ -n "$NAMES" ] || NAMES=$(ans ansible all -a 'hostname -s' 2>&1 | awk '/ \| (UNREACHABLE|FAILED)/ { print $1, "!" } / \| CHANGED \| rc=0 >>$/ { h = $1; if ((getline n) > 0) print h, n }'); printf '%s\n' "$NAMES"; }
  # в инвентаре ровно два сервера: ни u-4, ни u-3, ни localhost, ни машины, которая не отвечает.
  # Имя в инвентаре может быть любым: псевдоним из ~/.ssh/config или адрес
  exact()  { [ "$(names | cut -d' ' -f2 | sort | xargs)" = 'u-1 u-2' ]; }
  # проверку ключей серверов не отключали
  keys()   { pong && ! ( cd "$D" && ansible-config dump --only-changed 2>/dev/null | grep -qE '^HOST_KEY_CHECKING.*= *False' ) &&
    ! grep -rqiE --exclude-dir=.git '^[^#;]*(StrictHostKeyChecking[= ]*(no|off)|UserKnownHostsFile[= ]*/dev/null)' "$D" &&
    ! grep -qiE '^[^#]*ANSIBLE_HOST_KEY_CHECKING=["'\'']?(false|no|0)' "$HOME/.bashrc" "$HOME/.profile"; }
  # без пароля root на серверах не получить: ни правила NOPASSWD, ни пароля, записанного в настройки
  nopw()   { pong && ! ans ansible all -b -a 'id -u' 2>&1 | grep -qx 0; }
  syntax() { [ -s "$PB" ] && ans ansible-playbook office.yml --syntax-check; }
  # разбор плейбука: wired - у задачи с настройками SSH есть validate, и каждый notify попадает в существующий обработчик;
  # honest - ошибки не спрятаны; plain - нет действий, которые выполняются при каждом запуске;
  # f2b - печатает номера разделов, которые правят Fail2Ban
  pb()     { [ -s "$PB" ] && python3 - "$PB" "$1" <<'PY'
import sys, yaml
class L(yaml.SafeLoader): pass
L.add_multi_constructor('!', lambda l, s, n: None)
plays = yaml.load(open(sys.argv[1], encoding='utf-8'), L)
mode = sys.argv[2]
if not isinstance(plays, list) or not all(isinstance(p, dict) for p in plays): sys.exit(1)
lst = lambda x: x if isinstance(x, list) else [x]
yes = lambda v: v is True or str(v).strip().lower() in ('true', 'yes', 'on', '1')
no = lambda v: v is False or str(v).strip().lower() in ('false', 'no', 'off', '0')
def walk(ts):
    for t in ts or []:
        if not isinstance(t, dict): continue
        yield t
        for k in ('block', 'rescue', 'always'):
            yield from walk(t.get(k))
tasks = lambda p: walk((p.get('pre_tasks') or []) + (p.get('tasks') or []) + (p.get('post_tasks') or []))
if mode == 'wired':
    val = seen = False
    for p in plays:
        names = set()
        for h in p.get('handlers') or []:
            names |= {h.get('name')} | set(lst(h.get('listen') or []))
        for t in tasks(p):
            s = str({k: v for k, v in t.items()})
            if 'sshd_config.d' in s:
                seen = True
                val = val or 'validate' in s
                if not t.get('notify'): sys.exit(1)
            for n in lst(t.get('notify') or []):
                if n not in names: sys.exit(1)
    sys.exit(0 if val and seen else 1)
if mode == 'honest':
    for p in plays:
        for t in [p] + list(tasks(p)) + list(walk(p.get('handlers'))):
            if yes(t.get('ignore_errors')) or yes(t.get('ignore_unreachable')) or ('failed_when' in t and no(t['failed_when'])): sys.exit(1)
if mode == 'plain':
    for p in plays:
        for t in tasks(p):
            if 'when' in t or 'changed_when' in t: continue
            m = {k.rsplit('.', 1)[-1]: v for k, v in t.items()}
            for k in ('command', 'shell', 'raw', 'script'):
                if k in m and not any(x in str(m[k]) + str(t.get('args')) for x in ('creates', 'removes')): sys.exit(1)
            for k in ('service', 'systemd', 'systemd_service'):
                if k in m and any(x in str(m[k]) for x in ('restarted', 'reloaded')): sys.exit(1)
if mode == 'f2b':
    print(*[i + 1 for i, p in enumerate(plays) if any('fail2ban' in str({k: v for k, v in t.items() if k != 'name'}).lower() for t in tasks(p))])
PY
  }
  wired()  { pb wired; }
  # раздел с правкой Fail2Ban выполняется на одной машине, и это u-1
  scoped() { local i h; i=$(pb f2b) && [ -n "$i" ] || return
    h=$(ans ansible-playbook office.yml --list-hosts | awk -v want=" $i " '/^ *play #/ { n = $2; sub(/#/, "", n); on = index(want, " " n " "); next } on && /^      [^ ]/ { print $1 }' | sort -u)
    [ -n "$h" ] && [ "$(wc -l <<< "$h")" = 1 ] && names | grep -qxF "$h u-1"; }
  # итоги запусков в файле $1 или на входе: по строке на запуск, вид «u-1=3 u-2=0» (сколько изменено) или «u-2=!» (ошибка)
  recaps() { if [ $# -gt 0 ]; then [ -s "$1" ] || return; fi; awk '/^PLAY RECAP/ { if (l != "") print l; l = ""; r = 1; next } r && / ok=[0-9]/ { match($0, /changed=[0-9]+/); c = substr($0, RSTART + 8, RLENGTH - 8); if ($0 !~ /unreachable=0/ || $0 !~ /failed=0/) c = "!"; l = l $1 "=" c " " ; next } r && NF { r = 0 } END { if (l != "") print l }' "${1:--}"; }
  bothzero() { grep -qE '^[^ ]+=0 [^ ]+=0 $'; }
  # сначала один сервер, потом оба. Запуск с ошибкой (неверный пароль) не в счёт
  one2all()  { recaps "$W/first.txt" | awk 'NF == 1 && !/!/ { a = 1 } a && NF >= 2 && !/!/ { ok = 1 } END { exit !ok }'; }
  repeated() { recaps "$W/repeat.txt" | head -n 1 | bothzero && recaps "$W/repeat.txt" | tail -n 1 | bothzero; }
  newvalue() { has "$W/repeat.txt" '^\+LoginGraceTime +30' && has "$W/repeat.txt" '^-LoginGraceTime' && recaps "$W/repeat.txt" | grep -q '=[1-9]'; }
  drifted()  { has "$W/drift.txt" '^-MaxAuthTries 50' && has "$W/drift.txt" '^\+ignoreip' && recaps "$W/drift.txt" | head -n 1 | grep -qE '=[1-9][0-9]* [^ ]+=[1-9]' && recaps "$W/drift.txt" | tail -n 1 | bothzero; }
  # на серверах ровно то, что в проекте: пробный запуск всего плейбука не находит ни одного отличия.
  # sudo для этого не нужен: файлы настроек читаются и так, а менять пробный запуск ничего не будет
  same()     { [ -s "$D/files/30-office.conf" ] || return
    [ -n "$DRY" ] || DRY=$(ans ansible-playbook office.yml --check -e ansible_become=false 2>&1 | recaps)
    bothzero <<< "$DRY"; }
  commits()  { [ "$(g rev-list --count HEAD)" -ge "$1" ]; }
  tracked()  { local f; for f in ansible.cfg inventory.ini office.yml files/30-office.conf; do g ls-files --error-unmatch "$f" || return 1; done; }
  clean()    { commits 1 && [ -z "$(g status --porcelain)" ]; }
  author()   { [ -n "$(g config user.name)" ] && [ -n "$(g config user.email)" ]; }
  # последний коммит подписан: не root и не имя, которое Git сам взял из системы
  signed()   { ! g log -n 1 --format='%an|%ae' | grep -qE "^root\||^\||@($(hostname -s)|localhost)(\.|\$)"; }
  # Git и Ansible работали без sudo: в проекте нет чужих файлов и нет файлов, открытых на запись всем
  mine()     { commits 1 && [ -z "$(find "$D" \( ! -user "$(id -un)" -o -perm /002 ! -type l \) -print -quit 2>&1)" ]; }
  # пароль become ни в файлах, ни в истории, ни в настройках рядом. Зашифрованный vault - можно
  nosecret() { [ -s "$PB" ] && commits 1 || return
    local re='(ansible_)?(become|sudo|ssh)_?(pass|password)["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?[^[:space:]"'\''!{$]|ansible_password["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?[^[:space:]"'\''!{$]'
    # закрытый ключ и учебный токен из задания 11 - тоже секреты; файл с паролем вместо ключа -K - тот же пароль в файле
    re="$re|become_password_file[[:space:]]*="
    ! g log --all -p --format= | grep -qiE "^[+-].*($re|BEGIN [A-Z ]*PRIVATE KEY|Lab17-Leak)" && ! grep -rqiE --exclude-dir=.git "$re" "$D" && ! has "$HOME/.ansible.cfg" "$re" &&
      ! grep -qE '^[^#]*(echo|printf|<<<)[^#]*(become-pass|BECOME_PASS)|ANSIBLE_BECOME_PASS(WORD)?=[^[:space:]]|ansible_(become|sudo|ssh)_?pass(word)?=[^[:space:]]|--become-pass(word)?-file|sshpass +-p' "$HOME/.bash_history" "$HOME/.bashrc" "$HOME/.profile"; }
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
chk "В инвентаре u-1 и u-2, и больше никого" "ansible-inventory --graph; кто отвечает: ansible all -a hostname. Лишние здесь и u-4, и u-3, и localhost" exact
chk "Ключи серверов Ansible проверяет" "Проверку ключей отключать нельзя: так не заметить подмену сервера. Что изменено: ansible-config dump --only-changed; grep -ri hostkey ~/ansible" keys

task 2 class u-3 "Одна команда на всех серверах"
chk "В all.txt ответы обоих серверов" "uptime и df -h / через ansible servers -a" eval '[ "$(grep -c "load average" "$W/all.txt")" -ge 2 ] && [ "$(grep -c "/dev/" "$W/all.txt")" -ge 2 ]'
chk "Без пароля sudo отказал, с ключом -K ответил root" "Ключ -b, потом -b -K; команда whoami" eval 'has "$W/all.txt" "authentication is required|[Pp]assword" && [ "$(grep -cx root "$W/all.txt")" -ge 2 ]'
chk "И сейчас без пароля root не даётся" "Пароль sudo спрашивает сервер, а Ansible узнаёт его только от вас. Проверка: ansible servers -b -a whoami должна отказать" nopw

task 3 class u-3 "Первый плейбук"
chk "Плейбук без синтаксических ошибок" "ansible-playbook office.yml --syntax-check в ~/ansible" syntax
chk "Файл SSH проверяется до замены, обработчик найдётся" "У задачи нужны validate и notify; имя в notify - буква в букву как у обработчика" wired
chk "Ошибки в плейбуке не спрятаны" "Задача упала - плейбук должен остановиться. Что в office.yml велит не замечать ошибку?" pb honest
chk "В check.txt видно, что изменится" "Ключи --check --diff -K" eval 'has "$W/check.txt" "^\+MaxAuthTries" && recaps "$W/check.txt" | grep -q "=[1-9]"'

for n in u-1 u-2; do
  task 4 class $n "Настройки из плейбука на $n"
  chk "Программы ncdu и tree стоят" "Плейбук запускали без --check? Что в итоговой строке для $n?" inst ncdu tree
  chk "Настройки SSH из плейбука действуют, вход только по ключам" "sudo sshd -t; sudo sshd -T | grep maxauthtries. Файл: $SSHF" sshok
  chk "Файл настроек меняет только root" "sudo stat -c '%A %U' $SSHF. Как записаны права в плейбуке: число в кавычках и с нулём впереди?" fmode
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
chk "В плейбуке нет действий «при каждом запуске»" "Команда или перезапуск службы среди задач выполняются всегда, и changed=0 уже не увидеть. Для программ, файлов и служб есть модули, для перезапуска - обработчик" pb plain

task 6 class u-1 "Fail2Ban не блокирует u-3"
chk "Служба пропускает ПК и u-3" "sudo fail2ban-client get sshd ignoreip" ban
chk "В исключениях отдельные адреса, а не целые сети" "Исключить целую сеть - всё равно что выключить защиту. Что лишнее: sudo fail2ban-client get sshd ignoreip" eval 'ban && narrow'
chk "Остальные настройки Fail2Ban целы" "Плейбук меняет одну строку, а не весь файл. sudo fail2ban-client status sshd; ~/lsa-labs/check.sh 10" eval 'ban && jail10'
task 6 class u-2 "Раздел шлюза не для u-2"
chk "Правка Fail2Ban сюда не попала" "На u-2 нет Fail2Ban, а файл /etc/fail2ban/jail.local появился. Для каких серверов раздел с этой правкой?" eval 'inst ncdu && ! sudo test -e /etc/fail2ban/jail.local'
task 6 class u-3 "Проверка исключения"
chk "Неудачные входы были, а u-1 всё равно пускает" "В ban.txt нужны отказы nosuch и последняя строка u-1" eval '[ "$(grep -c "Permission denied" "$W/ban.txt")" -ge 3 ] && tail -n 1 "$W/ban.txt" | grep -qx u-1'
chk "Правку сделал плейбук" "Второй раздел в office.yml: группа gateway, адрес 192.168.83.13" eval 'grep -v "^ *#" "$PB" | grep -qE "192\.168\.83\.(13|0/24)"'
chk "Раздел с этой правкой выполняется только на u-1" "У кого в hosts стоит этот раздел: ansible-playbook office.yml --list-hosts" scoped

for n in u-1 u-2; do
  task 7 class $n "Правки руками на $n"
  chk "Правки были, и плейбук их вернул" "sudo ~/lsa-labs/files/17/break.sh 7 на $n, потом плейбук на u-3" back
done
task 7 class u-3 "Кто-то поправил руками"
chk "В drift.txt разница, возврат и повтор с changed=0" "Сначала --check --diff, потом запуск, потом повтор; всё в один файл" drifted
chk "В failures.md есть отличия u-1" "Какие две настройки поменяли на u-1? ~/labs/17/failures.md" eval 'note "MaxAuthTries|попыт" && note "[Ii]gnoreip|[Ff]ail2[Bb]an"'
chk "В failures.md есть отличия u-2" "Чего не стало на u-2?" eval 'note "tree" && note "30-office|LoginGraceTime|настро"'

task 8 class u-3 "Плейбук в Git"
chk "Все файлы проекта в репозитории, автор указан" "git ls-files в ~/ansible; git config user.name. Чей последний коммит: git log -n 1 --format='%an %ae'" eval 'tracked && author && signed'
chk "Файлы проекта ваши, чужим запись закрыта" "Git и Ansible запускают без sudo. Чьи файлы и с какими правами: ls -la ~/ansible ~/ansible/.git" mine
chk "Коммитов не меньше двух, опечатка исправлена" "git log --oneline; последний коммит правит git commit --amend" typo
chk "Пароля и ключей нет ни в файлах, ни в истории" "Пароль вводим по запросу -K, закрытый ключ лежит в ~/.ssh. Ищите: git log --all -p | grep -iE 'pass|private key|token'; grep -i pass ~/.bash_history" nosecret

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
chk "Голый репозиторий с историей, посторонним закрыт" "git init --bare в /srv/git, потом git push с u-3" eval '[ "$(git -C /srv/git/ansible.git rev-parse --is-bare-repository)" = true ] && [ "$(git -C /srv/git/ansible.git rev-list --count --all)" -ge 1 ] && { [ -z "$(sudo find /srv/git -maxdepth 0 -perm /007)" ] || [ -z "$(sudo find /srv/git/ansible.git -maxdepth 0 -perm /007)" ]; }'
chk "Репозиторий создан без sudo" "Чьи файлы внутри: sudo find /srv/git ! -user \$USER. Отправлять по SSH будет localadmin, а не root" eval '[ -d /srv/git/ansible.git ] && [ -z "$(sudo find /srv/git/ansible.git ! -user "$(id -un)" -print -quit 2>&1)" ]'
task 12 home u-3 "Копия репозитория"
chk "Все коммиты отправлены на u-2" "git status -sb; git push" pushed
chk "Копия совпала, лишняя папка убрана" "clone.txt и rm -rf ~/clone" eval 'has "$W/clone.txt" "копия совпала" && [ ! -e ~/clone ]'

task 13 home u-3 "Две ошибки, которые прячутся"
chk "В handler.txt отказ проверки, падение и зелёный повтор" "Три запуска с --limit u-2 и команда reload, всё в один файл" hidden
chk "Прежние настройки вернулись, репозиторий чистый" "git restore files office.yml, потом плейбук" restored

task 14 star u-2 "Было на Bash, стало на Ansible"
chk "Скрипт: проба, правка, повтор и отказ" "bash.txt: четыре запуска sshd-set" eval 'has "$W/bash.txt" "ничего не изменено" && has "$W/bash.txt" "применено" && has "$W/bash.txt" "уже так" && has "$W/bash.txt" "код [1-9]"'
chk "Файл скрипта из настроек убран" "sudo rm /etc/ssh/sshd_config.d/90-bash.conf" eval '[ -s "$W/bash.txt" ] && ! sudo test -e /etc/ssh/sshd_config.d/90-bash.conf'
