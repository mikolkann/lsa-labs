# Занятие 4. Диски, LVM, RAID
[ "$NODE" != u-2 ] || need_sudo
mnt()    { [ "$(findmnt -rno FSTYPE --mountpoint "$1")" = "$2" ]; }         # смонтирован, файловая система та
src()    { findmnt -rno SOURCE --mountpoint "$1"; }
line()   { awk -v m="$1" '!/^#/ && $2 == m' /etc/fstab; }                  # строка fstab для каталога
fst()    { # ровно одна строка, имя не зависит от буквы диска, есть nofail; UUID - той файловой системы, что смонтирована
  local l; l=$(line "$1") && [ "$(wc -l <<< "$l")" -eq 1 ] && awk '{print $4}' <<< "$l" | tr ',' '\n' | grep -qx nofail || return
  case "$l" in
    UUID=*) [ "$(awk '{print $1}' <<< "$l" | tr -d '"')" = "UUID=$(findmnt -rno UUID --mountpoint "$1")" ] ;;
    LABEL=*|/dev/vg_*|/dev/mapper/*|/dev/disk/by-*) ;;
    *) return 1 ;;
  esac
}
parts()  { local l; l=$(lsblk -rno PTTYPE,PARTLABEL) && grep -qx 'gpt soft' <<< "$l" && grep -qx 'gpt lvm' <<< "$l"; }
soft()   { mnt /srv/soft ext4 && [ -n "$(ls -A /srv/soft --ignore=lost+found)" ]; }
typo()   { sudo journalctl _TRANSPORT=kernel --no-pager -o cat -g 'Unknown parameter' | grep -q defualts && [ -n "$(line /srv/soft)" ] && ! grep -q defualts /etc/fstab; }
clean()  { # проверка fstab проходит, всё из /srv в нём смонтировано
  local m; [ -n "$(line /srv/soft)" ] && sudo findmnt --verify && ! sudo findmnt --verify 2>&1 | grep -qE 'parse error at|\[E\]' || return
  for m in $(awk '!/^#/ && $2 ~ "^/srv/" {print $2}' /etc/fstab); do mountpoint -q "$m" || return; done
}
vols()   { [ "$(sudo vgs --noheadings -o lv_count vg_data | head -n 1 | tr -d ' ')" -ge 2 ] && src /srv/share | grep -q 'vg_data-lv_share' && src /srv/db | grep -q 'vg_data-lv_db'; }
fsmb()   { df -BM --output=size "$1" | tail -n 1 | tr -dc 0-9; }
two()    { [ "$(sudo vgs --noheadings -o pv_count vg_data | tr -d ' ')" -ge 2 ]; }
share5() { mnt /srv/share xfs && [ "$(fsmb /srv/share)" -ge 5000 ]; }
grown()  { # том больше первоначального гигабайта, и файловая система заняла его весь
  local lv; lv=$(sudo lvs --noheadings --nosuffix --units m -o lv_size vg_data/lv_db | tr -d ' ' | cut -d. -f1)
  mnt /srv/db ext4 && [ "$lv" -ge 1400 ] && [ "$(($(fsmb /srv/db) * 100 / lv))" -ge 90 ]
}
md()     { basename "$(src /srv/backup)"; }
mirror() { mnt /srv/backup ext4 && [ "$(cat "/sys/block/$(md)/md/level")" = raid1 ]; }
mdconf() { local u; u=$(sudo mdadm --detail "/dev/$(md)" | awk '$1 == "UUID" {print $3}') && [ -n "$u" ] && sudo grep -v '^#' /etc/mdadm/mdadm.conf | grep -q "$u"; }
lost()   { sudo journalctl _TRANSPORT=kernel --no-pager -o cat -g 'Disk failure on' | grep -q 'md/raid1'; }
whole()  { # оба диска в строю, и один из них добавлен после поломки
  mirror && grep -A 1 "^$(md) " /proc/mdstat | grep -qF '[UU]' && sudo mdadm --detail "/dev/$(md)" | awk '/active sync/ && $1 >= 2 {ok = 1} END {exit !ok}'
}
sums()   { mountpoint -q /srv/backup && [ -s "$W/office.sha256" ] && [ -s /srv/backup/after.txt ] && sha256sum -c --quiet "$W/office.sha256"; }
busy()   { has "$W/busy.txt" '/srv/soft' && has "$W/busy.txt" '[.fermcF]+ +[A-Za-z]' && mountpoint -q /srv/soft; }
noexec() { local o; for o in noexec nosuid; do findmnt -rno OPTIONS --mountpoint /srv/share | tr ',' '\n' | grep -qx $o && line /srv/share | awk '{print $4}' | tr ',' '\n' | grep -qx $o || return; done; }
boots()  { [ "$(grep -c 'Startup finished' "$W/boot.txt")" -ge 2 ] && grep -q '1min' "$W/boot.txt" && sudo journalctl --no-pager -o cat -t systemd -g 'Timed out waiting for device' | grep -q by; }
lvmlog() { sudo grep -rhs '^description' /etc/lvm/archive | grep -qE "$1"; }
undone() { lvmlog 'lvcreate .*(-s|--snapshot)' && lvmlog 'lvconvert --merge' && ! sudo lvs --noheadings -o origin vg_data | grep -q '[a-z]' && mnt /srv/db ext4; }
swapf()  { swapon --show=NAME --noheadings | grep -qx /swapfile && mode /swapfile '600 root' && awk '!/^#/ && $3 == "swap"' /etc/fstab | grep -q '^/swapfile '; }
moved()  { lvmlog 'pvmove' && lvmlog 'vgreduce' && share5 && mnt /srv/db ext4 && ! sudo pvs --noheadings -o pv_name | grep -q unknown; }
r5lvl()  { [ "$(cat "/sys/block/$(basename "$(src /srv/raid5)")/md/level")" = raid5 ]; }
r5new()  { # все диски в строю; при сборке из трёх последний получает номер 3, поэтому замена - это номер от 4
  local m; m=$(basename "$(src /srv/raid5)") && r5lvl && [ "$(cat "/sys/block/$m/md/degraded")" = 0 ] &&
    sudo mdadm --detail "/dev/$m" | awk '/active sync/ && $1 >= 4 {ok = 1} END {exit !ok}'
}
r5sum()  { mountpoint -q /srv/raid5 && [ "$(grep -c ' /srv/raid5/' "$W/raid5.sha256")" -ge 2 ] && sha256sum -c --quiet "$W/raid5.sha256"; }

task 1 class u-2 "Найти новые диски"
chk "disks.txt: диски, размеры и места" "У lsblk можно выбрать колонки: NAME, SIZE, HCTL" has "$W/disks.txt" '^sd[a-z] +5G +[0-9]+:0:0:[1-4]'
task 2 class u-2 "Разделы"
chk "На одном диске таблица GPT и разделы soft и lvm" "sudo parted /dev/sdb print - что там сейчас?" parts
task 3 class u-2 "Файловая система и mount"
chk "/srv/soft: смонтирован раздел с ext4, внутри есть файлы" "Каталог есть, а раздел смонтирован? findmnt /srv/soft" soft
task 4 class u-2 "fstab"
chk "/srv/soft записан в /etc/fstab по UUID, есть nofail" "Буква диска может измениться, UUID - нет" fst /srv/soft
chk "Опечатка была, вы её нашли и исправили" "Точную причину пишет ядро: sudo dmesg" typo
chk "fstab без ошибок, всё из него смонтировано" "Две проверки: findmnt --verify и mount -a" clean
task 5 class u-2 "Тома LVM"
chk "В vg_data есть lv_share и lv_db, оба смонтированы" "Смотрите по порядку: sudo pvs, sudo vgs, sudo lvs, findmnt" vols
chk "/srv/share записан в /etc/fstab" "Имя тома: /dev/группа/том" fst /srv/share
chk "/srv/db записан в /etc/fstab" "Имя тома: /dev/группа/том" fst /srv/db
task 6 class u-2 "Рост тома на ходу"
chk "В группе vg_data два диска или раздела" "Свободный раздел остался на первом диске" two
chk "/srv/share: XFS на 5 ГБ" "Сколько свободно в группе: sudo vgs. Вырос ли df?" share5
chk "/srv/db: вырос и том, и файловая система" "Сравните размер в lvs и в df" grown
task 7 class u-2 "Зеркало RAID 1"
chk "/srv/backup: ext4 на RAID 1" "cat /proc/mdstat, потом findmnt /srv/backup" mirror
chk "/srv/backup записан в /etc/fstab по UUID" "UUID нужен от /dev/md0, а не от диска" fst /srv/backup
chk "Зеркало записано в mdadm.conf" "Строку печатает mdadm --detail --scan" mdconf
task 8 class u-2 "Диск вынули"
chk "Ядро записало в журнал потерю диска" "Диск вынимает скрипт stand/Stand-Disk.ps1 на Windows" lost
task 9 class u-2 "Новый диск"
chk "В зеркале снова два диска, один из них новый" "Новый диск вставлен? Добавлен в /dev/md0? Копирование закончилось?" whole
chk "Файлы на зеркале целы" "sha256sum -c ~/labs/04/office.sha256" sums
task 9 class u-3 "Записи о поломках"
chk "В failures.md есть запись об опечатке в fstab" "Симптом, как нашли, причина, как исправили: ~/labs/04/failures.md" has "$W/failures.md" 'fstab'
chk "В failures.md есть запись о нехватке места" "На каком каталоге кончилось место?" has "$W/failures.md" 'lvextend|vgextend|/srv/share'
chk "В failures.md есть запись о зеркале" "Что было вместо [UU]?" has "$W/failures.md" 'mdstat|mdadm|md0'

task 11 home u-2 "target is busy"
chk "busy.txt: кто мешал, раздел снова смонтирован" "Кто пользуется каталогом, показывает fuser -vm" busy
task 12 home u-2 "Только читать, не запускать"
chk "/srv/share с noexec и nosuid, сейчас и в /etc/fstab" "Новые настройки применяет remount" noexec
chk "/srv/share открыт на запись" "Сначала rw, потом проверка" bash -c 'findmnt -rno OPTIONS --mountpoint /srv/share | grep -q "^rw.*noexec"'
task 13 home u-2 "Диск пропал"
chk "boot.txt: две загрузки, одна ждала диск полторы минуты" "systemd-analyze после каждой загрузки" boots
chk "Лишней строки в /etc/fstab нет" "Проверка findmnt --verify должна пройти без ошибок" bash -c '[ -s ~/labs/04/boot.txt ] && ! grep -q "^[^#].*/srv/old" /etc/fstab && sudo findmnt --verify'
task 14 home u-2 "Снимок и откат"
chk "Снимок был, откат сделан, снимка больше нет" "sudo lvs: у снимка заполнена колонка Origin" undone
task 15 home u-2 "Файл подкачки"
chk "/swapfile включён, права 600, записан в /etc/fstab" "swapon --show, ls -l /swapfile" swapf
task 16 star u-2 "Замена диска под томами"
chk "Тома переехали на новый диск, старый выведен из группы" "По порядку: vgextend, pvmove, vgreduce, pvremove" moved
task 17 star u-2 "RAID 5"
chk "/srv/raid5 лежит на RAID 5" "findmnt /srv/raid5, cat /proc/mdstat" r5lvl
chk "Сломанный диск заменён, все диски в строю" "Новый диск: mdadm --add, потом mdadm --wait" r5new
chk "Файлы после замены те же" "raid5.sha256 записан до поломки, шаг 17.3" r5sum
