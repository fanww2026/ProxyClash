#!/usr/bin/env bash
# =============================================================================
# VLESS + XTLS-Vision + REALITY 服务端一键搭建脚本
# 对应 server/GUIDE.md（VLESS-Reality 极简搭建与全局代理配置指南）第二部分
#
# 用法（以 root 运行，Lightsail 上用 sudo）：
#   curl -fsSLO https://raw.githubusercontent.com/fanww2026/ProxyClash/main/server/setup-xray-reality.sh
#   sudo bash setup-xray-reality.sh check   <域名1> [域名2 ...]   # 只检查候选伪装目标，不安装
#   sudo bash setup-xray-reality.sh install <目标域名>             # 完整搭建
#   sudo bash setup-xray-reality.sh add-device <设备名>            # 新增一台设备（新 UUID）
#   sudo bash setup-xray-reality.sh show                           # 重新显示客户端配置
#
# 脚本不会做的事（需手动完成）：
#   - 购买实例、绑定静态 IP、检测 IP 是否被墙
#   - 云防火墙放行 TCP 443（Lightsail：网络 → IPv4 防火墙）
#   - 系统更新（apt upgrade）、自动安全更新：按指南第一部分 0.3、0.4 自行决定
#     （512MB 机型：先跑一次 check 或 install 让脚本建好 swap，再做 apt upgrade）
#   - 修改 SSH 配置、收紧 SSH、创建快照
# =============================================================================
set -euo pipefail

# ----------------------------- 可修改的参数 ---------------------------------
XRAY_VERSION="v26.7.28"          # 已验证与 mihomo 兼容的版本，不要随意改成最新版
DEVICES=(laptop iphone)          # install 时为每台设备各生成一个 UUID
NODE_NAME="Tokyo-VLESS"          # 客户端节点名（换地区时可改，例如 HK-VLESS）
SWAP_SIZE="1G"                   # 没有 swap 时创建（512MB 机型同样用 1G，20GB 硬盘足够）
PORT=443
# ---------------------------------------------------------------------------

CONFIG=/usr/local/etc/xray/config.json
INFO_FILE=/root/xray-client-info.txt

c_red()   { printf '\033[31m%s\033[0m\n' "$*"; }
c_green() { printf '\033[32m%s\033[0m\n' "$*"; }
c_yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }
step()    { printf '\n\033[36m==> %s\033[0m\n' "$*"; }
ok()      { c_green  "  ✓ $*"; }
warn()    { c_yellow "  ! $*"; }
bad()     { c_red    "  ✗ $*"; }
die()     { c_red "错误：$*"; exit 1; }

confirm() {
  local ans
  read -r -p "$1 [y/N] " ans </dev/tty || return 1
  [[ $ans =~ ^[Yy]$ ]]
}

need_root() { [[ $EUID -eq 0 ]] || die "请用 root 运行：sudo bash $0 ..."; }

