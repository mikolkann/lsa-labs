# Занятие 11. FreeIPA: единый вход
need_sudo
MARK=/var/lib/lsa-labs
DOM=corp.internal
FQDN=$NODE.$DOM
IP=$(ip -4 -o addr show dev eth0 2>/dev/null | awk '{ sub("/.*", "", $4); print $4; exit }')
note()    { has "$W/failures.md" "$1"; }
eff()     { sudo sshd -T | grep -qix "$1"; }
fqdn()    { [ "$(hostname -f)" = "$FQDN" ]; }
# машина в домене: есть ключ, SSSD работает, каталог отвечает на вопрос о человеке
joined()  { sudo klist -k 2>/dev/null | grep -q "host/$FQDN@" && systemctl -q is-active sssd && getent passwd admin; }
# спрашиваем сам sshd, какие способы входа он предлагает: паролей среди них быть не должно
nopass()  { sudo sshd -t && eff 'passwordauthentication no' && eff 'kbdinteractiveauthentication no' && ssh -o BatchMode=yes -o ConnectTimeout=5 -o PreferredAuthentications=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null localadmin@127.0.0.1 2>&1 | grep -qE 'denied \(publickey(,gssapi[a-z-]*)*\)\.'; }
# sshd -T читает файлы, а не службу: служба должна быть перечитана после последней правки
fresh()   { local f t r
  systemctl -q is-active ssh || return 0        # ещё не запускалась: прочитает файлы при первом входе
  f=$(sudo sh -c 'stat -c %Y /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf' | sort -n | tail -n 1) && [ -n "$f" ] || return
  t=$(date -d "$(systemctl show ssh -p ActiveEnterTimestamp --value)" +%s) || return
  r=$(systemctl show ssh -p ExecReload | sed -n '/kill/s/.*start_time=\[\([^]]*\)\].*/\1/p')
  { [ -n "$r" ] && [ "$r" != n/a ] && r=$(date -d "$r" +%s); } || r=0
  [ "$t" -lt "$f" ] && [ "$r" -lt "$f" ] || return 0
  # время reload systemd забывает после любого daemon-reload (systemctl disable, apt) - тогда спрашиваем журнал sshd
  r=$(sudo journalctl -u ssh -b --no-pager -o short-unix -g '^Received SIGHUP' | awk '{ sub(/\..*/, "", $1); r = $1 } END { print r + 0 }')
  [ "$r" -ge "$f" ]; }
ticket()  { eff 'gssapiauthentication yes' && { eff 'gssapistrictacceptorcheck no' || [ "$(hostname)" = "$FQDN" ]; } && fresh; }
# упавших частей SSSD нет, и включённый сокет работает: иначе он упадёт при следующей загрузке
sockets() { local u; [ -z "$(systemctl --failed --no-legend --plain | grep sssd)" ] || return
  for u in $(systemctl list-unit-files 'sssd-*.socket' --state=enabled --no-legend | awk '{ print $1 }'); do systemctl -q is-active "$u" || return; done; }
# вопросы каталогу задаём от имени самой машины, ваши билеты не трогаем
ask()     { [ -n "${KT:-}" ] || return 1; sudo env KRB5CCNAME="FILE:$KT" LC_ALL=C.UTF-8 ipa "$@"; }
KT=; trap '[ -z "$KT" ] || sudo rm -f "$KT"' EXIT
if command -v ipa >/dev/null && sudo test -s /etc/krb5.keytab; then
  KT=$(mktemp /tmp/lsa11.XXXXXX)
  sudo timeout 20 kinit -c "FILE:$KT" -kt /etc/krb5.keytab "host/$FQDN" >/dev/null 2>&1 </dev/null || { sudo rm -f "$KT"; KT=
    echo "${Y}Сервер каталога не отвечает: пункты о людях и правилах будут с ✗. u-4 включена? После включения подождите 2-3 минуты.${N}"; }
