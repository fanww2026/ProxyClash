#!/usr/bin/env bash
# =============================================================================
# 规则检查（不需要启动 Clash；Windows 需先把 C:\Program Files\Git\bin 加入 PATH，见仓库 README）
#
#   bash clash/scripts/check-rules.sh                  # 检查 clash/rules/*.yaml 的格式
#   bash clash/scripts/check-rules.sh x.com 1.2.3.4    # 看域名 / IP 会命中哪条规则、走哪个出口
#
# 第二种用法按 clash/config.template.yaml 中 rules: 的顺序逐条匹配：
#   - 自己的规则、vendor/ 读工作区里的文件（改完不用 push 就能测）
#   - 社区规则下载 MetaCubeX 的 .list 文本版，缓存在 local/.rule-cache/，一天更新一次
#     （REFRESH=1 强制更新；国内下载失败时先设置代理，端口以客户端设置为准：
#      PowerShell：$env:https_proxy = "http://127.0.0.1:7897"
#      Git Bash / Linux：export https_proxy=http://127.0.0.1:7897）
# 只模拟按域名和 IPv4 的匹配；需要解析 IP 的规则（cn_ip）会提示，而不会真的去解析。
# 依赖：bash 4+、awk（gawk / mawk / BusyBox 都可以）、curl、find、mktemp。
# =============================================================================
set -euo pipefail

# 用到关联数组等 bash 4 的功能：Linux、Git Bash 自带的都满足；macOS 自带的 bash 3.2 不行（brew install bash）
((BASH_VERSINFO[0] >= 4)) || { echo "错误：需要 bash 4 或更新版本（当前 $BASH_VERSION）" >&2; exit 1; }

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
template=$root/clash/config.template.yaml
rulesdir=$root/clash/rules
cache=$root/local/.rule-cache

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
[[ -f $template ]] || die "找不到模板 $template"