apt_quiet() {
  DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
    apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

# swap 要在任何 apt 操作之前创建：512MB 机型上 apt-get update 没有 swap 可能被 OOM 杀掉
ensure_swap() {
  if [[ -n $(swapon --show --noheadings) ]]; then
    ok "已有 swap，跳过"
  else
    [[ -f /swapfile ]] || fallocate -l "$SWAP_SIZE" /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ok "已创建 $SWAP_SIZE swap"
  fi
  # 内存小时尽量用物理内存，只在紧张时才换出
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-swappiness.conf
  sysctl -q -w vm.swappiness=10
}

ensure_tools() {
  local missing=()
  command -v curl    >/dev/null || missing+=(curl)
  command -v openssl >/dev/null || missing+=(openssl)
  command -v dig     >/dev/null || missing+=(dnsutils)
  command -v jq      >/dev/null || missing+=(jq)
  command -v unzip   >/dev/null || missing+=(unzip)
  command -v ufw     >/dev/null || missing+=(ufw)
  if ((${#missing[@]})); then
    step "swap（安装工具前先确保有 swap）"
    ensure_swap
    step "安装工具：${missing[*]}（只安装这些工具，不升级系统）"
    apt-get update -qq   # 刷新软件包列表，安装工具所必需
    apt_quiet install "${missing[@]}" >/dev/null
  fi
}

public_ip() {
  curl -4 -fsS --max-time 5 https://checkip.amazonaws.com 2>/dev/null | tr -d '[:space:]' \
    || curl -4 -fsS --max-time 5 https://api.ipify.org 2>/dev/null \
    || echo "<VPS_IP>"
}

# ============================ 伪装目标检查 ==================================
# 返回 0 = 必要条件全部通过
check_target() {
  local d=$1 pass=0
  step "检查伪装目标：$d"

  if [[ $d == \** ]]; then bad "不能用通配符域名，请换成具体子域名（先试 www）"; return 1; fi

  # 1. 解析
  local ips cname
  ips=$(dig +short A "$d" | grep -E '^[0-9.]+$' || true)
  cname=$(dig +short CNAME "$d" || true)
  if [[ -z $ips ]]; then bad "无法解析（子域名不存在？）"; return 1; fi
  [[ -n $cname ]] && echo "  CNAME：$cname"

  local my_org ip org city
  my_org=$(curl -fsS --max-time 5 https://ipinfo.io/org 2>/dev/null || true)
  echo "  本机 VPS：${my_org:-未知}"
  for ip in $ips; do
    org=$(curl -fsS --max-time 5 "https://ipinfo.io/$ip/org" 2>/dev/null || true)
    city=$(curl -fsS --max-time 5 "https://ipinfo.io/$ip/city" 2>/dev/null || true)
    echo "  解析到：$ip  ${org:-?}  ${city:-?}"
  done
  if [[ -n $my_org && ${org:-} == "$my_org" ]]; then ok "与 VPS 同 ASN（加分项）"
  else warn "与 VPS 不同 ASN（可以用，只是不是同机房）"; fi

  if [[ $cname == *cloudfront.net* || $cname == *cloudflare* || ${org:-} == *Cloudflare* ]]; then
    bad "目标在 CDN 上（CloudFront / Cloudflare），不建议使用"; pass=1
  fi

  # 2. TLS 1.3
  local tlsout
  tlsout=$(timeout 10 openssl s_client -connect "$d:443" -servername "$d" -tls1_3 </dev/null 2>/dev/null || true)
  if [[ $tlsout == *TLSv1.3* ]]; then
    ok "支持 TLS 1.3"
  else
    bad "不支持 TLS 1.3"; pass=1
  fi

  # 3. 证书 + h2 + 是否跳转到别的域名（curl 会校验证书是否包含该域名）
  local out ver code redir rhost
  if out=$(curl -sS -o /dev/null --max-time 10 --http2 \
             -w '%{http_version} %{http_code} %{redirect_url}' "https://$d/" 2>&1); then
    read -r ver code redir <<<"$out"
    ok "证书有效且包含 $d"
    if [[ $ver == 2 ]]; then ok "支持 HTTP/2"; else bad "不支持 HTTP/2（返回 HTTP/$ver）"; pass=1; fi
    if [[ $code =~ ^3 && -n ${redir:-} ]]; then
      rhost=$(sed -E 's#^https?://([^/:]+).*#\1#' <<<"$redir")
      if [[ $rhost == "$d" ]]; then ok "HTTP $code，跳转到同域名下其他页面（可以）"
      else bad "HTTP $code，跳转到其他域名 $rhost（不要用只做跳转的域名）"; pass=1; fi
    elif [[ $code =~ ^[2] ]]; then ok "HTTP $code，直接返回内容"
    else warn "HTTP $code（非 2xx，确认一下是否正常网站）"; fi
  else
    bad "HTTPS 访问失败：$out"; pass=1
  fi

  # 4. 若已装 xray，顺便显示 tls ping（可看是否支持 X25519MLKEM768）
  if command -v xray >/dev/null; then
    echo "  --- xray tls ping ---"
    timeout 20 xray tls ping "$d" 2>&1 | sed 's/^/  /' || true
  fi

  if ((pass == 0)); then c_green "  → $d 满足必要条件"; else c_red "  → $d 不满足必要条件"; fi
  return $pass
}

# ============================ 系统基础设置 ==================================
# 不包含系统更新和自动安全更新（由使用者按指南手动决定）
system_setup() {
  step "swap"
  ensure_swap

  step "SSH 检查（只检查，不修改）"
  local pa ssh_port
  pa=$(sshd -T 2>/dev/null | awk '/^passwordauthentication /{print $2}' || true)
  if [[ $pa == no ]]; then ok "密码登录已关闭"
  else warn "密码登录未关闭（passwordauthentication=${pa:-未知}），请按指南第一部分 0.2 处理"; fi
  ssh_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}' || true)
  ssh_port=${ssh_port:-22}

  step "防火墙 ufw"
  ufw allow "$ssh_port/tcp" >/dev/null
  ufw allow "$PORT/tcp" >/dev/null
  ufw --force enable >/dev/null
  ok "已放行 $ssh_port/tcp（SSH）和 $PORT/tcp"

  step "BBR"
  cat > /etc/sysctl.d/99-bbr.conf <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
  sysctl --system >/dev/null
  if [[ $(sysctl -n net.ipv4.tcp_congestion_control) == bbr ]]; then ok "BBR 已开启"
  else warn "BBR 未生效（内核可能不支持）"; fi
}

# ============================ 安装 Xray ====================================
xray_ver() { xray version 2>/dev/null | awk 'NR==1{print $2}'; }

install_xray() {
  step "安装 Xray $XRAY_VERSION"
  if [[ -n $(ss -ltnH "sport = :$PORT") ]] && ! systemctl is-active --quiet xray; then
    die "端口 $PORT 已被其他程序占用：$(ss -ltnpH "sport = :$PORT")"
  fi

  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" \
    @ install --version "$XRAY_VERSION" >/dev/null || true
  command -v xray >/dev/null || die "Xray 安装失败，请检查网络后重试"

  if [[ "v$(xray_ver)" != "$XRAY_VERSION" ]]; then
    warn "安装脚本装成了 $(xray_ver)，改为手动下载 $XRAY_VERSION"
    local zip
    case $(uname -m) in
      x86_64)  zip=Xray-linux-64.zip ;;
      aarch64) zip=Xray-linux-arm64-v8a.zip ;;
      *) die "不支持的架构：$(uname -m)" ;;
    esac
    local tmp; tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/$zip" "https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/$zip"
    unzip -oq "$tmp/$zip" -d "$tmp/x"
    install -m 755 "$tmp/x/xray" /usr/local/bin/xray
    rm -rf "$tmp"
  fi
  [[ "v$(xray_ver)" == "$XRAY_VERSION" ]] || die "版本仍不是 $XRAY_VERSION（当前 $(xray_ver)）"
  ok "Xray $(xray_ver)"

  # 内存耗尽时让内核优先杀别的进程，而不是 Xray（官方 service 已带 Restart=on-failure）
  mkdir -p /etc/systemd/system/xray.service.d
  printf '[Service]\nOOMScoreAdjust=-500\n' > /etc/systemd/system/xray.service.d/20-oom.conf
  systemctl daemon-reload
  ok "Xray 已设置 OOM 保护"
}

# ============================ 密钥与配置 ====================================
# 从 `xray x25519` 的输出中取值（兼容新旧版本的字段名）
parse_priv() { awk -F': *' 'tolower($1) ~ /^private ?key/ {gsub(/[ \t\r]/,"",$NF); print $NF; exit}'; }
parse_pub()  { awk -F': *' 'tolower($1) ~ /^(password|public ?key)/ {gsub(/[ \t\r]/,"",$NF); print $NF; exit}'; }

pub_from_priv() { xray x25519 -i "$1" | parse_pub; }

client_obj() {  # $1=uuid $2=email
  jq -nc --arg id "$1" --arg e "$2" '{id:$id, flow:"xtls-rprx-vision", email:$e}'
}

write_config() {  # $1=target $2=privkey $3=shortid $4=clients(json array) $5=output file
  jq -n --arg target "$1" --arg priv "$2" --arg sid "$3" \
        --argjson clients "$4" --argjson port "$PORT" '
  {
    log: { loglevel: "warning" },
    inbounds: [{
      listen: "0.0.0.0",
      port: $port,
      protocol: "vless",
      settings: { clients: $clients, decryption: "none" },
      streamSettings: {
        network: "raw",
        security: "reality",
        realitySettings: {
          show: false,
          target: ($target + ":443"),
          xver: 0,
          serverNames: [$target],
          privateKey: $priv,
          shortIds: [$sid],
          minClientVer: "1.8.2"
        }
      },
      sniffing: { enabled: true, destOverride: ["http","tls","quic"], routeOnly: true }
    }],
    outbounds: [
      { protocol: "freedom",   tag: "direct" },
      { protocol: "blackhole", tag: "block" }
    ],
    routing: {
      domainStrategy: "AsIs",
      rules: [
        { type: "field", ip: ["geoip:private"],       outboundTag: "block" },
        { type: "field", protocol: ["bittorrent"],    outboundTag: "block" }
      ]
    }
  }' > "$5"
}

apply_config() {  # $1=new config file
  xray run -test -config "$1" >/dev/null 2>&1 || { xray run -test -config "$1"; die "配置校验失败"; }
  install -m 644 "$1" "$CONFIG"
  systemctl enable xray >/dev/null 2>&1
  systemctl restart xray
  sleep 1
  systemctl is-active --quiet xray || { journalctl -u xray -n 20 --no-pager; die "Xray 启动失败"; }
  ok "配置校验通过，Xray 运行中"
}

verify_camouflage() {  # $1=target
  step "验证伪装（本机 443 应返回目标网站的真实证书）"
  local local_fp real_fp
  local_fp=$(timeout 10 openssl s_client -connect 127.0.0.1:$PORT -servername "$1" </dev/null 2>/dev/null \
             | openssl x509 -noout -fingerprint -sha256 2>/dev/null || true)
  real_fp=$(timeout 10 openssl s_client -connect "$1:443" -servername "$1" </dev/null 2>/dev/null \
             | openssl x509 -noout -fingerprint -sha256 2>/dev/null || true)
  timeout 10 openssl s_client -connect 127.0.0.1:$PORT -servername "$1" </dev/null 2>/dev/null \
    | openssl x509 -noout -subject -issuer 2>/dev/null | sed 's/^/  /' || true
  if [[ -n $local_fp && $local_fp == "$real_fp" ]]; then ok "与目标网站证书一致"
  else warn "证书指纹不一致或获取失败（目标若有多张证书轮换也会这样，可用客户端实测为准）"; fi
}

# ============================ 输出客户端信息 ================================
# 注意：clash/scripts/render-config.sh 依赖下面的输出格式
#（"# ---------- 设备：<名> ----------" 标题行，其后 "  - name:" 起到空行为止的节点段），改动时同步修改
print_client_info() {  # [$1=只输出该设备]
  [[ -f $CONFIG ]] || die "找不到 $CONFIG，请先 install"
  local target sid priv pub ip
  target=$(jq -r '.inbounds[0].streamSettings.realitySettings.serverNames[0]' "$CONFIG")
  sid=$(jq -r '.inbounds[0].streamSettings.realitySettings.shortIds[0]' "$CONFIG")
  priv=$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey' "$CONFIG")
  pub=$(pub_from_priv "$priv")
  [[ -n $pub ]] || die "无法由私钥算出公钥"
  ip=$(public_ip)

  {
    echo "# ===== 客户端信息（$(date '+%F %T')）====="
    echo "# 服务器 IP: $ip   伪装目标: $target   Xray: $(xray_ver)"
    echo "# 以下内容等同于密码：不要截图、不要发群"
    jq -r '.inbounds[0].settings.clients[] | "\(.email)\t\(.id)"' "$CONFIG" |
    while IFS=$'\t' read -r email uuid; do
      [[ -n ${1:-} && $email != "$1" ]] && continue
      cat <<EOF

# ---------- 设备：$email ----------
# Clash / mihomo（替换配置文件 proxies 下的同名节点）
  - name: "$NODE_NAME"
    type: vless
    server: $ip
    port: $PORT
    uuid: $uuid
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: $target
    reality-opts:
      public-key: "$pub"
      short-id: "$sid"
      support-x25519mlkem768: true
    client-fingerprint: chrome

# 分享链接（非 Clash 客户端可用，扫码或导入）
vless://$uuid@$ip:$PORT?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$target&fp=chrome&pbk=$pub&sid=$sid&type=tcp#$NODE_NAME-$email
EOF
    done
  } | tee "$INFO_FILE"
  chmod 600 "$INFO_FILE"
  echo
  ok "以上内容已保存到 $INFO_FILE（仅 root 可读）"
}

# ============================ 子命令 =======================================
cmd_check() {
  (($#)) || die "用法：$0 check <域名1> [域名2 ...]"
  need_root; ensure_tools
  local d good=()
  for d in "$@"; do check_target "$d" && good+=("$d") || true; done
  step "汇总"
  if ((${#good[@]})); then ok "满足必要条件：${good[*]}"; else bad "没有满足必要条件的域名"; fi
}

cmd_install() {
  local target=${1:-}
  [[ -n $target ]] || read -r -p "请输入伪装目标域名：" target </dev/tty
  [[ -n $target ]] || die "必须提供伪装目标域名"
  need_root; ensure_tools

  check_target "$target" || confirm "伪装目标未通过全部检查，仍然继续？" || exit 1

  if [[ -f $CONFIG ]] && grep -q realitySettings "$CONFIG"; then
    c_yellow "检测到已有 REALITY 配置。继续会生成新的 UUID / 密钥，所有现有客户端都需要更新。"
    c_yellow "（只想加设备请用 add-device，只想看配置请用 show）"
    confirm "确定重新生成？" || exit 1
    cp "$CONFIG" "$CONFIG.bak.$(date +%Y%m%d%H%M%S)"
    ok "旧配置已备份到 $CONFIG.bak.*"
  fi

  system_setup
  install_xray

  step "生成 UUID / 密钥 / ShortId"
  local kout priv pub sid clients dev tmp
  kout=$(xray x25519)
  priv=$(parse_priv <<<"$kout")
  pub=$(parse_pub <<<"$kout")
  [[ -n $priv && -n $pub ]] || { echo "$kout"; die "无法解析 xray x25519 的输出"; }
  [[ $(pub_from_priv "$priv") == "$pub" ]] || die "公钥校验不一致"
  sid=$(openssl rand -hex 8)
  clients='[]'
  for dev in "${DEVICES[@]}"; do
    clients=$(jq -c --argjson c "$(client_obj "$(xray uuid)" "$dev")" '. + [$c]' <<<"$clients")
  done
  ok "设备：${DEVICES[*]}"

  step "写入并启动"
  tmp=$(mktemp)
  write_config "$target" "$priv" "$sid" "$clients" "$tmp"
  apply_config "$tmp"; rm -f "$tmp"

  verify_camouflage "$target"

  step "客户端配置"
  print_client_info

  cat <<EOF

$(c_green "服务端搭建完成。接下来请手动完成：")
  0. 系统更新、自动安全更新：脚本未处理，按指南第一部分 0.3、0.4 自行决定
  1. 云防火墙放行 TCP $PORT（Lightsail：实例 → 网络 → IPv4 防火墙；删除不用的 80）
  2. Windows 上先退出 Clash，测试端口：Test-NetConnection $(public_ip) -Port $PORT
  3. 把上面的节点填进客户端，测速、做泄漏检测
  4. 一切正常后：SSH 改为仅限 Lightsail 浏览器 SSH，并创建快照
  5. 把 $INFO_FILE 的内容保存到本地仓库的 local/xray-client-info.txt（不会上传），
     再运行 clash/scripts/render-config.sh 生成客户端配置（xray 版本：$(xray_ver)）
EOF
}

cmd_add_device() {
  local name=${1:-}
  [[ -n $name ]] || die "用法：$0 add-device <设备名>"
  need_root; ensure_tools
  [[ -f $CONFIG ]] || die "找不到 $CONFIG，请先 install"
  if jq -e --arg e "$name" '.inbounds[0].settings.clients[] | select(.email==$e)' "$CONFIG" >/dev/null; then
    die "设备 $name 已存在"
  fi
  local tmp; tmp=$(mktemp)
  cp "$CONFIG" "$CONFIG.bak.$(date +%Y%m%d%H%M%S)"
  jq --argjson c "$(client_obj "$(xray uuid)" "$name")" '.inbounds[0].settings.clients += [$c]' "$CONFIG" > "$tmp"
  apply_config "$tmp"; rm -f "$tmp"
  print_client_info "$name"
  c_yellow "提示：上面只显示了新设备；完整列表用 show。改完配置后记得重新打快照。"
}

cmd_show() { need_root; ensure_tools; print_client_info; }

main() {
  local cmd=${1:-}; shift || true
  case $cmd in
    check)       cmd_check "$@" ;;
    install)     cmd_install "$@" ;;
    add-device)  cmd_add_device "$@" ;;
    show)        cmd_show ;;
    *) if [[ -f $0 ]]; then sed -n '3,11p' "$0" | sed 's/^# \{0,1\}//'
       else echo "用法：check <域名...> | install <目标域名> | add-device <设备名> | show"; fi
       exit 1 ;;
  esac
}

# 直接执行或通过管道执行（curl ... | sudo bash -s -- <命令>）时运行；被 source 时不运行
if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