fi
allowed() { ask hbactest --user "$1" --host "$2.$DOM" --service "$3" | grep -q '^Access granted: True'; }
refused() { ask hbactest --user "$1" --host "$2.$DOM" --service "$3" | grep -q '^Access granted: False'; }
locked()  { ask user-show "$1" --all | grep -qiE "Account disabled: *$2"; }
# пароль, который задал администратор, просрочен сразу: время смены и срок совпадают
declare -A RAW
raw()     { [ -n "${RAW[$1]+x}" ] || RAW[$1]=$(ask user-show "$1" --all --raw); }
ownpw()   { raw "$1"; awk 'tolower($1) == "krblastpwdchange:" { a = $2 } tolower($1) == "krbpasswordexpiration:" { b = $2 } END { exit !(a != "" && a != b) }' <<< "${RAW[$1]}"; }
# правило allow_all выключено или удалено
alloff()  { ask hbacrule-find | awk '/Rule name:/ { n = $3; k++ } /Enabled:/ && n == "allow_all" && $2 !~ /[Ff]alse|FALSE/ { bad = 1 } END { exit !(k && !bad) }'; }
# есть правило входа для группы $1 на все машины
everywhere() { local r; for r in $(ask hbacrule-find --hostcat=all --pkey-only | sed -n 's/^ *Rule name: //p'); do ask hbacrule-show "$r" | grep -qE "User Groups:.*\\b$1\\b" && return 0; done; return 1; }
# пароль не вводим: заблокированному сервер отказывает раньше, чем спросит пароль
unlocked() { local o; o=$(LC_ALL=C timeout 20 kinit -c "FILE:/tmp/lsa11.none.$$" "$1" 2>&1 < /dev/null); ! grep -q revoked <<< "$o" && grep -qi password <<< "$o"; }
# людей и группы спрашиваем у каталога, а не у SSSD: она помнит старый ответ до полутора часов
grp()     { ask group-show "$1" | sed -n 's/^ *Member users: //p' | tr -d ' ' | tr ',' '\n'; }
groups_ok() { local s a u; s=$(grp staff); a=$(grp linuxadmins); grep -qx anna <<< "$a" || return 1
  for u in anna oleg ivan; do grep -qx "$u" <<< "$s" || return 1; done; ! grep -qxE 'oleg|ivan' <<< "$a"; }
