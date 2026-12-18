#!/usr/bin/env bash
# =============================================================================
# 生成本地 Clash 配置：把 local/xray-client-info.txt 里的节点填进
# clash/config.template.yaml，每台设备输出一份 local/config-<设备>.yaml
#
# 用法（在仓库任意目录运行；Windows 需先把 C:\Program Files\Git\bin 加入 PATH，见仓库 README）：
#   bash clash/scripts/render-config.sh               # 信息文件中的所有设备
#   bash clash/scripts/render-config.sh laptop        # 只生成指定设备
#   INFO=<路径> bash clash/scripts/render-config.sh   # 信息文件不在默认位置时
#
# local/ 已被 .gitignore 忽略：信息文件和生成的配置都不会被提交。
# 信息文件的格式由 server/setup-xray-reality.sh 的 show / install 输出决定。
# =============================================================================
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
template=$root/clash/config.template.yaml
info=${INFO:-$root/local/xray-client-info.txt}
outdir=$root/local

die() { printf '错误：%s\n' "$*" >&2; exit 1; }

[[ -f $template ]] || die "找不到模板 $template"
[[ -f $info ]] || die "找不到 $info
  在 VPS 上运行 sudo bash setup-xray-reality.sh show，把输出全部保存到这个文件"

# 信息文件中的设备名
list_devices() {
  awk '{ sub(/\r$/, "") }
       /^# ---------- 设备：.* ----------$/ {
         d = $0; sub(/^# ---------- 设备：/, "", d); sub(/ ----------$/, "", d); print d }' "$info"
}

# 某台设备的节点段：从 "  - name:" 起到空行为止
node_block() {
  awk -v dev="$1" '
    { sub(/\r$/, "") }
    /^# ---------- 设备：/ {
      cur = $0; sub(/^# ---------- 设备：/, "", cur); sub(/ ----------$/, "", cur); grab = 0; next }
    cur == dev && !done && /^  - name:/ { grab = 1 }
    grab && /^[[:space:]]*$/ { grab = 0; done = 1 }
    grab { print }' "$info"
}

# 节点段（标准输入）中的节点名
node_name() {
  awk '/^[[:space:]]*- name:/ { v = $0; sub(/^[[:space:]]*- name:[[:space:]]*/, "", v)
                               gsub(/["\047]/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit }'
}

# 模板中标记段里的占位节点名（proxy-groups 里引用的也是它）
template_name=$(awk '/# >>> NODES/{f=1; next} /# <<< NODES/{f=0} f' "$template" | node_name)
[[ -n $template_name ]] || die "模板中找不到 # >>> NODES / # <<< NODES 标记段"

if (($#)); then devices=("$@"); else
  devices=()
  while IFS= read -r d; do devices+=("$d"); done < <(list_devices)
fi
((${#devices[@]})) || die "$info 中没有找到设备（应包含 \"# ---------- 设备：xxx ----------\" 标题行）"

mkdir -p "$outdir"
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT

for dev in "${devices[@]}"; do
  node_block "$dev" > "$tmp"
  [[ -s $tmp ]] || die "$info 中找不到设备 $dev 的节点（现有设备：$(list_devices | tr '\n' ' ')）"
  name=$(node_name < "$tmp")
  grep -q '<填写>' "$tmp" && die "设备 $dev 的节点中仍有 <填写> 占位符"
  grep -Eq '^[[:space:]]+(server|uuid|public-key|short-id):[[:space:]]*("")?[[:space:]]*$' "$tmp" \
    && die "设备 $dev 的节点中有空字段（server / uuid / public-key / short-id）"

  out=$outdir/config-$dev.yaml
  # 替换标记段；节点名与模板不同时（如改了 NODE_NAME），把模板中引用的旧名一并替换；
  # 模板开头的说明注释换成生成信息
  { echo "# 由 clash/scripts/render-config.sh 生成（设备：$dev，$(date '+%F %T')）"
    echo "# 含节点密钥：不要提交、不要外传。要修改请改模板后重新生成"
  } > "$out"
  awk -v nodefile="$tmp" -v old="$template_name" -v new="$name" '
    function repl(s,   i, r) {
      if (old == new) return s
      r = ""
      while ((i = index(s, old)) > 0) { r = r substr(s, 1, i - 1) new; s = substr(s, i + length(old)) }
      return r s
    }
    !body && /^#/ { next }
    { body = 1 }
    /# >>> NODES/ { print; while ((getline l < nodefile) > 0) print l; skip = 1; next }
    /# <<< NODES/ { skip = 0; print; next }
    skip { next }
    { print repl($0) }' "$template" >> "$out"
  chmod 600 "$out" 2>/dev/null || true

  grep -q '<填写>' "$out" && die "$out 中仍有 <填写> 占位符，请检查模板"
  printf '✓ %s  （节点：%s）\n' "${out#"$root"/}" "$name"
done

cat <<EOF

完成。导入方法见 server/GUIDE.md 第三部分；模板或信息文件更新后重新运行本脚本即可。
这些文件包含节点密钥，只放在 local/ 下，不要提交、不要外传。
EOF
