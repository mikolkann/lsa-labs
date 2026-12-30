# Занятие 12. Общие папки: NFS и Samba
need_sudo
MARK=/var/lib/lsa-labs
DIR=/srv/share/team        # папка на сервере
MNT=/srv/team              # она же на клиенте
note()    { has "$W/failures.md" "$1"; }
# в файле $1 строка с $2 раньше строки с $3
order()   { [ -s "$1" ] && A=$2 B=$3 awk 'BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] } $0 ~ a && !x { x = NR } x && NR > x && $0 ~ b { y = 1 } END { exit !y }' "$1"; }
# номер группы из каталога: местная staff имеет номер 50, поэтому спрашиваем полное имя
GRP=$(getent group staff@corp.internal | cut -d: -f3)
[ -n "$GRP" ] || echo "${Y}Группа staff@corp.internal не находится. Работает ли SSSD, включена ли u-4? После включения подождите 2-3 минуты.${N}"

# --- u-2: папка, экспорт, файрвол, Samba
FW=$(sudo ufw status verbose 2>/dev/null)
fw()      { grep -qE "$1" <<< "$FW"; }
fwon()    { fw '^Status: active' && fw '^Default: deny \(incoming\)'; }
APP='( \([^#]*\))?'
NET='(/(2[4-9]|3[0-2]))?'   # сеть не шире /24
# порт $1/tcp открыт адресам $2, второй вариант - на карте $3. Годится и список портов, и адрес сервера $4 вместо any
to()      { fw "^(${4:-any} )?([0-9]+,)*$1(,[0-9]+)*(/tcp)?$APP +(ALLOW|LIMIT) IN +$2( |\$)" || { [ -n "${3:-}" ] && fw "^$1(/tcp)? on $3 +(ALLOW|LIMIT) IN +(Anywhere|$2)( |\$)"; }; }
# порт $1 открыт ещё кому-то, кроме адресов $2 и карт $3
extra()   { grep -E "^([0-9.]+ )?([0-9,]+,)?$1(,[0-9,]+)?(/tcp|/udp)?( on [a-z0-9]+)?$APP +(ALLOW|LIMIT) IN " <<< "$FW" | grep -vE " on ($3) " | grep -qvE " IN +($2)( |\$)"; }
grpdir()  { [ -n "$GRP" ] && [ "$(sudo stat -c %g "$DIR")" = "$GRP" ]; }
rights()  { [[ "$(sudo stat -c %a "$DIR")" =~ ^2[0-7]70$ ]]; }
EXP=$(sudo exportfs -s 2>/dev/null | awk -v d="$DIR" '$1 == d { sub(/^[^ ]+ +/, ""); print }')
# с занятия 13 папку открывают и через туннель WireGuard
VPN='10\.13\.0\.(0/(2[4-9]|3[0-2])|2(/32)?)'
# клиенты офиса: сеть целиком, адрес или имя машины
CLIENT='^('"$VPN"'|10\.20\.0\.[0-9]+'"$NET"'|10\.20\.0\.0/255\.255\.255\.0|u-[13](\.office\.internal)?)\('
# строки папки в файлах настроек: после перезагрузки сервер отдаст то, что записано в них
EXF=$(sudo sh -c 'cat /etc/exports /etc/exports.d/*.exports 2>/dev/null' | grep -E "^[[:space:]]*\"?$DIR[\"[:space:]]")
exp_ok()  { [ -n "$EXP" ] && ! grep -qvE "$CLIENT" <<< "$EXP" && ! grep -q no_root_squash <<< "$EXP" && grep -vE '^(10\.20\.0\.1|10\.13\.0\..*|u-1[a-z.]*)\(' <<< "$EXP" | grep -qE '[(,]rw[,)]' &&
  [ -n "$EXF" ] && ! grep -qE 'no_root_squash|[[:space:]]\(|[[:space:]]\*' <<< "$EXF"; }
