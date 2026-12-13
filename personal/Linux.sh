#!/usr/bin/env bash
set -eu
cd -- "$(dirname -- "$0")"
[[ $EUID != 0 && -f lab.sh && -f Nene.png ]] || { echo '请完整解压，使用普通用户运行。'; exit 1; }
base="$HOME/.local/share"
launcher="$base/applications/labboost-nene.desktop"
dir="$base/labboost-nene"
[[ $HOME =~ ^/[-a-zA-Z0-9_./]+$ && ! -e $dir && ! -e $launcher ]] || { echo '安装路径包含特殊字符或入口已存在'; exit 1; }
mkdir -p "$base/applications"
mkdir "$dir"
cp lab.sh Nene.png "$dir/"
set -C
cat > "$launcher" <<EOF
[Desktop Entry]
Type=Application
Name=LabBoost · Nene
Icon=$dir/Nene.png
Exec=/bin/bash $dir/lab.sh
Terminal=true
Categories=Education;Utility;
EOF
echo "已创建应用菜单入口 $launcher"
