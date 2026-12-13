#!/usr/bin/env bash
# LabBoost Linux Lab • Bash 4+ • run with bash lab.sh
set -o pipefail
umask 077
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export SYSTEMD_PAGER=cat SYSTEMD_COLORS=0
unset CDPATH
have() { command -v "$1" >/dev/null 2>&1; }
show() {
    printf '\n$'; printf ' %q' "$@"; printf '\n'
    if ! have "$1"; then echo "Missing / 未安装 $1"; return 1; fi
    "$@"
}
overview() {
    echo '=== System / 系统 ==='
    if [[ -r /etc/os-release ]]; then grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release; fi
    show uname -srmo
    show id
    have systemd-detect-virt && show systemd-detect-virt
    show free -h
    show df -h / "$HOME"
    show lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT
    printf '\nPackage manager / 包管理器'
    for p in dnf yum apt-get zypper apk pacman; do have "$p" && printf '  %s' "$p"; done
    printf '\n'
    for p in vim nano tar git gcc python3 ssh nmcli; do
        if have "$p"; then printf '  + %-9s' "$p"; else printf '  - %-9s' "$p"; fi
    done
    printf '\n'
}
network() {
    echo '=== Network / 网络 ==='
    if have ip; then
        local addresses routes
        echo '$ ip -o -4 addr show'
        if addresses=$(ip -o -4 addr show); then
            printf '%s\n' "$addresses"
            if [[ $addresses != *"scope global"* ]]; then
                echo 'No global IPv4 / 检查虚拟网卡是否已连接、DHCP 或静态地址'
            fi
        else echo 'Address query failed / 无法读取地址，请检查权限'; fi
        echo '$ ip -4 route show'
        if routes=$(ip -4 route show); then
            printf '%s\n' "$routes"
            if ! grep -q '^default' <<< "$routes"; then
                echo 'No default route / 仅内网实验可忽略，需出网时复查网关与 NAT'
            fi
        else echo 'Route query failed / 无法读取路由'; fi
    else
        show ifconfig -a
        show route -n
    fi
    have nmcli && show nmcli -t -f DEVICE,TYPE,STATE device status
    if [[ -r /etc/resolv.conf ]]; then
        echo 'DNS / local stub addresses may be normal'
        awk '$1=="nameserver"{print $2; n++} END{if(!n)print "No nameserver in resolv.conf"}' /etc/resolv.conf
    fi
}
ports() {
    if have ss; then show ss -lntu; else show netstat -lntu; fi
    echo '127.0.0.1 = local only / 仅本机。0.0.0.0 = all IPv4 interfaces / 所有 IPv4 接口，仍受防火墙限制。'
    if [[ -d /run/systemd/system ]]; then show systemctl --failed --no-pager; fi
}
service() {
    local name
    read -r -p 'Service / 服务名 (sshd, ssh, httpd, nginx) > ' name || return 1
    [[ $name =~ ^[a-zA-Z0-9][a-zA-Z0-9_.@-]*$ ]] || { echo 'Invalid name'; return 1; }
    [[ $name == *.service ]] || name+=.service
    [[ -d /run/systemd/system ]] || { echo 'systemd unavailable'; return 1; }
    show systemctl --no-pager status "$name" -n 5
    show journalctl --no-pager -u "$name" -n 12
}
permission() {
    local mode d
    read -r -p 'Mode / 输入三位权限 (644, 750) > ' mode || return 1
    [[ $mode =~ ^[0-7]{3}$ ]] || { echo 'Use 000 ... 777'; return 1; }
    local bits=(--- --x -w- -wx r-- r-x rw- rwx)
    printf 'Owner | Group | Others\n'
    for d in 0 1 2; do printf '  %s   ' "${bits[${mode:d:1}]}"; done
    printf '\nchmod %s FILE    # r=4 w=2 x=1\n' "$mode"
}
practice() {
    local dir
    dir=$(mktemp -d "$HOME/LabBoost.XXXXXXXX") || return 1
    mkdir "$dir/work" || return 1
    printf 'alpha 80\nbeta 22\nalpha 443\n' > "$dir/access.txt" || return 1
    echo "Practice directory / 练习目录 $dir"
    echo '在新终端依次练习，再回来按回车。Run in another terminal, then press Enter.'
    printf 'cd %q\n' "$dir"
    echo 'cp access.txt work/copy.txt'
    echo 'chmod 640 work/copy.txt'
    echo 'grep "^alpha " access.txt > work/result.txt'
    echo 'tar -czf work.tar.gz work'
    read -r -p 'Check / 检查 > ' || return 1
    (
        cd "$dir" || exit 1
        score=0
        check() {
            local label=$1
            shift
            if "$@"; then echo "+ $label"; ((score+=1)); else echo "- $label"; fi
        }
        check copy cmp -s access.txt work/copy.txt
        check chmod test "$(stat -c %a work/copy.txt 2>/dev/null)" = 640
        check grep cmp -s <(printf 'alpha 80\nalpha 443\n') work/result.txt
        check archive tar -tzf work.tar.gz work/copy.txt work/result.txt >/dev/null 2>&1 && echo '+ tar' || echo '- tar'
        echo "Score $score/4"
    )
}
snapshot() {
    local dir
    dir=$(mktemp -d "$HOME/LabReport.XXXXXXXX") || return 1
    { date '+%F %T %z'; overview; network; ports; } > "$dir/report.txt" 2>&1
    [[ -s $dir/report.txt ]] || return 1
    echo "Report / 含用户、IP 和端口，分享前检查 $dir/report.txt"
}
pack() {
    local dir out
    read -r -p 'Homework directory / 作业目录绝对路径 > ' dir || return 1
    [[ $dir == /* && -d $dir ]] || { echo 'Invalid path'; return 1; }
    dir=$(cd -P "$dir" && pwd -P) || return 1
    case "$dir" in /|/etc|/etc/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*|/home|/root) echo 'Choose a project folder'; return 1;; esac
    [[ $(cd -P "$HOME" && pwd -P)/ != "$dir/"* ]] || { echo 'Choose a folder below home or another project'; return 1; }
    echo "$dir"
    du -sh "$dir" || return 1
    read -r -p 'Includes hidden files / 包含隐藏文件，请检查隐私。Pack? [y/N] ' answer || return 1
    [[ $answer == y || $answer == Y ]] || return 0
    out=$(mktemp -d "$HOME/LabSubmit.XXXXXXXX") || return 1
    if tar -czf "$out/work.part" -C "$dir" . && tar -tzf "$out/work.part" >/dev/null && mv "$out/work.part" "$out/work.tar.gz"; then
        echo "Saved / 已验证归档 $out/work.tar.gz"
        have sha256sum && sha256sum "$out/work.tar.gz"
    else echo 'Archive failed / 打包失败'; return 1; fi
}
tips() {
    cat <<'HELP'
Files    pwd ; ls -lah ; find . -name '*.txt' ; du -sh .
Text     head -n 10 FILE ; tail -n 20 FILE ; grep -n 'word' FILE
Vim      i 输入 / Esc 退出编辑 / :wq 保存退出 / :q! 放弃修改
Users    whoami ; id ; groups ; getent passwd "$USER"
Network  ip link ; ip addr ; ip route ; nmcli connection show
Service  systemctl is-active NAME ; systemctl is-enabled NAME
Packages rpm -q openssh-server (RHEL) / dpkg -s openssh-server (Debian)
Disk     lsblk -f ; df -h ; findmnt ; df -i
Shell    Tab 补全 / Ctrl+C 停止 / Ctrl+L 清屏 / Ctrl+R 搜索历史
HELP
}
# Shared preview path. Arguments stay separate even for spaces and shell syntax.
ask() { IFS= read -r -p "$1 > " "$2"; }
preview() { printf '  $'; printf ' %q' "$@"; printf '\n'; }
approve_action() {
    local reply
    ask 'Enter 只看 / y 执行' reply && [[ $reply == y || $reply == Y ]]
}
admin=()
(( EUID )) && admin=(sudo)
run_plan() {
    preview "$@"
    approve_action || return 0
    "$@" && echo 'OK / 已执行' || { echo 'Failed / 命令失败，请核对上方提示'; return 1; }
}
distro=$(awk -F= '$1=="ID"{gsub(/"/,"",$2);print $2}' /etc/os-release 2>/dev/null)
major=$(awk -F= '$1=="VERSION_ID"{gsub(/"/,"",$2);split($2,a,".");print a[1]}' /etc/os-release 2>/dev/null)
lesson() {
    local base=$HOME/LinuxLab f
    [[ ! -L $base ]] || { echo 'Skip symlink'; return 1; }
    for f in scripts notes data backup; do
        [[ ! -L $base/$f ]] || { echo 'Skip symlink'; return 1; }
    done
    mkdir -p -- "$base"/{scripts,notes,data,backup} || return 1
    (
        set -C
        for f in "$base/scripts/hello.sh" "$base/notes/lab.md" "$base/data/ports.txt"; do
            [[ ! -e $f && ! -L $f ]] || continue
            case $f in
                */hello.sh) printf '%s\n' '#!/usr/bin/env bash' 'echo "Hello, $USER"' > "$f";;
                */lab.md) printf '# Linux 实训\n## 目标\n## 命令\n## 结果\n## 排错\n' > "$f";;
                *) printf 'ssh 22\nhttp 80\nhttps 443\n' > "$f";;
            esac || exit 1
        done
    ) && echo "Ready / 已就绪 $base"
}
# Discover complete DVD repositories, never treat the toolbox CD as an OS DVD.
dvd_at() {
    local p=$1
    [[ -r $p/repodata/repomd.xml || -r $p/BaseOS/repodata/repomd.xml ]]
}
find_media() {
    local p
    for p in /run/media/*/* /media/*/* /media/* /mnt/* /mnt /media; do
        dvd_at "$p" && printf '%s\n' "$p"
    done
}
mount_dvd() {
    local dev dest
    show lsblk -o NAME,LABEL,TYPE,MOUNTPOINT
    ask 'DVD 设备名，例如 sr0' dev || return
    [[ $dev =~ ^sr[0-9]+$ && -b /dev/$dev ]] || { echo 'Invalid CD device'; return 1; }
    dest=/mnt/LabBoost-$dev
    [[ ! -L $dest && ! -e $dest ]] || { echo "目录已存在，请检查 $dest"; return 1; }
    preview "${admin[@]}" mkdir "$dest"
    preview "${admin[@]}" mount -o ro,nodev,nosuid,noexec "/dev/$dev" "$dest"
    approve_action || return 0
    "${admin[@]}" mkdir "$dest" && "${admin[@]}" mount -o ro,nodev,nosuid,noexec "/dev/$dev" "$dest" && echo "$dest"
}
# Only compare mirrors of the installed distribution. Require both metadata sets.
choose_mirror() {
    local host path arch part secs total best=99999999 winner='' tmp
    arch=$(uname -m)
    case "$distro:$major:$arch" in
        rocky:[89]:x86_64|rocky:[89]:aarch64) path=rocky;;
        almalinux:[89]:x86_64|almalinux:[89]:aarch64) path=almalinux;;
        *) echo '此系统不使用第三方替代仓库。RHEL 请选 DVD 或原有授权源。'; return 1;;
    esac
    have curl || { echo '需要 curl'; return 1; }
    tmp=$(mktemp -d) || return 1
    for host in mirrors.tuna.tsinghua.edu.cn mirrors.aliyun.com mirrors.ustc.edu.cn; do
        total=0
        for part in BaseOS AppStream; do
            secs=$(curl -q -fsS --max-time 5 --connect-timeout 2 -o "$tmp/meta" -w '%{time_total}' "https://$host/$path/$major/$part/$arch/os/repodata/repomd.xml") &&
                grep -q '<repomd' "$tmp/meta" || { total=0; break; }
            (( total += 1 + $(LC_ALL=C awk -v n="$secs" 'BEGIN{print int(n*1000)}') ))
        done
        echo "$host  $total ms (0 = 不可用)"
        if (( total > 0 && total < best )); then best=$total; winner=$host; fi
    done
    rm -f -- "$tmp/meta"; rmdir "$tmp"
    [[ $winner ]] || { echo '无可用镜像，未改变原有配置'; return 1; }
    urls=("https://$winner/$path/$major/BaseOS/$arch/os" "https://$winner/$path/$major/AppStream/$arch/os")
}
install_lab() {
    local pm mode dvd p url i=0 tmp rc id
    local -a urls=() opts=() wanted missing=() media=() pending=()
    wanted=(vim-enhanced nano wget curl tar gzip zip unzip tree bash-completion iproute iputils net-tools bind-utils traceroute lsof openssh-clients rsync git gcc make python3)
    if have dnf; then pm=dnf; elif have yum; then pm=yum
    else echo '仅支持 DNF/YUM，家目录模板可单独生成'; return 1; fi
    have rpm || return 1
    for p in "${wanted[@]}"; do rpm -q "$p" >/dev/null || missing+=("$p"); done
    echo "缺少 ${#missing[@]} 项  ${missing[*]}"
    (( ${#missing[@]} )) || return 0
    mapfile -t media < <(find_media)
    printf 'DVD  %s\n' "${media[@]:-未找到已挂载的完整安装盘}"
    echo '1 DVD (默认)   2 当前已配置源   3 国内测速 (Rocky/Alma 8/9)   0 返回'
    ask 'Source' mode || return
    case ${mode:-1} in
        1) ask "匹配系统版本与架构的 DVD 路径 [${media[0]:-无}]" dvd || return
           dvd=${dvd:-${media[0]}}
           if [[ ! $dvd =~ ^/[a-zA-Z0-9._/-]+$ ]] || ! dvd_at "$dvd"; then
               echo '请先挂载完整系统 DVD，路径避免空格。工具盘和 Boot ISO 不含软件包。'; return 1
           fi
           for p in "$dvd/BaseOS" "$dvd/AppStream" "$dvd"; do
               [[ -r $p/repodata/repomd.xml ]] && urls+=("file://$p")
           done;;
        2) echo '使用当前启用的仓库，可能联网';;
        3) choose_mirror || return 1;;
        *) return 0;;
    esac
    if (( ${#urls[@]} )); then
        if [[ $pm == dnf ]]; then
            opts=('--disablerepo=*' '--setopt=localpkg_gpgcheck=1')
            for url in "${urls[@]}"; do
                id=labboost$((++i))
                opts+=("--repofrompath=$id,$url" "--enablerepo=$id" "--setopt=$id.gpgcheck=1")
            done
        else
            echo "临时 YUM 仓库（仅本次，启用签名校验） ${urls[*]}"
            opts=('--setopt=reposdir=<临时目录>')
        fi
    fi
    preview "${admin[@]}" "$pm" "${opts[@]}" install -y --skip-broken "${missing[@]}"
    echo '确认来源可信、版本匹配后安装。缺失或冲突项可能跳过。'
    approve_action || return 0
    if [[ $pm == yum && ${#urls[@]} -gt 0 ]]; then
        tmp=$("${admin[@]}" mktemp -d /var/tmp/labboost.XXXXXXXX) || return 1
        [[ $tmp =~ ^/var/tmp/labboost\.[a-zA-Z0-9]+$ ]] || return 1
        opts=("--setopt=reposdir=$tmp" '--disablerepo=*' '--enablerepo=labboost*')
        for url in "${urls[@]}"; do
            printf '[labboost%d]\nname=LabDVD\nbaseurl=%s\nenabled=1\ngpgcheck=1\n' "$((++i))" "$url"
        done | "${admin[@]}" tee "$tmp/dvd.repo" >/dev/null || return 1
    fi
    "${admin[@]}" "$pm" "${opts[@]}" install -y --skip-broken "${missing[@]}"
    rc=$?
    if [[ $tmp ]]; then "${admin[@]}" rm -f -- "$tmp/dvd.repo"; "${admin[@]}" rmdir "$tmp"; fi
    for p in "${missing[@]}"; do rpm -q "$p" >/dev/null || pending+=("$p"); done
    echo "安装退出码 $rc  未安装 ${#pending[@]} 项  ${pending[*]}"
    (( rc == 0 && ${#pending[@]} == 0 ))
}
ipv4() {
    local a
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    for a in ${1//./ }; do [[ $a == 0 || $a != 0* ]] && (( 10#$a <= 255 )) || return 1; done
}
cidr() { [[ $1 == */* && ${1#*/} =~ ^([0-9]|[12][0-9]|3[0-2])$ ]] && ipv4 "${1%/*}"; }
ipnum() {
    local a b c d
    IFS=. read -r a b c d <<< "$1"
    echo "$((a<<24 | b<<16 | c<<8 | d))"
}
dotted() { printf '%d.%d.%d.%d' "$((($1>>24)&255))" "$((($1>>16)&255))" "$((($1>>8)&255))" "$(($1&255))"; }
subnet() {
    local addr n mask ip lo hi
    ask 'IPv4/CIDR 如 192.168.10.6/26' addr && cidr "$addr" || return 1
    n=${addr#*/}; ip=$(ipnum "${addr%/*}")
    mask=$(( (4294967295 << (32-n)) & 4294967295 ))
    lo=$((ip & mask)); hi=$((lo | (4294967295 ^ mask)))
    echo "Mask $(dotted "$mask")  Network $(dotted "$lo")/$n"
    if (( n < 31 )); then
        echo "Broadcast $(dotted "$hi")  Hosts $((hi-lo-1))"
        ((lo++,hi--))
    else echo '点对点 / 单地址'; fi
    echo "$(dotted "$lo") - $(dotted "$hi")"
}
net_change() {
    local op=$1 uuid dev name ip gw dns route a trial orig
    local -a changes=()
    have nmcli || { echo '需要 NetworkManager / nmcli'; return 1; }
    show nmcli -f NAME,UUID,DEVICE connection show --active || return 1
    ask '活动以太网卡名 (ens33)' dev || return
    [[ $dev =~ ^[a-zA-Z0-9_.][a-zA-Z0-9_.-]*$ && $dev != lo ]] || return 1
    [[ $(LC_ALL=C nmcli -t -f DEVICE,TYPE device status | grep -Fx "$dev:ethernet") ]] || return 1
    uuid=$(nmcli -t -f UUID,DEVICE connection show --active | awk -F: -v d="$dev" '$2==d{print $1;exit}')
    [[ $uuid =~ ^[a-fA-F0-9-]{36}$ ]] || { echo '未找到活动连接'; return 1; }
    name="LabBoost-$(date +%s)-$RANDOM"
    case $op in
        2) ask '静态地址 (192.168.10.10/24)' ip && cidr "$ip" || return 1
           ask '网关 (可空)' gw && { [[ ! $gw ]] || ipv4 "$gw"; } || return 1
           changes=(ipv4.method manual ipv4.addresses "$ip" ipv4.gateway "$gw")
           [[ ! $gw ]] || changes+=(ipv4.never-default no);;
        3) changes=(ipv4.method auto ipv4.addresses '' ipv4.gateway '' ipv4.dns '' ipv4.ignore-auto-dns no);;
        4) ask 'DNS IPv4 (空格分隔，留空恢复自动)' dns || return
           [[ $dns =~ ^[0-9.\ ]*$ ]] || return 1
           for a in $dns; do ipv4 "$a" || return 1; done
           changes=(ipv4.dns "$dns" ipv4.ignore-auto-dns no)
           [[ ! $dns ]] || changes+=(ipv4.ignore-auto-dns yes);;
        5|6) show ip -4 route
           ask '目标网络 (10.10.0.0/16)' route && cidr "$route" || return 1
           ask '下一跳 IPv4' gw && ipv4 "$gw" || return 1
           if [[ $op == 5 ]]; then changes=(+ipv4.routes "$route $gw"); else changes=(-ipv4.routes "$route $gw"); fi;;
        *) return 1;;
    esac
    echo '仅在虚拟机本地控制台操作，切换会断网。新配置默认不开机连接。原配置恢复命令'
    preview "${admin[@]}" nmcli connection up uuid "$uuid" ifname "$dev"
    [[ ! $SSH_CONNECTION && ! $SSH_TTY ]] || { echo 'SSH 会话不切换网络'; return 1; }
    # Clone is kept in memory, then marked non-autoconnect before activation.
    preview "${admin[@]}" nmcli connection clone --temporary uuid "$uuid" "$name"
    preview "${admin[@]}" nmcli connection modify --temporary id "$name" connection.autoconnect no "${changes[@]}"
    preview "${admin[@]}" nmcli connection up id "$name" ifname "$dev"
    approve_action || return 0
    "${admin[@]}" nmcli connection clone --temporary uuid "$uuid" "$name" || return 1
    trial=$(nmcli -t -f UUID,NAME connection show | awk -F: -v t="$name" '$2==t{print $1}')
    [[ $trial =~ ^[a-fA-F0-9-]{36}$ && $trial != "$uuid" ]] || return 1
    if "${admin[@]}" nmcli connection modify --temporary uuid "$trial" connection.autoconnect no "${changes[@]}" &&
       "${admin[@]}" nmcli -w 25 connection up uuid "$trial" ifname "$dev"; then
        show nmcli -f IP4 device show "$dev"
        echo '请核对实际 IP、路由和 DNS。t 本次使用 / p 保存并优先自动连接 / 回车还原'
        IFS= read -r -t 45 orig || orig=''
        case $orig in
            t) echo "当前临时连接 $name，重启后失效"; return 0;;
            p) "${admin[@]}" nmcli connection modify uuid "$trial" connection.autoconnect yes connection.autoconnect-priority 999 && return 0;;
        esac
    fi
    echo '正在切回原连接'
    "${admin[@]}" nmcli -w 25 connection up uuid "$uuid" ifname "$dev" &&
        "${admin[@]}" nmcli connection delete uuid "$trial" || { echo "恢复失败，请手动启用 $uuid"; return 1; }
}
net_menu() {
    local op host uuid
    echo '1 状态  2 静态 IP  3 DHCP  4 DNS  5 加路由  6 减路由'
    echo '7 子网计算  8 域名解析  9 切换已有连接  0 返回'
    ask 'Network' op || return
    case $op in
        1) network;;
        2|3|4|5|6) net_change "$op";;
        7) subnet;;
        8) ask '域名' host && [[ $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] && run_plan getent ahostsv4 "$host";;
        9) [[ ! $SSH_CONNECTION && ! $SSH_TTY ]] || return 1
           show nmcli -f NAME,UUID,DEVICE connection show || return 1
           ask '连接 UUID (切换可能中断网络)' uuid && [[ $uuid =~ ^[a-fA-F0-9-]{36}$ ]] &&
               run_plan "${admin[@]}" nmcli connection up uuid "$uuid";;
        *) return 0;;
    esac
}
account() { ask "$1" "$2" && [[ ${!2} =~ ^[a-z_][a-z0-9_-]{0,30}$ ]]; }
file_arg() { ask '个人文件或目录的绝对路径' path && [[ $path == /* && $path != / ]]; }
mini() {
    local op user group path mode dest
    echo '1 查用户  2 新用户  3 建组  4 加入附加组  5 改自己的密码  6 权限换算'
    echo '7 chmod  8 chgrp  9 新目录  10 新文件  11 复制文件  12 查占用'
    echo '13 磁盘与挂载  14 挂载 DVD  15 转 LF 副本  16 校验  17 解挂工具挂载的 DVD'
    echo '18 文件详情  19 作业归档  20 文件改名或移动'
    echo '21 查文件  22 比较文本  23 查看末尾  24 语法检查'
    echo '25 查看 RPM 归属  26 查包版本  27 查归档目录  28 当前用户进程  0 返回'
    ask 'Tools' op || return
    case $op in
        1) account 用户名 user && run_plan id "$user";;
        2) account 新用户名 user && run_plan "${admin[@]}" useradd -m "$user";;
        3) account 新组名 group && run_plan "${admin[@]}" groupadd "$group";;
        4) account 用户名 user && account 附加组名 group && run_plan "${admin[@]}" usermod -aG "$group" "$user";;
        5) run_plan passwd;;
        6) permission;;
        7) file_arg && ask '权限 000-777' mode && [[ $mode =~ ^[0-7]{3}$ ]] && run_plan chmod "$mode" -- "$path";;
        8) file_arg && account 组名 group && run_plan chgrp "$group" -- "$path";;
        9) file_arg && run_plan mkdir -p -- "$path";;
        10) file_arg && [[ ! -e $path && ! -L $path ]] && run_plan touch -- "$path";;
        11|20) file_arg && ask '新路径' dest && [[ $dest == /* && ! -e $dest && ! -L $dest ]] || return 1
            if [[ $op == 11 ]]; then run_plan cp -n -- "$path" "$dest"; else run_plan mv -n -- "$path" "$dest"; fi;;
        12) file_arg && run_plan du -sh -- "$path";;
        13) show lsblk -f; show df -h; show df -i;;
        14) mount_dvd;;
        15) file_arg && [[ -f $path && ! -e $path.lf && ! -L $path.lf ]] || return 1
            printf "  sed 's/\\\\r$//' -- %q > %q\n" "$path" "$path.lf"
            approve_action || return 0
            (set -C; sed 's/\r$//' -- "$path" > "$path.lf");;
        16) file_arg && run_plan sha256sum -- "$path";;
        17) ask '设备名 sr0' dest && [[ $dest =~ ^sr[0-9]+$ ]] || return 1
            path=/mnt/LabBoost-$dest
            preview "${admin[@]}" umount "$path"; preview "${admin[@]}" rmdir "$path"
            approve_action || return 0
            "${admin[@]}" umount "$path" && "${admin[@]}" rmdir "$path";;
        18) file_arg && run_plan stat -- "$path";;
        19) pack;;
        21) file_arg && [[ -d $path ]] && ask '文件名模式 (*.txt)' dest && [[ $dest ]] && run_plan find "$path" -maxdepth 5 -type f -iname "$dest" -print;;
        22) file_arg && [[ -f $path ]] && ask '另一个文本文件绝对路径' dest && [[ $dest == /* && -f $dest ]] || return 1
            preview diff -u -- "$path" "$dest"
            approve_action || return 0
            diff -u -- "$path" "$dest"
            case $? in 0) echo '内容相同';; 1) echo '存在差异';; *) return 1;; esac;;
        23) file_arg && [[ -f $path ]] && run_plan tail -n 30 -- "$path";;
        24) file_arg && [[ -f $path ]] && run_plan bash --noprofile --norc -n -- "$path";;
        25) file_arg && run_plan rpm -qf "$path";;
        26) ask 'RPM 包名' dest && [[ $dest =~ ^[a-zA-Z0-9][a-zA-Z0-9._+-]*$ ]] && run_plan rpm -q "$dest";;
        27) file_arg && [[ -f $path ]] && run_plan tar -tf "$path";;
        28) run_plan ps -u "$UID" -o pid,comm,%cpu,%mem --sort=-%mem;;
        *) return 0;;
    esac
}
diagnose() {
    local err
    ask '粘贴一行错误（请去掉密码），回车进行本机检查' err || return
    case ${err,,} in
        '') health; network; ports;;
        *'command not found'*|*未找到命令*) echo '命令可能未安装。检查 command -v 命令名，用 dnf provides "*/命令名" 查找所属包。';;
        *'permission denied'*|*权限不够*) echo '用 id、namei -l 路径 检查每层目录和文件权限；检查 getenforce 和挂载参数。';;
        *'no such file'*|*没有那个文件*) echo '用 pwd、ls -la 检查路径、大小写和脚本首行解释器。';;
        *'bad interpreter'*|*'^m'*) echo '用 head -1 文件 | cat -v 检查解释器和 CRLF，可用小工具 15 转换副本。';;
        *'address already in use'*|*地址已在使用*) echo '端口已占用，按 3 查看本机监听端口，检查服务配置。';;
        *'no space left'*|*设备上没有空间*) echo '小工具 13 查看 df -h 和 df -i，分别排查空间与 inode。';;
        *'resolve'*|*'name resolution'*|*域名解析*) echo '按 2 查看 DNS 和路由，再用 N → 8 核对实验域名。';;
        *'network is unreachable'*|*'no route to host'*|*网络不可达*) echo '先检查虚拟网卡连接和网络模式，再按 2 核对 IP、前缀及默认网关。';;
        *repomd*|*'no match for argument'*|*'valid baseurl'*|*'metadata for repo'*) echo '确认 DVD 版本、架构、AppStream 和实际挂载目录，按 R 复查。';;
        *'failed to start'*|*'failed with result'*) echo '按 4 输入服务名，查看最近日志和单元状态。';;
        *) echo '未匹配离线规则。请核对第一条报错和上下文。';;
    esac
}
health() {
    local pct m count=0
    overview
    pct=$(df -P / | awk 'NR==2{print $5+0}')
    if [[ $pct ]] && ((pct>=90)); then echo "WARN 根分区使用率 $pct%"; ((count++)); fi
    m=$(awk '/MemTotal:/{t=$2} /MemAvailable:/{a=$2} END{if(t && a) print int(a*100/t)}' /proc/meminfo)
    if [[ $m ]] && ((m<10)); then echo "WARN 内存可用 $m%"; ((count++)); fi
    if [[ -d /run/systemd/system ]]; then
        show systemctl --failed --no-pager
        if ! systemctl is-active --quiet NetworkManager; then echo 'WARN NetworkManager 未运行，自动切换不可用'; ((count++)); fi
    fi
    if have ip; then
        local line
        if ! line=$(ip -4 route show default 2>/dev/null); then echo '无法读取路由'
        elif [[ ! $line ]]; then echo '提示 没有 IPv4 默认路由，仅内网时可能正常'; fi
    fi
    echo "资源与网络管理器告警 $count 项。软件清单 + 已有 / - 未发现。"
}
# Appearance is opt-in. All shell features run in a child with a private rc.
look_palette() {
    local -a names=(Sakura Aurora Glacier Citrus Lavender Ocean Rose Mint)
    local -a fg=(218 87 153 220 183 75 211 121) alt=(147 111 117 214 207 45 217 159)
    local -a top=(b4ceff 101633 789ccf f8ab79 c2b9fa 051933 522343 88d5cb)
    local -a sky=(ffdce6 42629b d7efff fff2c4 ffe7fc 145b83 e6909d efffde)
    local -a hills=(7677bb 22446e 608cba c17265 7761ad 0a355e a84872 419d96)
    local -a near=(484578 132044 254475 713a50 44367d 021c39 521e4b 24516b)
    local -a accents=(pink teal blue orange purple blue red green)
    local k=$(($1-1))
    name=${names[k]}; c1=${fg[k]}; c2=${alt[k]}; high=${top[k]}; low=${sky[k]}
    ridge=${hills[k]}; lake=${near[k]}; accent=${accents[k]}
    style=default; ink=252; base=235
    case $name in Aurora|Ocean|Rose) style=prefer-dark;; *) ink=236; base=255;; esac
}
look_wall() {
    # Original 16:9 vector scene. The background stays readable on both sides.
    local i x y w
    cat <<SVG
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1920 1080" width="1920" height="1080">
<defs>
<linearGradient id="sky" x2="0" y2="1"><stop stop-color="#$high"/><stop offset=".64" stop-color="#$low"/><stop offset="1" stop-color="#$ridge"/></linearGradient>
<linearGradient id="lake" x2="0" y2="1"><stop stop-color="#$low"/><stop offset="1" stop-color="#$ridge"/></linearGradient>
<radialGradient id="glow"><stop stop-color="#fff8db" stop-opacity=".73"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
<path id="m" d="M430 671 L712 594 811 542 960 484 1070 403 1150 330 1216 331 1290 407 1374 475 1510 556 1705 621 1920 677Z"/>
<path id="ice" d="M960 484 L1070 403 1150 330 1216 331 1290 407 1374 475 1262 415 1298 464 1212 394 1229 442 1179 391 1110 459 1133 403 1044 462 1074 416Z"/>
</defs>
<rect width="1920" height="1080" fill="url(#sky)"/>
<circle cx="1435" cy="347" r="395" fill="url(#glow)"/><circle cx="1435" cy="347" r="105" fill="#fff6da"/>
<g fill="#fff" opacity=".72">
SVG
    for ((i=1;i<=65;i++)); do
        printf '<circle cx="%s" cy="%s" r="%s"/>\n' "$((i*i*77%1919))" "$((i*113%392))" "$((1+i%3))"
    done
    cat <<SVG
</g>
<use xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="#m" fill="#$ridge"/>
<path fill="#$lake" opacity=".3" d="M430 671L712 594 811 542 960 484 1070 403 1150 330 1091 496 1123 478 914 671Z"/>
<use xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="#ice" fill="#fff7f2"/>
<path fill="#$lake" opacity=".62" d="M0 464Q270 550 440 550T874 676H0M1920 550Q1684 551 1410 676H1920"/>
<rect y="672" width="1920" height="408" fill="url(#lake)"/>
<g transform="translate(0 1344) scale(1 -1)" opacity=".17"><use xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="#m" fill="#$ridge"/></g>
<g stroke="#fffbe7" stroke-linecap="round">
SVG
    for ((i=1;i<=85;i++)); do
        x=$((1300+i*i*71%245)); y=$((675+i*47%380)); w=$((8+i*67%91))
        printf '<path opacity=".%d" stroke-width="%d" d="M%d %dh%d"/>\n' "$((i%6+1))" "$((1+i%4))" "$x" "$y" "$w"
    done
    cat <<SVG
</g>
<path fill="#$lake" d="M0 570Q267 604 398 675L660 708 0 733ZM1920 732L1538 768 1920 792ZM0 924Q250 927 445 1004L822 1080H0"/>
<g fill="none" stroke="#$lake" stroke-width="4" stroke-linecap="round"><path d="M679 396q15 -3 22 10q6 -16 21 -19M745 357q10 2 16 9q7 -11 16 -12M613 350q15 -2 22 9q5 -15 18 -15"/></g>
</svg>
SVG
}
look_shell() (
    local dir
    dir=$(mktemp -d) || return 1
    trap 'rm -f -- "$dir/rc"; rmdir "$dir"' EXIT
    cat > "$dir/rc" <<'RC'
# User-selected session only. No persistent startup hooks.
if [[ $LB_PARTS == *2* ]]; then
    if command -v dircolors >/dev/null; then
        export LS_COLORS="di=01;38;5;${LB_A}:ln=38;5;${LB_B}:ex=01;32:*.gz=01;33:*.zip=01;33:*.sh=01;35"
    fi
    alias ls='ls --color=auto'
    alias ll='ls -alh --color=auto'
    alias grep='grep --color=auto'
fi
lb_prompt() {
    local result=$? branch='' clock='' flag='' head='' path='' mark=''
    local a="\[\e[38;5;${LB_A}m\]" b="\[\e[38;5;${LB_B}m\]" z='\[\e[0m\]'
    if [[ $LB_PARTS == *3* ]]; then
        clock='\A '
        ((result==0)) || flag="\[\e[31m\]exit $result$z "
        if command -v git >/dev/null; then
            branch=$(git symbolic-ref --short -q HEAD 2>/dev/null) || branch=''
            [[ ! $branch ]] || branch=" [$branch]"
        fi
    fi
    # Expand branch data as a variable in PS1, never as prompt source.
    LB_BRANCH=$branch
    if [[ $LB_PARTS == *1* ]]; then
        case $LB_LAYOUT in
            1) head="\[\e[48;5;${LB_A};38;5;234m\] \u@\h $z"; path="\[\e[48;5;${LB_B};38;5;234m\] \w $z"; mark='\n\$ ';;
            2) head="$a\u@\h$z"; path=" $b\w$z"; mark=' \$ ';;
            3) head="$a[\h]$z"; path=" $b\W$z"; mark=' > ';;
            4) head="$a\u$z"; path=" $b:: \w$z"; mark='\n  \$ ';;
        esac
    else mark='\u@\h:\w\$ '; fi
    PS1="$flag$clock$head$path$b"'${LB_BRANCH}'"$z$mark"
    return "$result"
}
PROMPT_COMMAND=lb_prompt
RC
    echo '临时 Bash 已开启 • exit 返回工具箱 • 桌面选项需另按 R 还原'
    LB_A=$c1 LB_B=$c2 LB_PARTS=$parts LB_LAYOUT=$layout bash --noprofile --rcfile "$dir/rc" -i
)
look_available() {
    if (( EUID == 0 )) || ! have gsettings || [[ ! $DISPLAY && ! $WAYLAND_DISPLAY ]] ||
       [[ ${XDG_CURRENT_DESKTOP^^} != *GNOME* ]]; then
        echo '未找到普通用户的 GNOME 图形会话，跳过桌面和终端配置。请勿 sudo 启动整个工具箱。'
        return 1
    fi
    [[ ! -L $stash ]] && mkdir -p "$stash" && [[ -O $stash ]] && chmod 700 "$stash"
}
# Per-key first-use snapshots survive switching palettes. Never source saved values.
look_set() {
    local group=$1 schema=$2 key=$3 value=$4 before file after
    file="$stash/$group-$key.save"
    before=$(gsettings get "$schema" "$key" 2>/dev/null) &&
        [[ $(gsettings writable "$schema" "$key" 2>/dev/null) == true ]] || { echo "跳过 $key (不支持或被锁定)"; return; }
    [[ ! -L $file ]] || return 1
    if [[ ! -f $file ]]; then
        (set -C; printf '%s\n%s\n%s\n' "$schema" "$key" "$before" > "$file") || return 1
    elif [[ $(head -1 "$file") != "$schema" ]]; then
        echo '默认终端配置已更换，请先恢复旧配置'; return 1
    fi
    if gsettings set "$schema" "$key" "$value" &&
       after=$(gsettings get "$schema" "$key") && [[ $after == "$value" ]]; then
        echo "+ $key"; ((applied+=1))
    else
        echo "未验证 $key，尝试恢复"
        gsettings set "$schema" "$key" "$before" || echo '请使用 R 重试恢复'
    fi
}
look_restore() {
    local file group schema key old total=0
    for file in "$stash"/*.save; do
        [[ -f $file && ! -L $file ]] || continue
        group=${file##*/}; group=${group:0:1}
        [[ $parts == *"$group"* ]] || continue
        { IFS= read -r schema && IFS= read -r key && IFS= read -r old; } < "$file" || { echo "损坏的记录 $file"; continue; }
        case $schema in org.gnome.desktop.interface|org.gnome.desktop.background|org.gnome.Terminal.Legacy.Profile:*) ;; *) continue;; esac
        if gsettings set "$schema" "$key" "$old" && [[ $(gsettings get "$schema" "$key") == "$old" ]]; then
            rm -- "$file" && ((total+=1))
        else echo "恢复失败，保留备份 $key"; fi
    done
    echo "已恢复 $total 项。"
}
look_desktop() {
    local iface=org.gnome.desktop.interface bg=org.gnome.desktop.background profile term wall uri applied=0
    if [[ $parts == *4* ]]; then
        profile=$(gsettings get org.gnome.Terminal.ProfilesList default 2>/dev/null)
        profile=${profile//\'/}
        if [[ $profile =~ ^[0-9a-fA-F-]{36}$ ]]; then
            term=org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$profile/
            if [[ $style == prefer-dark ]]; then
                look_set 4 "$term" background-color "'#$lake'"
                look_set 4 "$term" foreground-color "'#f6f6ff'"
            else
                look_set 4 "$term" background-color "'#faf9ff'"
                look_set 4 "$term" foreground-color "'#$lake'"
            fi
            look_set 4 "$term" use-theme-colors false
        else echo '未找到 GNOME Terminal 默认配置，保留终端底色'; fi
    fi
    if [[ $parts == *5* ]]; then
        look_set 5 "$iface" color-scheme "'$style'"
        look_set 5 "$iface" accent-color "'$accent'"
        if [[ $style == prefer-dark ]]; then look_set 5 "$iface" gtk-theme "'Adwaita-dark'"
        else look_set 5 "$iface" gtk-theme "'Adwaita'"; fi
    fi
    if [[ $parts == *6* ]]; then
        wall=$stash/$name.svg
        if [[ ! -L $wall ]] && look_wall > "$wall.tmp.$$" && mv -f -- "$wall.tmp.$$" "$wall"; then
            uri=${wall//%/%25}; uri=${uri// /%20}; uri=${uri//#/%23}; uri=${uri//\'/%27}
            look_set 6 "$bg" picture-uri "'file://$uri'"
            look_set 6 "$bg" picture-uri-dark "'file://$uri'"
            look_set 6 "$bg" picture-options "'zoom'"
        fi
    fi
    if [[ $parts == *7* ]]; then
        look_set 7 "$iface" font-name "'Sans 11'"
        look_set 7 "$iface" monospace-font-name "'Monospace 12'"
    fi
    if [[ $parts == *8* ]]; then
        look_set 8 "$iface" clock-format "'24h'"
        look_set 8 "$iface" clock-show-date true
        look_set 8 "$iface" clock-show-weekday true
        look_set 8 "$iface" cursor-size 28
    fi
    if [[ $parts == *9* ]]; then look_set 9 "$iface" enable-animations false; fi
    echo "已验证 $applied 个设置。T → R 可还原，部分应用重开后生效。"
}
theme() {
    local i pick mode parts layout=1 name c1 c2 high low ridge lake accent style ink base
    local stash="$HOME/.local/share/labboost-look"
    echo 'Appearance   /   终端与桌面'
    echo '1 提示符  2 文件配色  3 时间、Git 分支与错误码（临时 Bash）'
    echo '4 GNOME Terminal 默认配色  5 明暗与强调色  6 山湖壁纸'
    echo '7 字体  8 时钟与光标  9 减少动画（4–9 写入当前 GNOME 用户设置）'
    echo 'A 一键开启 Sakura 全套  C 选择模块  S 只开临时终端  R 还原  0 返回'
    ask 'Style' mode || return
    case ${mode,,} in
        a) parts=123456789; pick=1;;
        r) look_available || return 1
           ask '输入 all 恢复全部桌面设置，或输入编号如 56，回车取消' parts || return
           [[ $parts != all ]] || parts=456789
           [[ $parts =~ ^[4-9]+$ ]] || return 0
           look_restore; return;;
        c|s)
            if [[ ${mode,,} == s ]]; then parts=123
            else ask '输入组合如 136（回车取消）' parts && [[ $parts =~ ^[1-9]+$ ]] || return 0; fi
            for i in {1..8}; do
                look_palette "$i"
                printf '%d  %-10s \033[48;5;%s;38;5;234m user@lab \033[48;5;%sm ~/LinuxLab \033[0m  %s\n' "$i" "$name" "$c1" "$c2" "$style"
            done
            ask '颜色 1-8' pick && [[ $pick =~ ^[1-8]$ ]] || return 0
            if [[ $parts == *1* ]]; then
                ask '布局 1 分段 2 单行 3 紧凑 4 双行' layout && [[ $layout =~ ^[1-4]$ ]] || return 0
            fi
            echo "选中模块 $parts  •  4–9 会保留到手动还原"
            approve_action || return 0;;
        *) return 0;;
    esac
    look_palette "$pick"
    if [[ $parts =~ [4-9] ]] && look_available; then look_desktop; fi
    if [[ $parts =~ [123] ]]; then look_shell; fi
}
sources() {
    local mode
    show lsblk -o NAME,TYPE,LABEL,MOUNTPOINT
    echo '已识别 DVD'; find_media
    echo '1 挂载系统 DVD  2 选择来源并安装缺少的软件  3 仅测速  0 返回'
    ask 'Repository' mode || return
    case "$mode" in 1) mount_dvd;; 2) install_lab;; 3) local -a urls; choose_mirror && printf '%s\n' "${urls[@]}";; esac
}
setup_lab() {
    echo "准备 $HOME/LinuxLab/{scripts,notes,data,backup}，写入示例脚本、笔记模板、样例数据。已有文件保留。"
    echo 'y 初始化目录并进入软件安装 / f 只建目录和样例 / 回车取消'
    local answer
    ask 'Setup' answer || return
    case $answer in y) lesson && install_lab;; f) lesson;; esac
}
# Command Studio. Plans contain only connector, numeric operation and a single
# literal argument per step. Preview and execution share the same argv builder.
craft_args() {
    local op=$1 val=$2
    argv=()
    [[ $val != *[[:cntrl:]]* && ${#val} -le 2048 ]] || return 1
    case $op in
        1|2|3|4|5) [[ $val == /* ]] || return 1;;
        6|7|8|9|10|11|12|13|14|15|26|27|28|29|30|31|32|33|34|35|36|37|38|39|40) [[ ! $val ]] || return 1;;
        16) [[ $val =~ ^[a-zA-Z0-9][a-zA-Z0-9_@.-]{0,100}$ ]] || return 1;;
        17|18|19|20|21) [[ $val ]] || return 1;;
        22|23|24|25) [[ $val =~ ^[1-9][0-9]{0,4}$ ]] || return 1;;
        *) return 1;;
    esac
    case $op in
        1) argv=(cat -- "$val");;
        2) argv=(find "$val" -maxdepth 5 -type f -print);;
        3) argv=(du -ah --max-depth=1 -- "$val");;
        4) argv=(ls -lah -- "$val");;
        5) argv=(test -f "$val");;
        6) argv=(ip -o -4 addr show);;
        7) argv=(ip -4 route show);;
        8) argv=(ss -lntu);;
        9) argv=(ps -eo pid,user,comm,%cpu,%mem --sort=-%cpu);;
        10) argv=(df -h);;
        11) argv=(systemctl --no-pager --failed --no-legend);;
        12) argv=(rpm -qa);;
        13) argv=(id);;
        14) argv=(date '+%F %T');;
        15) argv=(free -h);;
        16) argv=(journalctl --no-pager -n 300 -u "$val");;
        17) argv=(printf '%s\n' "$val");;
        18) argv=(grep -Fi -- "$val");;
        19) argv=(grep -Fiv -- "$val");;
        20) argv=(grep -E -- "$val");;
        21) argv=(grep -Eo -- "$val");;
        22) argv=(awk -v "col=$val" 'NF >= col {print $col}');;
        23) argv=(cut -d : -f "$val");;
        24) argv=(sed -n "1,${val}p");;
        25) argv=(tail -n "$val");;
        26) argv=(sort);;
        27) argv=(sort -u);;
        28) argv=(sort -nr);;
        29) argv=(sort -hr);;
        30) argv=(uniq -c);;
        31) argv=(wc -l);;
        32) argv=(wc -w);;
        33) argv=(tr '[:upper:]' '[:lower:]');;
        34) argv=(sed '/^[[:space:]]*$/d');;
        35) argv=(sed '/^[[:space:]]*#/d');;
        36) argv=(nl -ba);;
        37) argv=(awk '{sum += $1} END {print sum+0}');;
        38) argv=(awk '{print $NF}');;
        39) argv=(sed '1d');;
        40) argv=(sort -n);;
    esac
}
craft_valid() {
    local i
    (( ${#ops[@]} > 0 && ${#ops[@]} <= 32 )) || return 1
    for ((i=0;i<${#ops[@]};i++)); do
        craft_args "${ops[i]}" "${vals[i]}" || return 1
        case ${links[i]} in
            START) (( i==0 && ops[i]<=17 )) || return 1;;
            '|') (( i>0 && ops[i]>=18 )) || return 1;;
            '&&'|'||'|';') (( i>0 && ops[i]<=17 )) || return 1;;
            *) return 1;;
        esac
    done
}
craft_render() {
    local item
    printf '%s' "${argv[0]}"
    for item in "${argv[@]:1}"; do
        if [[ $item =~ ^[A-Za-z0-9_./:@%+=,-]+$ ]]; then printf ' %s' "$item"
        elif [[ $item == *"'"* ]]; then printf ' %q' "$item"
        else printf " '%s'" "$item"; fi
    done
}
craft_print() {
    local i
    craft_valid || return 1
    printf 'set -o pipefail\n'
    for ((i=0;i<${#ops[@]};i++)); do
        craft_args "${ops[i]}" "${vals[i]}" || return 1
        if ((i)); then printf ' %s ' "${links[i]}"; fi
        craft_render
    done
    printf '\n'
}
craft_pick() {
    local side=$1
    if [[ $side == '|' ]]; then
        echo '18 包含  19 排除  20 正则匹配  21 正则提取  22 空白分列  23 冒号分列'
        echo '24 前 N 行  25 后 N 行  26 排序  27 排序去重  28 数字降序  29 容量降序'
        echo '30 相邻计数  31 行数  32 词数  33 小写  34 去空行  35 去注释  36 行号'
        echo '37 首列求和  38 最后一列  39 去首行  40 数字升序'
    else
        echo '1 读文件  2 找文件（五层）  3 目录占用  4 列目录  5 判断文件存在'
        echo '6 IPv4  7 路由  8 监听  9 CPU 排行  10 磁盘  11 异常服务  12 已装 RPM'
        echo '13 身份  14 时间  15 内存  16 服务日志  17 输出文字'
    fi
    ask '编号，回车取消' code && [[ $code =~ ^([1-9]|[1-3][0-9]|40)$ ]] || return 1
    if [[ $side == '|' ]]; then ((code>=18)) || return 1; else ((code<=17)) || return 1; fi
    value=''
    case $code in
        1|2|3|4|5) ask '绝对路径（无需加引号）' value || return 1;;
        16) ask '服务名' value || return 1;;
        17|18|19) ask '文字（原样使用）' value || return 1;;
        20|21) ask '扩展正则表达式' value || return 1;;
        22|23|24|25) ask '正整数' value || return 1;;
    esac
    craft_args "$code" "$value"
}
craft_one() {
    local step=$1 rc
    local -a argv
    craft_args "${ops[step]}" "${vals[step]}" || return 2
    if [[ ${ops[step]} == 1 && ! -f ${vals[step]} ]]; then
        echo "步骤 $((step+1)) 仅支持普通文件" >&2; return 1
    fi
    "${argv[@]}"
    rc=$?
    if ((rc)); then
        if ((rc==1 && ops[step]>=18 && ops[step]<=21)); then
            echo "步骤 $((step+1)) 没有匹配行 (1)" >&2
        else
            echo "步骤 $((step+1)) ${argv[0]} 返回 $rc" >&2
        fi
    fi
    return "$rc"
}
craft_pipe() {
    if (($1==$2)); then craft_one "$1"
    else craft_pipe "$1" "$(($2-1))" | craft_one "$2"; fi
}
craft_run() {
    local i=0 end rc=0 n=${#ops[@]}
    craft_valid || return 2
    while ((i<n)); do
        end=$i
        while ((end+1<n)) && [[ ${links[end+1]} == '|' ]]; do ((end+=1)); done
        if [[ ${links[i]} == '&&' && $rc != 0 || ${links[i]} == '||' && $rc == 0 ]]; then
            echo "跳过 $((i+1))–$((end+1))" >&2
        else
            craft_pipe "$i" "$end" </dev/null
            rc=$?
        fi
        i=$((end+1))
    done
    return "$rc"
}
craft_template() {
    local choice path word
    echo '1 日志关键词按首列统计 Top 10    2 目录占用 Top 10    3 文件名筛选'
    echo '4 当前主机网络报告    5 CPU 前十    6 配置文件去空行与注释'
    echo '7 文件存在时显示末尾，失败给出提示    8 离线演示（无需文件）'
    ask '替换当前组合，选编号或回车取消' choice || return 1
    case $choice in
        1|2|3|6|7) ask '绝对路径' path && craft_args 1 "$path" || return 1;;
        4|5|8) ;;
        *) return 1;;
    esac
    if [[ $choice == 1 || $choice == 3 ]]; then
        ask '关键词' word && craft_args 18 "$word" || return 1
    fi
    case $choice in
        1) ops=(1 18 22 26 30 28 24); vals=("$path" "$word" 1 '' '' '' 10); links=(START '|' '|' '|' '|' '|' '|');;
        2) ops=(3 29 24); vals=("$path" '' 10); links=(START '|' '|');;
        3) ops=(2 18 26); vals=("$path" "$word" ''); links=(START '|' '|');;
        4) ops=(14 6 7 8); vals=('' '' '' ''); links=(START ';' ';' ';');;
        5) ops=(9 39 24); vals=('' '' 10); links=(START '|' '|');;
        6) ops=(1 34 35 36); vals=("$path" '' '' ''); links=(START '|' '|' '|');;
        7) ops=(5 1 25 17); vals=("$path" "$path" 10 '文件不存在或读取失败'); links=(START '&&' '|' '||');;
        8) ops=(17 21 33 26 30 28); vals=('Linux Bash Linux DNS Bash Linux' '[[:alpha:]]+' '' '' '' ''); links=(START '|' '|' '|' '|' '|');;
    esac
}
craft_load() {
    local file tag edge id arg
    local -a newops=() newvals=() newlinks=()
    ask '方案文件绝对路径' file && [[ $file == /* && -f $file && -r $file ]] || return 1
    [[ $(stat -Lc %s -- "$file") -le 300000 ]] || return 1
    {
        IFS= read -r tag && [[ $tag == 'LABBOOST-PLAN-1' ]] || return 1
        while :; do
            IFS= read -r edge || return 1
            [[ $edge == END ]] && break
            (( ${#newops[@]}<32 )) || return 1
            IFS= read -r id && IFS= read -r arg || return 1
            newops+=("$id"); newlinks+=("$edge"); newvals+=("$arg")
        done
    } < "$file"
    ( ops=("${newops[@]}"); links=("${newlinks[@]}"); vals=("${newvals[@]}"); craft_valid ) || return 1
    ops=("${newops[@]}"); links=("${newlinks[@]}"); vals=("${newvals[@]}")
}
craft_save() {
    local dir i
    craft_valid || return 1
    dir=$(mktemp -d "$HOME/LabPlan.XXXXXXXX") || return 1
    {
        echo LABBOOST-PLAN-1
        for ((i=0;i<${#ops[@]};i++)); do
            printf '%s\n' "${links[i]}" "${ops[i]}" "${vals[i]}" || return 1
        done
        echo END
    } > "$dir/recipe.lbp" || return 1
    { echo '#!/usr/bin/env bash'; craft_print; } > "$dir/commands.sh" || return 1
    echo "方案 $dir/recipe.lbp"
    echo "Bash 命令 $dir/commands.sh"
}
craft_help() {
    echo '先按 A 选数据来源，再按 P 多次添加处理步骤；或按 T 套用模板。'
    echo 'P |  将上一条标准输出交给下一条；先排序再统计相邻重复行。'
    echo 'Y && 上一组成功才继续。F || 失败才继续。N ; 不论结果都继续。'
    echo '管道优先，组间从左向右。开启 pipefail，grep 无匹配返回 1。'
    echo 'S 生成可重载的方案和可读 Bash 文件，L 只载入方案，不执行脚本。'
    echo '仅处理可信文本，文件路径、检索词会保存在方案中。请勿输入密码。'
}
craft() {
    local -a ops=() links=() vals=() argv=()
    local action edge code value i idx k rc dir began
    echo 'Command Studio   /   命令工坊    H 帮助 • T → 8 离线练习'
    while :; do
        if ((${#ops[@]})); then
            printf '\n'
            for ((i=0;i<${#ops[@]};i++)); do
                craft_args "${ops[i]}" "${vals[i]}" || return 1
                printf '%2d  %-5s' "$((i+1))" "${links[i]}"
                printf ' '; craft_render; printf '\n'
            done
            echo 'P 管道 |    Y 成功 &&    F 失败 ||    N 顺序 ;    E 编辑    U 撤销末步'
            echo 'I 在某步后插入过滤器    D 删除指定步骤'
            echo 'V 完整命令    X 执行    O 结果另存    S 保存方案    C 清空'
        else echo 'A 新建第一步'; fi
        echo 'T 套用模板    L 加载方案    H 说明    0 返回'
        ask 'Compose' action || break
        case ${action,,} in
            0|q) break;;
            h) craft_help;;
            t) craft_template || echo '未载入模板，保留原组合';;
            l) craft_load || echo '无效方案，保留原组合';;
            a|p|y|f|n)
                if ((${#ops[@]}>=32)); then echo '最多 32 步'; continue; fi
                if ((${#ops[@]}==0)); then edge=START
                else
                    case ${action,,} in p) edge='|';; y) edge='&&';; f) edge='||';; n) edge=';';; *) continue;; esac
                fi
                if craft_pick "$edge"; then
                    ops+=("$code"); links+=("$edge"); vals+=("$value")
                else echo '未添加，请检查编号与输入'; fi;;
            *)
                ((${#ops[@]})) || continue
                case ${action,,} in
                    i|d)
                       ask '步骤号' k && [[ $k =~ ^[1-9][0-9]?$ ]] && ((k<=${#ops[@]})) || continue
                       if [[ ${action,,} == i ]]; then
                           ((${#ops[@]}<32)) && craft_pick '|' || continue
                           for ((idx=${#ops[@]};idx>k;idx--)); do
                               ops[idx]=${ops[idx-1]}; vals[idx]=${vals[idx-1]}; links[idx]=${links[idx-1]}
                           done
                           ops[k]=$code; vals[k]=$value; links[k]='|'
                       else
                           if [[ ${links[k-1]} != '|' && ${links[k]} == '|' ]]; then
                               echo '请先删除依赖该来源的管道步骤'; continue
                           fi
                           for ((idx=k-1;idx+1<${#ops[@]};idx++)); do
                               ops[idx]=${ops[idx+1]}; vals[idx]=${vals[idx+1]}; links[idx]=${links[idx+1]}
                           done
                           unset 'ops[idx]' 'links[idx]' 'vals[idx]'
                           if ((${#ops[@]})); then links[0]=START; fi
                       fi;;
                    e) ask '要替换的步骤号' k && [[ $k =~ ^[1-9][0-9]?$ ]] && ((k<=${#ops[@]})) || continue
                       idx=$((k-1))
                       if craft_pick "${links[idx]}"; then ops[idx]=$code; vals[idx]=$value; fi;;
                    u) idx=$((${#ops[@]}-1)); unset 'ops[idx]' 'links[idx]' 'vals[idx]';;
                    c) ops=(); vals=(); links=();;
                    v) craft_print;;
                    s) craft_save || echo '未完成保存';;
                    x|o)
                        craft_print || continue
                        approve_action || continue
                        began=$SECONDS
                        if [[ ${action,,} == o ]]; then
                            dir=$(mktemp -d "$HOME/LabOutput.XXXXXXXX") || continue
                            craft_run > "$dir/result.txt"; rc=$?
                            echo "标准输出 $dir/result.txt（失败时可能不完整）"
                        else craft_run; rc=$?; fi
                        echo "最终退出码 $rc · 用时 $((SECONDS-began))s · Nene";;
                    *) echo '按 H 查看说明';;
                esac;;
        esac
    done
}

# One local sample per frame. No external requests or changes to the guest.
live_sample() {
    LC_ALL=C awk '
      FILENAME=="/proc/stat" && $1=="cpu" { for(i=2;i<=9;i++) t+=$i; idle=$5+$6 }
      $1=="MemTotal:" {m=$2}
      $1=="MemAvailable:" {a=$2}
      $1=="MemFree:" {f=$2}
      FILENAME=="/proc/loadavg" {load=$1; tasks=$4}
      FILENAME=="/proc/uptime" {u=$1}
      FILENAME=="/proc/net/dev" && $1 ~ /:$/ && $1!="lo:" {rx+=$2; tx+=$10; dev++}
      END {printf "%.0f %.0f %d %s %s %.2f %.0f %.0f %d\n",t,idle,(m?100*(m-(a?a:f))/m:-1),load,tasks,u,rx,tx,dev}
    ' /proc/stat /proc/meminfo /proc/loadavg /proc/uptime /proc/net/dev
}
live_meter() {
    local p=$1 n
    if ((p<0)); then printf '   --  [....................]'; return; fi
    n=$((p/5))
    printf '%4d%%  [' "$p"
    printf '%.*s' "$n" '===================='
    printf '%.*s]' "$((20-n))" '....................'
}
live_watch() (
    local prev=0 idle0=0 last=0 rx0=0 tx0=0 dev0=0 delay=2 hold=0 cpu=-1 disk=-1 key
    local t idle mem load tasks up rx tx dev speed face mode=LIVE frame=0 tint='' mint='' end='' hist='' level
    if [[ -t 1 && $TERM != dumb ]]; then
        tint=$'\033[38;5;183m'; mint=$'\033[38;5;121m'; end=$'\033[0m'
        trap 'printf "\033[0m\033[?25h\033[?1049l"' EXIT
        trap 'exit 0' INT TERM HUP
        printf '\033[?1049h\033[?25l'
    fi
    while :; do
        if (( !hold )); then
            read -r t idle mem load tasks up rx tx dev < <(live_sample) || { echo '无法读取 /proc 计数器'; return 1; }
            cpu=-1; speed='--'
            if ((prev>0 && t>prev && idle>=idle0)); then
                cpu=$((100-(idle-idle0)*100/(t-prev)))
                ((cpu>=0 && cpu<=100)) || cpu=-1
            fi
            if ((dev>0 && dev0==dev && rx>=rx0 && tx>=tx0)); then
                speed=$(LC_ALL=C awk -v dt="$up" -v old="$last" -v a="$((rx-rx0))" -v b="$((tx-tx0))" 'BEGIN{if(dt>old)printf "RX %.1f   TX %.1f KiB/s",a/1024/(dt-old),b/1024/(dt-old);else print "--"}')
            fi
            prev=$t; idle0=$idle; last=$up; rx0=$rx; tx0=$tx; dev0=$dev
            if ((frame%5==0)); then disk=$(df -P / | awk 'NR==2{print $5+0}'); disk=${disk:--1}; fi
            ((frame+=1))
            level=' .:-=+*#%@'
            if ((cpu>=0)); then hist+=${level:cpu*9/100:1}; if ((${#hist}>36)); then hist=${hist: -36}; fi; fi
            face='( - o - )  collecting'
            if ((mem>=90 || disk>=90 || cpu>=90)); then face='( ! o ! )  high usage'
            elif ((cpu>=0)); then face='( ^ . ^ )  ready'; fi
        fi
        [[ ! $tint ]] || printf '\033[H\033[J'
        printf '%sLABBOOST  /  NENE    %s  %ss%s\n' "$tint" "$mode" "$delay" "$end"
        printf '%s%s%s   %s\n' "$mint" "$face" "$end" "$(date +%T)"
        printf 'CPU  %s%s%s\nRAM  %s%s%s\nROOT %s\n' "$mint" "$(live_meter "$cpu")" "$end" "$tint" "$(live_meter "$mem")" "$end" "$(live_meter "$disk")"
        printf 'CPU  %s\nNET  %s\nLoad %s  Tasks %s  Up %sm\n' "$hist" "$speed" "$load" "$tasks" "$(("${up%.*}"/60))"
        echo '1/2/5 sec   P pause   Q back'
        [[ -t 0 && -t 1 ]] || return 0
        key=''
        if read -rsn1 -t "$delay" key; then
            case ${key,,} in q|0) return 0;; p) hold=$((1-hold)); if ((hold)); then mode=PAUSE; else mode=LIVE; prev=0; dev0=0; fi;; 1|2|5) delay=$key;; esac
        elif (($?==1)); then return 0; fi
    done
)

case ${1:-menu} in
    overview|network|ports|snapshot|tips|practice|permission|pack|service|health|subnet|mini|net_menu|theme|diagnose|setup_lab|sources|install_lab|craft|live_watch) "$1"; exit $? ;;
    menu) ;;
    *) echo 'Usage: bash lab.sh'; exit 2;;
esac
while :; do
    printf '\n  LabBoost   /   Linux Studio 1.2   •   %s %s\n' "$distro" "$major"
    printf '%s\n' '  C  Command   命令工坊        W  Live      实时状态' '  A  Setup     初始化          R  Repo      软件源与光盘' '  N  Network   网络中心        M  Tools     小工具箱' '  D  Diagnose  智能排错        T  Theme     终端与桌面' '  -----------------------------------------------' '  1  Health    体检与磁盘      2  IP        网卡与路由' '  3  Ports     监听与故障      4  Service   服务与日志' '  5  Mode      权限计算        6  Practice  文件闯关' '  7  Tips      命令速查        8  Report    保存诊断' '  9  Pack      作业打包        0  Exit      退出'
    read -r -p 'Lab > ' choice || break
    case ${choice,,} in
        w) live_watch; continue;; c) craft;; a) setup_lab;; r) sources;; n) net_menu;; m) mini;; d) diagnose;; t) theme;;
        1) health;; 2) network;; 3) ports;; 4) service;; 5) permission;;
        6) practice;; 7) tips;; 8) snapshot;; 9) pack;; 0|q) break;;
        *) continue;;
    esac || echo '未完成，请检查输入、权限或上方提示。'
    read -r -p 'Enter to return / 回车返回 ' || break
done