person()  { raw "$1"; grep -qiE '^ *sshpubkeyfp: ' <<< "${RAW[$1]}" && grep -qiE '^ *loginshell: */bin/bash$' <<< "${RAW[$1]}"; }
key()     { [ "$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o GSSAPIAuthentication=no -i ~/.ssh/"$1"_ed25519 "$1@$2" hostname -s)" = "$2" ]; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
member()  { chk "Машина в домене: есть её ключ, SSSD знает пользователя admin" "ipa-client-install, потом id admin" joined
  chk "В DNS домена есть адрес $FQDN" "dig +short @ipa.$DOM $FQDN должен ответить ${IP:-адресом eth0}: ключ --ip-address при вводе в домен" eval '[ -n "$IP" ] && [ "$(dig +short +time=3 +tries=1 "@ipa.$DOM" "$FQDN")" = "$IP" ]'
  chk "SSH принимает ключи и билеты, но не пароли" "sudo sshd -T: kbdinteractive - это тоже пароль. Чей файл прочитан первым? После правки - reload" eval 'joined && nopass && ticket'
  chk "Сокеты SSSD не висят среди упавших" "systemctl --failed; сокеты надо выключить (disable --now), а не только сбросить" eval 'joined && sockets'; }

task 1 class u-2 "Найти сервер"; chk "Полное имя машины - $FQDN" "Своя строка в /etc/hosts: полное имя первым" fqdn
task 1 class u-3 "Найти сервер"
chk "Полное имя машины - $FQDN" "Своя строка в /etc/hosts: полное имя первым" fqdn
chk "srv.txt: где LDAP, где Kerberos и какой у сервера адрес" "dig +short, записи SRV" eval 'has "$W/srv.txt" " 389 ipa\.corp\.internal" && has "$W/srv.txt" " 88 ipa\.corp\.internal" && has "$W/srv.txt" "^192\.168\.83\.14"'
task 2 class u-2 "Ввести машину в домен"; member
task 2 class u-3 "Ввести машину в домен"; member
task 3 class u-3 "Сотрудники и группы"
chk "anna, oleg и ivan в группе staff, администратор серверов только anna" "ipa group-show staff, ipa group-show linuxadmins" groups_ok
chk "У anna есть ключ SSH в каталоге и оболочка bash" "ipa user-show anna" person anna
chk "anna сменила временный пароль" "kinit anna: спросит временный пароль, потом новый" ownpw anna
task 4 class u-2 "Первый вход"
chk "Дверь sshd открыта сотрудникам и местной группе" "AllowGroups в 20-keys.conf, потом reload" eval 'eff "allowgroups staff" && eff "allowgroups sshusers" && fresh'
chk "Домашний каталог anna создан при входе" "Войдите под anna с u-3. Каталога нет и после входа - ввод был без --mkhomedir: sudo pam-auth-update --enable mkhomedir" eval '[ "$(stat -c %U /home/anna)" = anna ]'
task 4 class u-3 "Первый вход"
chk "anna входит по ключу на u-3 и на u-2" "Причину отказа ищите в журнале ssh на той машине, куда не пускает" eval 'key anna u-3 && key anna u-2'
task 5 class u-3 "Кто куда может войти"
chk "Правило allow_all выключено" "ipa hbacrule-find" alloff
chk "Администраторы входят на все машины" "ipa hbactest --user anna --host ... --service sshd" eval 'allowed anna u-2 sshd && allowed anna u-3 sshd && everywhere linuxadmins'
chk "Сотрудник входит на u-3 и не входит на u-2" "ipa hbactest --user ivan --host ... --service sshd" eval 'allowed ivan u-3 sshd && refused ivan u-2 sshd'
chk "hbac.txt: ответ каталога для oleg до проверки на деле" "ipa hbactest, цикл по двум машинам" eval 'has "$W/hbac.txt" "^Access granted: False" && has "$W/hbac.txt" "^Access granted: True"'
task 6 class u-2 "sudo из каталога"
chk "anna может выполнять systemctl, но не всё подряд" "sudo sudo.ws -l -U anna" eval 'L=$(sudo sudo.ws -l -U anna) && grep -q "/usr/bin/systemctl" <<< "$L" && ! grep -qE "\) (NOPASSWD: )?ALL" <<< "$L" && ! sudo grep -rqsE "anna|linuxadmins" /etc/sudoers.d'
chk "Правило входа пускает anna и в sudo" "HBAC: sudo - отдельная служба" allowed anna u-2 sudo
chk "anna выполняла systemctl через sudo" "Войдите под anna, команда sudo.ws" eval 'sudo journalctl -o cat --no-pager -g "^ *anna : TTY=.*COMMAND=/usr/bin/systemctl"'
chk "Обычный sudo не зависит от SSSD" "update-alternatives --display sudo: должен остаться sudo-rs" eval 'joined && ! readlink -f /usr/bin/sudo | grep -q "sudo\.ws"'
task 7 class u-2 "Билет вместо ключа"
chk "anna вошла по билету" "kinit anna на u-3, потом ssh с полным именем" eval 'sudo journalctl -u ssh -o cat --no-pager -g "^Accepted gssapi-with-mic for anna "'
task 7 class u-3 "Билет вместо ключа"
chk "tickets.txt: главный билет и билет на u-2" "klist после входа на u-2.corp.internal" eval 'has "$W/tickets.txt" "principal: anna@CORP\.INTERNAL" && has "$W/tickets.txt" "krbtgt/CORP\.INTERNAL" && has "$W/tickets.txt" "host/u-2\.corp\.internal"'
task 8 class u-2 "Сервер каталога выключен"
chk "offline.txt: без сервера anna известна, ivan нет" "sssctl domain-status и id, пока u-4 выключена" eval 'has "$W/offline.txt" "status: Offline" && order "$W/offline.txt" "status: Offline" "^uid=.*\(anna\)" && order "$W/offline.txt" "status: Offline" "ivan.*no such user"'
chk "Сервер вернулся, SSSD его видит" "Start-VM lsam-u-4 и подождать две-три минуты" eval 'order "$W/offline.txt" "status: Offline" "status: Online" && sudo sssctl domain-status corp.internal -o | grep -q "status: Online"'
task 9 class u-2 "Утро после коллеги"
chk "SSSD снова работает, настройки коллеги приняты" "sudo journalctl -u sssd, права на файлы в /etc/sssd/conf.d" eval '[ -e "$MARK/11-9" ] && systemctl -q is-active sssd && sudo sssctl config-check && [ "$(sudo stat -c %a /etc/sssd/conf.d/50-speed.conf 2>/dev/null || echo 600)" != 644 ]'
task 9 class u-3 "Увольнение и записи"
chk "Учётная запись oleg выключена, но не удалена" "ipa user-disable" locked oleg True
chk "oleg не входит на u-3, хотя ключ у него есть" "Подождите десять секунд после user-disable" eval 'locked oleg True && [ -s ~/.ssh/oleg_ed25519 ] && ! key oleg u-3'
chk "В failures.md есть запись о том, как anna не пустила u-2" "Какая настройка sshd отказала? ~/labs/11/failures.md" note '[Aa]llow[Gg]roups'
chk "В failures.md есть запись об отказе sudo" "Какой службы не хватало в правиле?" note 'HBAC|hbac|[Сс]лужб.*sudo|sudo.*[Сс]лужб'
chk "В failures.md есть запись о SSSD" "Что не запустилось и почему?" note 'SSSD|sssd'

task 11 home u-2 "Часы разошлись"
chk "Часы u-2 снова идут по chrony" "sudo systemctl start chrony" eval 'sudo journalctl -o cat --no-pager -g "COMMAND=/usr/bin/[d]ate -s .*10 min" && systemctl -q is-active chrony && chronyc -n tracking | awk "/^System time/ { exit !(\$4 < 5) }"'
task 11 home u-3 "Часы разошлись"
chk "skew.txt: по билету отказ, по ключу вход, потом входит и билет" "ssh по полному имени и ssh -i до и после исправления часов" eval 'order "$W/skew.txt" "Permission denied" "UTC 20" && [ "$(grep -c "UTC 20" "$W/skew.txt")" -ge 2 ]'
task 12 home u-3 "Пароль, который не подходит"
chk "lock.txt: сначала неверный пароль, потом блокировка" "семь неверных попыток kinit подряд" eval 'order "$W/lock.txt" "Password incorrect" "have been revoked"'
chk "anna снова может получить билет" "ipa user-unlock" eval 'has "$W/lock.txt" revoked && unlocked anna'
task 13 home u-2 "Кто сказал «нет»"
chk "denied.txt: SSSD называет правила HBAC" "sssctl debug-level 6 и sssctl user-checks" has "$W/denied.txt" 'denied by HBAC rules'
chk "Подробный журнал выключен" "sudo sssctl debug-level 0x0070" eval 'has "$W/denied.txt" HBAC && D=$(sudo sssctl debug-level) && grep -q "0x" <<< "$D" && ! <<< "$D" grep -qE "0x0?[1-9a-f]{1}[0-9a-f]{2}[0-9a-f]*$"'
task 14 home u-1 "Третья машина"
chk "u-1 спрашивает corp.internal у своего BIND, остальное - как раньше" "netplan: nameservers у eth2, домены с ~" eval 'resolvectl domain eth2 | grep -qF "~corp.internal" && resolvectl dns eth2 | grep -qF 10.20.0.1 && ! resolvectl domain eth2 | grep -qE "~\.( |$)"'
chk "Полное имя машины - $FQDN" "Своя строка в /etc/hosts: полное имя первым" fqdn
member
task 14 home u-3 "Третья машина"
chk "anna входит на u-1, oleg нет" "Правила HBAC уже есть, новые не нужны" eval 'key anna u-1 && refused oleg u-1 sshd'

task 15 star u-2 "Почистите кэш"
chk "cache.txt: без сервера anna пропала, потом вернулась" "sssctl cache-remove при выключенной u-4" eval 'order "$W/cache.txt" "no such user" "^uid=.*\(anna\)"'