nfs_on()  { systemctl -q is-enabled nfs-server && systemctl -q is-active nfs-server; }
conf()    { testparm -sl --section-name=team --parameter-name="$1" 2>/dev/null; }
noise()   { testparm -s 2>&1 | grep -qiE 'unknown parameter|ignoring'; }
smb_on()  { systemctl -q is-active smbd && systemctl -q is-enabled smbd; }
share()   { [ "$(conf path | sed 's|/*$||')" = "$DIR" ] && [ "$(conf 'read only')" = No ] && [ "$(conf 'guest ok')" = No ] && ! noise && smbclient -N -L //localhost 2>/dev/null | grep -qiE '^[[:space:]]+team +Disk'; }
# служба не упала сейчас и не упадёт после перезагрузки: она замаскирована или работает (у неё есть ключ)
gss_ok()  { ! systemctl --failed --no-legend --plain | grep -qE '^(rpc|nfs)' && { [ "$(systemctl is-enabled rpc-svcgssd 2>/dev/null)" = masked ] || systemctl -q is-active rpc-svcgssd; }; }
owner()   { [ "$(sudo stat -c %u "$DIR/$1")" = "$(id -u "$2")" ]; }

# --- клиент: u-3 и u-1
as()      { local u=$1; shift; sudo -n -u "$u" timeout -k 2 25 "$@"; }
# может ли $1 читать или писать ($2 = r или w) файл $3. test из uutils смотрит только на биты прав, поэтому bash
can()     { as "$1" bash -c '[ -'"$2"' "$0" ]' "$3"; }
# читаем файл сами: findmnt повиснет, если папка подключена, а сервер выключен
field()   { awk -v m="$MNT" -v f="$1" '$1 !~ /^#/ && $2 ~ "^" m "/?$" { print $f; exit }' /etc/fstab; }
OPT=$(field 4)
SRC=$(field 1)
fstab_ok() { [[ "$SRC" =~ ^(u-2\.office\.internal|10\.20\.0\.12):$DIR/?$ ]] && [[ ",$OPT," == *,nofail,* ]] && [[ ",$OPT," == *,x-systemd.automount,* ]]; }
auto_ok()  { systemctl -q is-active srv-team.automount && [ "$(systemctl show srv-team.automount -p NeedDaemonReload --value)" = no ]; }

# открывается ли папка: спрашиваем один раз, выключенный сервер отвечает долго
open_ok()  { [ -n "${UP:-}" ] || { UP=no; [ -n "$SRC" ] && as anna grep -q plan "$MNT/plan.txt" 2>/dev/null && UP=yes; }; [ "$UP" = yes ]; }

# --- каталог: спрашиваем билетом машины
KT=; trap '[ -z "$KT" ] || sudo rm -f "$KT"' EXIT
ask()     { [ -n "$KT" ] || return 1; sudo env KRB5CCNAME="FILE:$KT" LC_ALL=C.UTF-8 ipa "$@"; }
if [ "$NODE" = u-3 ]; then
  KT=$(mktemp /tmp/lsa12.XXXXXX)
  sudo timeout 20 kinit -c "FILE:$KT" -kt /etc/krb5.keytab "host/$NODE.corp.internal" >/dev/null 2>&1 </dev/null || { sudo rm -f "$KT"; KT=
    echo "${Y}Сервер каталога не отвечает: пункты о правилах входа будут с ✗. u-4 включена? После включения подождите 2-3 минуты.${N}"; }
fi
hbac()    { ask hbactest --user "$1" --host "${4:-u-2}.corp.internal" --service "$2" | grep -q "^Access granted: $3"; }

task 1 class u-2 "Папка и экспорт"
chk "Папкой $DIR владеет группа staff из каталога" "ls -ldn: номер группы должен быть ${GRP:-как у getent group staff@corp.internal}. У местной staff номер 50" grpdir
chk "Группа читает и пишет, остальные ничего, новые файлы получают группу папки" "sudo chmod 2770 $DIR" rights
chk "Экспорт: офису на запись, больше никому, root с других машин не root" "sudo exportfs -v: 10.20.0.0/24, rw, root_squash, строки <world> нет. В /etc/exports то же самое. После правки - sudo exportfs -ra" exp_ok
chk "Сервер NFS работает и включён" "sudo systemctl enable --now nfs-server" nfs_on
chk "Порт 2049 открыт только офисной сети" "sudo ufw status verbose: 2049/tcp, адреса 10.20.0.0/24" eval 'fwon && to 2049 "10\.20\.0\.0/24" bond0 "10\.20\.0\.12" && ! extra 2049 "10\.20\.0\.[0-9]+$NET|$VPN" bond0'
chk "Упавших служб NFS нет, и после перезагрузки не появится" "Kerberos для NFS не настроен: sudo systemctl mask rpc-svcgssd, потом sudo systemctl reset-failed" eval 'dpkg -s nfs-kernel-server && gss_ok'
task 2 class u-3 "Клиент и root"
chk "root.txt: root получил отказ, anna прочитала файл" "sudo ls и чтение от имени anna, вывод - в root.txt" order "$W/root.txt" 'cannot open .*Permission denied' '^plan'
task 3 class u-3 "Имя и номер"
chk "numbers.txt: boris с местной группой staff получил отказ" "id boris и ls от его имени" order "$W/numbers.txt" 'boris.*50\(staff\)' 'cannot open .*Permission denied'
chk "numbers.txt: temp с номером ivan прочитал файл, на сервере он - ivan" "id temp, cat plan.txt, потом список файлов от имени anna" eval 'I=$(id -u ivan) && order "$W/numbers.txt" "uid=$I\(temp\)" "^plan" && has "$W/numbers.txt" " $I +$GRP .*from-temp"'
chk "Учебные пользователи удалены" "sudo userdel temp, sudo userdel boris" eval 'has "$W/numbers.txt" temp && ! getent -s files passwd temp && ! getent -s files passwd boris'
task 4 class u-3 "Папка подключается сама"
chk "Строка в /etc/fstab не мешает загрузке" "Нужны nofail и x-systemd.automount, источник u-2.office.internal:$DIR. Проверка: findmnt --verify" fstab_ok
chk "Ловушка на $MNT включена" "sudo systemctl daemon-reload, потом sudo systemctl restart remote-fs.target. Не помогло - папка подключена руками (findmnt $MNT: nfs4 без autofs): сначала sudo umount $MNT" eval '[ -n "$SRC" ] && auto_ok'
chk "anna открывает $MNT и читает plan.txt" "Отказ: на u-2 sudo exportfs -v, ls -ldn, ufw. Ошибка Stale: sudo umount $MNT. Долго ждёт: включена ли u-2?" open_ok
task 5 class u-2 "Samba"
chk "Шара team отдаёт папку на запись, гостей не пускает, ошибок в smb.conf нет" "testparm -s: path, read only = no, строки guest ok нет. Потом sudo systemctl reload smbd" share
chk "Сервер Samba работает и включён" "sudo systemctl enable --now smbd" smb_on
chk "У anna есть пароль Samba" "sudo smbpasswd -a anna, список - sudo pdbedit -L" eval 'sudo pdbedit -L | grep -q "^anna:"'
chk "Порт 445 открыт офису и служебной сети, порт 139 закрыт" "sudo ufw status verbose: 445/tcp с 10.20.0.0/24 и с 192.168.83.0/24" eval 'fwon && to 445 "10\.20\.0\.0/24" bond0 "10\.20\.0\.12" && to 445 "192\.168\.83\.(0/24|1)" eth0 "192\.168\.83\.12" && ! extra 445 "10\.20\.0\.[0-9]+$NET|192\.168\.83\.[0-9]+$NET" "bond0|eth0" && ! fw "^(139[/, ]|Samba )"'
task 5 class u-3 "Samba"
chk "В матрице занятия 10 появились новые порты u-2" "~/labs/10/matrix.txt: 192.168.83.12 22 445 и 10.20.0.12 445 2049 8080" eval 'has ~/labs/10/matrix.txt "^192\.168\.83\.12 22 445 *$" && has ~/labs/10/matrix.txt "^10\.20\.0\.12 445 2049 8080 *$"'
task 6 class u-2 "Кого пускает Samba"
chk "В журнале есть отказ каталога для anna" "Первый вход до правила HBAC: sudo journalctl -g 'pam_sss.samba'" eval 'sudo journalctl -o cat --no-pager -g "^pam_sss.samba:account.: Access denied for user anna"'
chk "Файл pc.txt создан с ПК, владелец anna" "net use и Set-Content в PowerShell на ПК, пользователь anna" owner pc.txt anna
task 6 class u-3 "Кого пускает Samba"
chk "Сотрудникам открыта служба samba на u-2, но не SSH и не другие машины" "ipa hbacrule-show staff-files: группа staff, машина u-2 (не все), служба samba" eval 'hbac ivan samba True && hbac anna samba True && hbac ivan sshd False && hbac ivan samba False u-3'
chk "Уволенный oleg в каталоге по-прежнему отключён" "ipa user-disable oleg. Потом - правило для службы samba" eval 'hbac anna samba True && ask user-show oleg | grep -qi "account disabled: *true"'
chk "smb.txt: сначала отказ каталога, потом список файлов" "smbclient до правила HBAC и после него" order "$W/smb.txt" 'session setup failed: NT_STATUS_ACCESS_DENIED' 'plan\.txt'
task 7 class u-2 "Два слоя прав"
chk "typo.txt: testparm назвал строку с опечаткой" "testparm -s 2>&1 | grep -i unknown" has "$W/typo.txt" '[Uu]nknown parameter encountered'
chk "Опечатка исправлена, группа снова пишет в папку" "testparm -s без слова Unknown, права папки 2770" eval 'has "$W/typo.txt" "[Uu]nknown" && ! noise && [ "$(conf "read only")" = No ] && rights'
task 7 class u-3 "Два слоя прав"
chk "layers.txt: отказала шара, а NFS писал; отказала папка - не писал никто" "В обоих случаях - smbclient put и touch в $MNT" eval '[ "$(grep -c "NT_STATUS_ACCESS_DENIED opening remote file" "$W/layers.txt")" -ge 2 ] && order "$W/layers.txt" "^NFS: ok" "Permission denied"'
task 8 class u-3 "Samba как диск"
chk "owner.txt: файл ivan на сервере принадлежит anna" "Запись от имени ivan в /mnt/smb, потом список в $MNT" has "$W/owner.txt" ' anna +(staff|staff@corp\.internal) .*by-ivan'
chk "Пароль не лежит открыто, временное подключение снято" "sudo umount /mnt/smb; файл с паролем удалить или закрыть: chmod 600" eval 'has "$W/owner.txt" by-ivan && ! findmnt -rno TARGET -t cifs,smb3 | grep -q . && ! { sudo find /etc /root /home/localadmin -xdev -maxdepth 2 -name "*smb-anna*" -perm /077 | grep -q .; } && ! grep -qE "password=|pass=" /etc/fstab'
task 9 class u-2 "Утро после коллеги"
chk "Папка снова отдаётся по NFS" "Служба работает, а что она отдаёт? sudo exportfs -v" eval '[ -e "$MARK/12-9" ] && [ -n "$EXP" ]'
chk "Новые файлы снова получают группу папки, у старых она исправлена" "ls -ld: нужна буква s; чужая группа у файлов: sudo find $DIR ! -gid ${GRP:-НОМЕР}" eval '[ -e "$MARK/12-9" ] && grpdir && rights && ! sudo find "$DIR" ! -gid "$GRP" | grep -q .'
task 9 class u-3 "Утро после коллеги"
chk "ivan может править файл, который создала anna" "Кому принадлежит $MNT/report.txt? ls -l" eval 'open_ok && can ivan r "$MNT/report.txt" && can ivan w "$MNT/report.txt"'
chk "В failures.md есть запись об отказе Samba при верном пароле" "Какой службы не хватало в каталоге? ~/labs/12/failures.md" note 'HBAC|hbac|[Сс]лужб.*[Ss]amba|[Ss]amba.*[Сс]лужб'
chk "В failures.md есть запись о папке, которую не отдавал сервер" "Чего не было в выводе exportfs -v?" note '[Ee]xport|[Ээ]кспорт'
chk "В failures.md есть запись о файле, который не мог править ivan" "Какой буквы не хватало в правах папки?" note 'setgid|[Ss]et-?[Gg][Ii][Dd]|SGID|g\+s|2770|[Бб]ит|[Бб]укв'

task 11 home u-2 "Лишний пробел"
chk "space.txt: из-за пробела папка открыта всем" "sudo exportfs -v, пока пробел на месте: строка <world>" has "$W/space.txt" '<world>\('
chk "Пробел убран, папка снова только для офиса" "sudo exportfs -ra, потом sudo exportfs -v" eval 'has "$W/space.txt" world && [ -n "$EXP" ] && ! grep -qE "^(<world>|\*)" <<< "$EXP"'
task 12 home u-3 "Сервер выключен"
chk "down.txt: команда не дождалась ответа" "timeout 15 cat ...; echo \"код \$?\"" has "$W/down.txt" 'код 124'
chk "down.txt: без сервера u-3 загрузилась быстро" "systemd-analyze после перезагрузки u-3, пока u-2 выключена" eval 'order "$W/down.txt" "код 124" "Startup finished in .* = [0-9.]+s" && order "$W/down.txt" "Startup finished" "$MNT +systemd-1 +autofs"'
chk "Сервер вернулся, папка открывается" "Start-VM lsam-u-2 и подождать минуту" open_ok
task 13 home u-2 "Папку пересоздали"
chk "Копия на месте старой папки, лишнего не осталось" "Группа и права как в задании 1. Старую папку удалите" eval 'grpdir && rights && [ -n "$EXP" ] && ! sudo test -e "$DIR.old"'
task 13 home u-3 "Папку пересоздали"
chk "stale.txt: старая ссылка не работает, после переподключения файл читается" "cat до umount и после" order "$W/stale.txt" '[Ss]tale' '^plan'
task 14 home u-1 "Вторая машина"
chk "Строка в /etc/fstab не мешает загрузке, ловушка включена" "nofail, x-systemd.automount, daemon-reload, restart remote-fs.target. Подключали руками - сначала sudo umount $MNT" eval 'fstab_ok && auto_ok'
chk "anna читает папку, но не пишет" "Папка не открывается - сначала пункт выше. Запись запрещает сервер: на u-2 для 10.20.0.1 - ro, потом exportfs -ra" eval 'open_ok && ! can anna w "$MNT/"'
chk "ro.txt: запись отклонена" "touch от имени anna" has "$W/ro.txt" 'Read-only file system'
task 14 home u-2 "Вторая машина"
chk "Для 10.20.0.1 экспорт только на чтение" "В той же строке /etc/exports: 10.20.0.1(ro,...)" eval 'grep -E "^(10\.20\.0\.1|u-1[a-z.]*)\(" <<< "$EXP" | grep -qE "[(,]ro[,)]"'

task 15 star u-3 "NFS по билету"
chk "krb.txt: без билета отказ, с билетом список" "sec=krb5p, kinit под anna" order "$W/krb.txt" 'Permission denied|[Ss]tale' 'price\.html'
task 16 star u-3 "Предел для группы"
chk "quota.txt: запись сверх предела отклонена" "xfs_quota -x -c 'limit -g ...' на u-2, dd на u-3" has "$W/quota.txt" 'Disk quota exceeded'