# ---------------------------------------------------------------------------
# 一、格式检查
# ---------------------------------------------------------------------------
lint() {
  local files=("$rulesdir"/*.yaml)
  [[ -e ${files[0]} ]] || die "$rulesdir 下没有 .yaml 文件"
  awk '
    function err(msg) { printf "✗ %s:%d  %s\n    %s\n", f, FNR, msg, raw; errors++ }
    function warn(msg) { printf "! %s:%d  %s\n    %s\n", f, FNR, msg, raw; warns++ }
    FNR == 1 { f = FILENAME; sub(/.*\/clash\//, "clash/", f); haspayload[f] = 0; files[f] = 1 }
    { sub(/\r$/, ""); raw = $0 }
    /^payload:[[:space:]]*$/ { haspayload[f] = 1; next }
    /^[[:space:]]*(#|$)/ { next }
    {
      line = $0; sub(/[[:space:]]+#.*$/, "", line)
      if (line !~ /^  - /) { err("不是规则行（应以两个空格加 \"- \" 开头）"); next }
      rule = substr(line, 5); gsub(/[[:space:]]+$/, "", rule)
      n = split(rule, a, ",")
      type = a[1]; val = a[2]
      if (type !~ /^(DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD|IP-CIDR|IP-CIDR6)$/) {
        warn("不常用的规则类型 " type "（mihomo 支持就行，本脚本不会模拟它）")
      }
      if (val == "" || val ~ /[[:space:]]/) { err("规则值为空或含空格"); next }
      if (n > 3 || (n == 3 && a[3] != "no-resolve")) { err("规则文件里不写策略（去掉末尾的 ," a[n] "），策略写在主配置的 rules: 中"); next }
      if (type ~ /^DOMAIN/ && val != tolower(val)) err("域名要用小写")
      if (type ~ /^DOMAIN/ && val ~ /^[.*+]/) err("DOMAIN-SUFFIX 直接写 example.com，不要写 .example.com、*.、+.")
      if (type == "IP-CIDR" && val !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/) err("IP-CIDR 格式应为 1.2.3.0/24")
      if (type ~ /^IP-CIDR/ && a[3] != "no-resolve") warn("IP 规则建议加 ,no-resolve，否则整个规则集都会触发 DNS 解析")
      key = type "," val
      if (key in seen) err("和 " seen[key] " 重复")
      else seen[key] = f ":" FNR
      count[f]++
    }
    END {
      for (f in files) if (!haspayload[f]) { printf "✗ %s  缺少 payload: 行\n", f; errors++ }
      for (f in files) printf "  %-28s %d 条\n", f, count[f]
      printf "\n%s\n", errors ? "有 " errors " 处错误，请修改后再提交" : (warns ? "格式没有错误（" warns " 处提醒）" : "格式没有问题")
      exit errors ? 1 : 0
    }' "${files[@]}"
}

# ---------------------------------------------------------------------------
# 二、模拟匹配
# ---------------------------------------------------------------------------

# rule-providers：名称 → URL
declare -A prov_url=()
while IFS=$'\t' read -r name url; do prov_url[$name]=$url
done < <(awk '/^rule-providers:/ { f = 1; next } f && /^[^ #]/ { f = 0 }
              f && match($0, /^  [A-Za-z0-9_-]+:/) {
                name = substr($0, 3, RLENGTH - 3)
                if (match($0, /url: "[^"]+"/)) print name "\t" substr($0, RSTART + 6, RLENGTH - 7) }' "$template")

# rules：逐行（去掉注释）
rules=()
while IFS= read -r r; do rules+=("$r")
done < <(awk '/^rules:/ { f = 1; next } f && /^[^ #]/ { f = 0 }
              f && /^  - / { l = substr($0, 5); sub(/[[:space:]]+#.*$/, "", l); gsub(/[[:space:]]+$/, "", l); print l }' "$template")
((${#rules[@]})) || die "模板中没有找到 rules:"

# 规则集对应的本地文本文件；kind: domain（.list 域名）/ ip（.list CIDR）/ class（classical yaml）
# 结果放在 pf_kind、pf_path 中（不用子 shell，出错时能直接退出）
fetched=()
provider_file() {  # $1=名称
  local url=${prov_url[$1]:-} path name
  [[ -n $url ]] || die "rules 中引用的规则集 $1 在 rule-providers 中找不到"
  # 本仓库 main 分支上的文件 → 读工作区里的同名文件
  if [[ $url == *"/ProxyClash/main/"* ]]; then
    path=$root/${url#*/ProxyClash/main/}
    [[ -f $path ]] || die "找不到 $path（$1）"
    pf_kind=class; pf_path=$path; return
  fi
  if [[ $url == *meta-rules-dat* && $url == *.mrs ]]; then
    local list=${url%.mrs}.list kind=domain
    [[ $url == */geoip/* ]] && kind=ip
    name=$(basename "$(dirname "$url")")-$(basename "${url%.mrs}").list
    name=${name//!/not-}
    path=$cache/$name
    mkdir -p "$cache"
    if [[ ${REFRESH:-} == 1 || ! -s $path || -z $(find "$path" -mmin -1440 2>/dev/null) ]]; then
      if curl -fsSL --retry 2 --max-time 60 "${list//!/%21}" -o "$path.tmp" && [[ -s $path.tmp ]]; then
        mv "$path.tmp" "$path"; fetched+=("$name")
      else
        rm -f "$path.tmp"
        [[ -s $path ]] || die "下载 $list 失败。国内直连 GitHub 不稳定，先设置代理再试（端口以客户端设置为准）：
  PowerShell：         \$env:https_proxy = \"http://127.0.0.1:7897\"
  Git Bash / Linux：   export https_proxy=http://127.0.0.1:7897"
        printf '! %s 下载失败，使用旧缓存\n' "$name" >&2
      fi
    fi
    pf_kind=$kind; pf_path=$path; return
  fi
  die "不认识的规则集地址（$1）：$url"
}

# 对一个规则集，输出所有命中的查询：  序号<TAB>命中的条目
match_provider() {  # $1=kind $2=文件 $3=查询文件
  awk -v kind="$1" '
    function isip(s) { return s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ }
    function ipn(s,   a) { split(s, a, "."); return ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4] }
    function incidr(ip, cidr,   p, bits, blk, k) {
      if (cidr ~ /:/) return 0
      split(cidr, p, "/"); bits = (p[2] == "" ? 32 : p[2] + 0)
      blk = 1; for (k = bits; k < 32; k++) blk *= 2
      return int(ipn(ip) / blk) == int(ipn(p[1]) / blk)
    }
    FNR == NR { q[++n] = $0; next }
    { sub(/\r$/, "") }
    kind == "domain" { if (substr($0, 1, 2) == "+.") suf[substr($0, 3)] = 1; else if ($0 != "") ex[$0] = 1; next }
    kind == "ip"     { if ($0 != "") cidr[++nc] = $0; next }
    kind == "class" {
      l = $0; sub(/[[:space:]]+#.*$/, "", l)
      if (l !~ /^[[:space:]]*- /) next
      sub(/^[[:space:]]*- /, "", l); gsub(/[[:space:]]+$/, "", l)
      split(l, a, ",")
      for (i = 1; i <= n; i++) {
        if (i in hit) continue
        h = q[i]; t = a[1]; v = tolower(a[2]); ok = 0
        if (isip(h)) { if (t == "IP-CIDR") ok = incidr(h, v) }
        else if (t == "DOMAIN") ok = (h == v)
        else if (t == "DOMAIN-SUFFIX") ok = (h == v || substr(h, length(h) - length(v)) == "." v)
        else if (t == "DOMAIN-KEYWORD") ok = (index(h, v) > 0)
        if (ok) hit[i] = l "（第 " FNR " 行）"
      }
    }
    END {
      for (i = 1; i <= n; i++) {
        h = q[i]
        if (kind == "class") { if (i in hit) print i "\t" hit[i]; continue }
        if (kind == "ip") {
          if (!isip(h)) continue
          for (j = 1; j <= nc; j++) if (incidr(h, cidr[j])) { print i "\t" cidr[j]; break }
          continue
        }
        if (isip(h)) continue
        if (h in ex) { print i "\t" h; continue }
        s = h
        while (1) {
          if (s in suf) { print i "\t+." s; break }
          p = index(s, "."); if (!p) break
          s = substr(s, p + 1)
        }
      }
    }' "$3" "$2"
}

check() {
  local qfile; qfile=$(mktemp); trap 'rm -f "$qfile"' RETURN
  local i h
  for h in "$@"; do
    h=${h,,}; h=${h#http://}; h=${h#https://}; h=${h%%/*}; h=${h%%:*}
    printf '%s\n' "$h"
  done > "$qfile"
  local -a qs; mapfile -t qs < "$qfile"
  local n=${#qs[@]}

  declare -A first=() later=() dnsnote=()
  local r type name policy opt idx what tag
  for r in "${rules[@]}"; do
    IFS=, read -r type name policy opt <<< "$r"
    case $type in
      MATCH)
        for ((i = 0; i < n; i++)); do
          if [[ -z ${first[$i]:-} ]]; then first[$i]="MATCH ⇒ $name"; fi
        done ;;
      RULE-SET)
        provider_file "$name"
        # 域名查询遇到没加 no-resolve 的 IP 规则集：mihomo 会在这里解析 IP
        if [[ $pf_kind == ip && $opt != no-resolve ]]; then
          for ((i = 0; i < n; i++)); do
            if [[ -z ${first[$i]:-} && ! ${qs[$i]} =~ ^[0-9.]+$ ]]; then
              dnsnote[$i]="到 $name 时会先解析 IP：IP 在 $name 中 ⇒ $policy；不在则继续往下"
            fi
          done
        fi
        while IFS=$'\t' read -r idx what; do
          i=$((idx - 1))
          tag="$name ⇒ $policy    命中：$what"
          if [[ -z ${first[$i]:-} ]]; then first[$i]=$tag
          else later[$i]+="      $name ⇒ $policy（$what）"$'\n'
          fi
        done < <(match_provider "$pf_kind" "$pf_path" "$qfile") ;;
      *) ;;   # AND 等组合规则（只拦 QUIC）不模拟
    esac
  done

  ((${#fetched[@]})) && printf '（已更新社区规则缓存：%s）\n\n' "${fetched[*]}"
  for ((i = 0; i < n; i++)); do
    printf '%s\n' "${qs[$i]}"
    if [[ -n ${dnsnote[$i]:-} ]]; then printf '  %s\n' "${dnsnote[$i]}"; fi
    printf '  → %s\n' "${first[$i]}"
    if [[ -n ${later[$i]:-} ]]; then
      printf '    后面也命中（不生效）：\n%s' "${later[$i]}"
    fi
    echo
  done
}

if (($#)); then check "$@"; else lint; fi
