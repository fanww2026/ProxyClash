# VLESS-Reality 极简搭建与全局代理配置指南（v8.1 · AWS Lightsail 版）

本文档记录在 **AWS Lightsail 东京节点（Ubuntu）** 上使用官方 **Xray-core**（命令行，无面板）搭建 VLESS + XTLS-Vision + REALITY，并在客户端 **Clash Verge Rev**（mihomo 内核）中配置全局代理、防 DNS 泄漏的完整步骤，以及如何把自建节点加入机场订阅、按网站分流。

服务端可以按第一部分逐条命令手动搭建，也可以用第二部分的脚本 `setup-xray-reality.sh` 自动完成（挑选伪装目标仍需手动）。各版本修订记录见文末附录。

本文档和脚本都在仓库 <https://github.com/fanww2026/ProxyClash> 的 `server/` 目录；客户端分流配置模板在 `clash/` 目录。

## 目录

- 第零部分：购买与准备（AWS Lightsail）
- 第一部分：服务端搭建（手动）
- 第二部分：使用脚本搭建服务端
- 第三部分：客户端配置（Clash Verge Rev）
- 第四部分：收尾——SSH 只对 Lightsail 浏览器开放
- 第五部分：日常维护与安全习惯
- 第六部分：故障排查
- 第七部分：常见代理协议简介
- 第八部分：在机场订阅中加入自建节点（按网站分流）
- 附录：修订记录

---

## 第零部分：购买与准备（AWS Lightsail）

### 1. 选择套餐

个人使用，**2 vCPU / 1 GB 内存 / 40 GB SSD（$7）这一档完全足够**。Xray 常驻内存只有几十 MB，CPU 占用一般在个位数百分比。

流量不大（例如每月不到 100 GB）时，**2 vCPU / 512 MB / 20 GB（$5，1 TB 流量）也可以用**，配合 1 GB swap 即可，脚本无需修改（见第二部分第 6 节）。注意：

- 选 **带公网 IPv4** 的套餐，不要选 $3.5 的 IPv6-only 套餐。
- **快照只能恢复到相同或更大的套餐**。从 1 GB 降到 512 MB 不能用快照，只能新建实例重新搭建（迁移步骤见第五部分）。

选 **Lightsail** 而不是 EC2 的原因：

| | Lightsail | EC2 |
|---|---|---|
| 计费 | 月付固定价，**含流量额度** | 机器、流量、公网 IPv4 分开计费 |
| 流量 | 套餐内额度用完才按 GB 收超额费 | 全账户每月仅 100 GB 免费出站，之后按 GB 计费 |
| 适合 | 个人代理 | 不推荐用于代理 |

**流量注意：** Lightsail 的额度是 **进站 + 出站都计入**。代理流量是"网站 → VPS → 你"，你用 1 GB，额度大约消耗 2 GB（超额时只对出站部分收费）。可在实例页 **指标 (Metrics)** 查看用量。

### 2. 创建实例

1. 区域：**东京 (ap-northeast-1)**。
2. 镜像：**仅操作系统 → Ubuntu（LTS 版本）**。
3. 套餐：按上文选择。
4. 创建完成后，**先不要装任何东西**，做下一步的 IP 检测。

### 3. 绑定静态 IP，并检测是否被墙

AWS 的公网 IP 是回收复用的，可能拿到别人用过且已被墙的 IP。**搭建之前先测**，避免白配一遍。

**绑定静态 IP：** 控制台 → **网络 (Networking)** → **创建静态 IP** → 绑定到实例。

> 实例不绑静态 IP 时，重启后公网 IP 会变化，所以必须绑定。

**检测方法：** Lightsail 防火墙默认放行 22，用它来测：

1. 国内在线工具（如 **itdog.cn** 的 **TCPing**、**ping.chinaz.com**），输入 `静态IP:22`。
2. 海外工具（如 **ping.pe**）做对照。

> **不要用普通 ping 测。** Lightsail 防火墙默认不放行 ICMP，ping 无论国内外都会超时，容易误判为被墙。

| 国内节点 | 海外节点 | 结论 |
|---|---|---|
| 大部分通（至少你家宽带所属运营商通） | 通 | 可用 |
| 全部不通 | 通 | **被墙**，换 IP |
| 部分通、丢包严重 | 通 | 线路差或被干扰，建议换 |
| 不通 | **也不通** | 与墙无关，检查实例是否运行、防火墙是否有 22 |

**更换 IP：** 解绑并 **释放** 旧静态 IP → 新建静态 IP 并绑定 → 再测。

- 静态 IP **绑定时免费，闲置（未绑定）会收费**，不用的立即释放。
- 每个区域可持有的静态 IP 数量有限，先释放再申请。
- 连续几个都不行时，可尝试其他区域（如 Lightsail 香港），或换用主打国内优化线路的 VPS 商家；本文方案在其他商家同样适用。

### 4. 配置 Lightsail 防火墙

实例页 → **网络 (Networking)** → **IPv4 防火墙**：

| 应用程序 | 协议 | 端口 | 允许来源 | 处理 |
|---|---|---|---|---|
| SSH | TCP | 22 | 任何 IPv4 地址 | **搭建期间保留**，第四部分再收紧 |
| HTTPS | TCP | 443 | **任何 IPv4 地址** | **新增**（预设选"任何 IPv4 地址"，或自定义填 `0.0.0.0/0`） |
| HTTP | TCP | 80 | — | **删除**，用不上 |

> 443 不要限制为自家 IP：家宽 IP 会变，手机流量的 IP 也不同。443 对外开放是安全的，未授权者只会看到伪装网站。
>
> 若实例开启了 IPv6，IPv6 防火墙做相同设置。

### 5. AWS 账户安全与费用提醒

- AWS 账户开启 **MFA（两步验证）**，使用独立强密码。这个账户就是服务器的"总钥匙"。
- 在 **Billing → Budgets** 设置一个月度预算提醒（如超过 10 美元发邮件），防止流量超额后才发现。

---

## 第一部分：服务端搭建（手动）

> 本部分是逐条命令的手动搭建方式。**想省事可以直接用第二部分的脚本**，它会完成本部分除"系统更新、自动安全更新、扫描挑选伪装目标、修改 SSH 配置"以外的步骤；本部分仍可作为脚本每一步的说明。

### 0. 登录与基础加固

#### 0.1 登录服务器

Lightsail 的 Ubuntu 镜像默认用户是 **`ubuntu`**，使用密钥登录，root 不能直接 SSH 登录，**密码登录默认已关闭**。

**方式 A：浏览器 SSH（最简单）** — 实例页点 **使用 SSH 连接**。

**方式 B：本地 PowerShell + 自己的密钥（推荐，粘贴更方便）**

1. 确认 ssh 可用（Windows 10 1809+ / Windows 11 自带）：

   ```powershell
   ssh -V
   ```

2. 生成密钥（已有可跳过）：

   ```powershell
   ssh-keygen -t ed25519
   ```

   - 保存位置直接回车（`C:\Users\你的用户名\.ssh\id_ed25519`）。
   - passphrase 可选：设置后密钥文件丢失也无法被直接使用。
   - `id_ed25519` 是 **私钥**，只留在本机；`id_ed25519.pub` 是 **公钥**。

3. 查看公钥内容并复制：

   ```powershell
   type $env:USERPROFILE\.ssh\id_ed25519.pub
   ```

4. 用 **浏览器 SSH** 登录，把公钥追加到 `ubuntu` 用户（将 `<公钥内容>` 替换为上一步复制的整行）：

   ```bash
   echo '<公钥内容>' >> ~/.ssh/authorized_keys
   ```

5. 在本地测试：

   ```powershell
   ssh ubuntu@<VPS_IP>
   ```

> 也可以直接使用 Lightsail 默认密钥：**账户 → SSH 密钥** 下载东京区域的 `.pem` 文件，用 `ssh -i <pem路径> ubuntu@<VPS_IP>` 登录。

登录后切换到 root，下文所有服务端命令都以 root 执行：

```bash
sudo -i
```

#### 0.2 确认密码登录已关闭

```bash
sshd -T | grep -E 'passwordauthentication|permitrootlogin'
```

应显示 `passwordauthentication no`。若不是，检查并修改：

```bash
grep -r PasswordAuthentication /etc/ssh/sshd_config /etc/ssh/sshd_config.d/
```

把查到的每一处改为 `no`（`sshd_config.d` 中的设置优先于主文件），然后 `systemctl restart ssh` 并再次用 `sshd -T` 确认。

> **全程保持一个已登录的 SSH 窗口不要关闭**，确认新设置正常后再关，以免把自己锁在外面。

#### 0.3 更新系统与安装工具

> 用第二部分的脚本时：脚本只安装所需工具，**不执行 `apt upgrade`**，是否更新系统由你决定。
>
> **512 MB 机型：先做 0.5（添加 swap），再执行本节的 `apt upgrade`**，避免内存不足导致更新中断。

```bash
apt update && apt upgrade -y
apt install -y curl openssl ufw dnsutils
```

#### 0.4 自动安全更新

> 脚本不处理此项，按需手动执行。

Ubuntu 默认已安装并开启 `unattended-upgrades`，确认一下：

```bash
cat /etc/apt/apt.conf.d/20auto-upgrades     # 两行的值都应为 "1"
systemctl list-timers 'apt-daily*'
```

若未开启：

```bash
apt install -y unattended-upgrades
dpkg-reconfigure -plow unattended-upgrades   # 提示时选 Yes
```

说明：

- 默认 **只装安全更新**，不升级系统大版本；日志在 `/var/log/unattended-upgrades/`。
- **不会更新 Xray**（Xray 需按第五部分手动升级）。
- 收紧 SSH 后你很少登录，**自动更新更重要**。

**可选：自动重启让内核补丁生效。** 编辑 `/etc/apt/apt.conf.d/50unattended-upgrades`，去掉以下两行行首的 `//` 并修改：

```text
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```

Lightsail 默认时区为 UTC（UTC 04:00 = 北京时间 12:00），可用 `timedatectl` 查看。Xray 开机自启，重启后自动恢复。

#### 0.5 添加 swap（1 GB 内存机型建议）

Lightsail 的 Ubuntu 默认没有 swap，`apt upgrade` 时内存可能短暂冲高。

```bash
fallocate -l 1G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
free -h   # Swap 一行显示 1.0Gi 即成功
```

#### 0.6 系统防火墙 ufw

Lightsail 防火墙之外再加一层 ufw。**必须先放行 22 再启用**，否则会断开连接：

```bash
ufw allow 22/tcp
ufw allow 443/tcp
ufw enable
ufw status      # 应看到 22/tcp 和 443/tcp
```

> 第四部分收紧 SSH 时，ufw 中的 22 **仍需保留**（Lightsail 浏览器 SSH 也走 22），限制由 Lightsail 防火墙完成。

#### 0.7 开启 BBR

```bash
cat > /etc/sysctl.d/99-bbr.conf <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
sysctl --system
sysctl net.ipv4.tcp_congestion_control   # 输出 bbr 即成功
```

### 1. 安装官方 Xray-core（指定版本）

**不要直接装最新版**，指定一个已验证与 mihomo 兼容的版本：

```bash
bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install --version v26.7.28
xray version     # 应显示 Xray 26.7.28
```

**为什么要指定版本：** 安装脚本默认装最新版。截至 2026 年 12 月，最新的 **Xray v26.11.9 与 mihomo（Clash Verge Rev 内核）不兼容**：服务端、客户端参数全部正确，仍然会连不上。客户端测速 timeout，服务端日志只有 `forwarded SNI` 和 `isHandshakeComplete: false`。上游已有相关 issue（MetaCubeX/mihomo #3476）。v26.7.28 配合下文的 `minClientVer` 可正常使用。

**若 `xray version` 显示的不是 26.7.28**（有反馈称新版安装脚本的指定版本参数不生效），手动下载替换：

```bash
apt install -y unzip
cd /tmp
curl -LO https://github.com/XTLS/Xray-core/releases/download/v26.7.28/Xray-linux-64.zip
unzip -o Xray-linux-64.zip -d xray-old
install -m 755 xray-old/xray /usr/local/bin/xray
xray version
systemctl restart xray
```

> - 已在运行的 Xray **不需要先停止**：安装脚本会自动停止、替换、再启动；手动替换时，最后的 `systemctl restart xray` 不能省。
> - 安装脚本 **不会自动升级** Xray，只有手动重跑才会升级。**验证可用后不要主动升级服务端**，见第五部分。

### 2. 生成密钥与参数

将以下输出 **保存到本地文本文件**：

```bash
xray uuid               # UUID
xray x25519             # REALITY 密钥对
openssl rand -hex 8     # ShortId
```

`xray x25519` 新版输出与用途：

| 输出字段 | 旧版名称 | 用在哪里 |
|---|---|---|
| `PrivateKey` | Private key | **服务端** `privateKey`（绝不外泄） |
| `Password`（部分版本显示为 `Password (PublicKey)`） | Public key | **客户端** `public-key` |
| `Hash32` | — | REALITY 不使用，忽略 |

> 忘记公钥时，可用私钥重新算出：`xray x25519 -i <PrivateKey>`，输出中的 Password 即公钥。

### 3. 选择伪装目标（target / SNI）

不要照抄 `www.microsoft.com`、`www.lovelive-anime.jp` 等教程常用目标。

目标网站建议满足：

- 境外网站、国内未被封锁
- 支持 **TLS 1.3** 和 **HTTP/2 (h2)**
- 该域名直接提供内容，不是只做 301 跳转到别的域名
- 最好与 VPS **同机房 / 同 ASN、IP 相近**（加分项，非必须）
- 不要用 Cloudflare 等 CDN 上的网站

| 工具 | 在哪里运行 | 原因 |
|---|---|---|
| RealiTLScanner（找同机房网站） | **本地 Windows** | 在 VPS 上扫描会导致 VPS 被标记 |
| `xray tls ping`、`dig`、`curl --http2` | **VPS** | 测的是"VPS → 目标"这条连接 |

#### 3.1 用 RealiTLScanner 扫描（Windows PowerShell）

从 <https://github.com/XTLS/RealiTLScanner/releases> 下载 `RealiTLScanner-windows-64.exe`，放到如 `D:\tools`：

```powershell
cd D:\tools
.\RealiTLScanner-windows-64.exe -addr <VPS_IP>/24 -thread 10 -out result.csv
```

- **一定要写 `/24` 这样的网段**，只填单个 IP 会进入无限扫描。
- 首次运行若提示"Windows 已保护你的电脑"，点 **更多信息 → 仍要运行**（确认来自官方页面）。
- **扫描时关闭 Clash Verge Rev**，否则 TUN 会把扫描流量带进代理。
- /24 结果不理想时，可扩大到相邻网段，例如 `-addr 54.199.88.0/22`。**最多 /22**，不要在家宽上扫更大范围。

#### 3.2 筛选扫描结果

用 Excel 打开 `result.csv`，重点看 **证书域名** 和 **签发者** 两列。

**直接跳过：**

- 证书域名是 IP，或 `*.compute.amazonaws.com`、`*.cloudfront.net`、`*.elb.amazonaws.com` 等 AWS 自有域名
- 含 `stg`、`staging`、`dev`、`test` 的测试环境（随时可能下线或需要登录）
- `api.`、`admin.`、`vpn.`、`gitlab.` 或随机字符等内部系统

**优先保留：** 公司官网、产品页、新闻站等普通公开网站。支持 `X25519MLKEM768` 的更好。

**小知识：**

- 签发者为 **"Amazon"** 的是 AWS ACM 证书，只能挂在 AWS 负载均衡器 / CloudFront 上，说明这个服务在 AWS 东京机房。
- **通配符 `*.example.com` 不覆盖裸域名 `example.com`**，也不能直接填进 `serverNames`，需要找一个实际能访问的具体子域名（先试 `www`）。
- 同一家公司的不同子域名可能托管在完全不同的地方（例如官网在别家主机，只有 App 后端在 AWS），所以 **必须对最终要用的那个域名单独验证**。

#### 3.3 验证候选域名

**Windows 上**（确认国内能访问、直接返回内容）：

```powershell
curl.exe -I https://<候选域名>
```

> 必须写 `curl.exe`。应返回 `200`（或跳转到同域名下的其他页面）。Windows 自带 curl 显示 `HTTP/1.1` 是正常的，h2 在 VPS 上测。
>
> 若提示 `Could not resolve host`，说明该子域名不存在，换一个。

**VPS 上：**

```bash
# 1. 解析位置
dig +short <候选域名>
curl -s ipinfo.io/<上一步得到的IP>     # 看 org 和 city

# 2. TLS 版本与证书
xray tls ping <候选域名>

# 3. 是否支持 h2，输出 2 即可
curl -sI --http2 -o /dev/null -w '%{http_version}\n' https://<候选域名>
```

结果判断：

- **`dig`**：出现 `xxx.ap-northeast-1.elb.amazonaws.com` 或 `ipinfo` 显示 `AS16509 Amazon` + Tokyo → 同机房，最理想。解析到别处也能用，只是不再"同机房"。
- **`tls ping` 的 "Pinging with SNI"**：TLS 1.3，`Cert's allowed domains` 中 **必须包含你要用的那个域名本身**。
- **`tls ping` 的 "Pinging without SNI"**：如果返回的是另一个无关域名的证书，说明目标在共享主机上，可以用，但要知道它不在你的机房。
- `Post-Quantum key exchange: false` 不影响使用。

**找不到同机房目标时的退路（依次放宽）：**

1. 扩大扫描到 /22；
2. 选一个托管在 AWS 东京（AS16509）、非 CloudFront 的网站；
3. 选一个在日本、满足其他条件的普通网站；
4. 兜底：境外大站（支持 TLS 1.3 + h2、国内可访问），可用但特征更明显。

> 伪装目标随时可以换（同时改服务端 `target`、`serverNames` 和客户端 `servername`），不必在这一步卡太久，先跑通。

下文用 `<目标域名>` 表示最终选定的域名。

### 4. 配置 Xray-core

```bash
nano /usr/local/etc/xray/config.json
```

> **nano 用法：** `Ctrl+K` 删除整行；右键或 `Ctrl+V` 粘贴；`Ctrl+O` 回车保存；`Ctrl+X` 退出。习惯 vim 也可用 vim（粘贴前先输入 `:set paste`）。

清空原有内容，粘贴以下配置（替换所有 `< >` 部分）：

```json
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "<UUID>",
            "flow": "xtls-rprx-vision",
            "email": "laptop"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "raw",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "<目标域名>:443",
          "xver": 0,
          "serverNames": [
            "<目标域名>"
          ],
          "privateKey": "<PrivateKey>",
          "shortIds": [
            "<ShortId>"
          ],
          "minClientVer": "1.8.2"
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    },
    {
      "protocol": "blackhole",
      "tag": "block"
    }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "ip": ["geoip:private"],
        "outboundTag": "block"
      },
      {
        "type": "field",
        "protocol": ["bittorrent"],
        "outboundTag": "block"
      }
    ]
  }
}
```

说明：

- **`target` 填域名，不要填 IP**。很多网站（尤其 AWS 负载均衡器后面的）IP 会变化。
- **`"minClientVer": "1.8.2"` 必须保留。** Xray v26.7.11 起，未显式配置时会自动把最低客户端版本设为 26.3.27，而 mihomo（Clash Verge Rev 内核）在握手中固定声明版本 1.8.2，会被拒绝，客户端报 `REALITY authentication failed`。
- `minClientVer` 只解决 v26.7.x 这一代的问题。**更新的 v26.11.9 还有别的兼容问题，加了 `minClientVer` 也不行**，所以第 1 步要指定版本安装。
- `target` / `raw` 分别是 `dest` / `tcp` 的新名称，旧写法仍兼容。
- `routing` 第一条：禁止经代理访问 VPS 内网/本机地址。第二条：屏蔽 BT，避免版权投诉（不需要可删）。
- 多设备时 **每台设备一个 UUID**（`clients` 中加多条，`email` 填设备名）。
- `show` 改为 `true` 可输出 REALITY 调试信息，排查用（见第六部分），平时保持 `false`。

### 5. 校验并启动

```bash
xray run -test -config /usr/local/etc/xray/config.json    # 显示 Configuration OK.
systemctl restart xray
systemctl status xray        # active (running)
systemctl is-enabled xray    # enabled
```

日志：

```bash
journalctl -u xray -e --no-pager      # 查看最近日志
journalctl -u xray -f                 # 实时跟踪，Ctrl+C 退出
```

**验证伪装是否生效**（在 VPS 上测本机）：

```bash
openssl s_client -connect 127.0.0.1:443 -servername <目标域名> </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer
```

应看到 **目标网站的真实证书**（与 `xray tls ping` 带 SNI 时的证书一致），说明未授权的探测者只能看到一个正常网站。

**从外部验证端口**（Windows PowerShell，先退出 Clash Verge Rev）：

```powershell
Test-NetConnection <VPS_IP> -Port 443    # TcpTestSucceeded 应为 True
```

---

## 第二部分：使用脚本搭建服务端

脚本 `setup-xray-reality.sh`（本仓库 `server/` 目录）把第一部分的大部分步骤自动化：生成 UUID、密钥和 ShortId，写入配置，校验并启动，最后直接输出客户端要用的节点配置。**挑选伪装目标仍需手动**，脚本只负责帮你检查候选域名。

第一部分和第二部分 **二选一**：用脚本时，第一部分可以当作"脚本每一步在做什么"的说明来读。

### 1. 脚本做什么、不做什么

| 脚本会做 | 对应第一部分 |
|---|---|
| 安装所需工具（curl、openssl、ufw、dnsutils、unzip、jq），**只装工具，不升级系统** | 0.3 的工具部分 |
| 检查 SSH 密码登录是否已关闭（**只检查，不修改**） | 0.2 |
| 没有 swap 时创建 1 GB swap，**在任何 apt 操作之前创建**；设置 `vm.swappiness=10` | 0.5 |
| ufw 放行 SSH 端口和 443 并启用 | 0.6 |
| 开启 BBR | 0.7 |
| 安装指定版本 Xray（默认 v26.7.28）；Xray 官方安装脚本装错版本时，自动改为手动下载替换 | 1 |
| 给 Xray 设置 OOM 保护（`OOMScoreAdjust=-500`），内存耗尽时内核优先结束其他进程 | — |
| 生成 UUID（每台设备一个）、REALITY 密钥对、ShortId | 2 |
| 检查伪装目标：解析位置与 ASN、是否在 CDN 上、TLS 1.3、证书、h2、是否跳转到别的域名 | 3.3 的 VPS 部分 |
| 写入配置（含 `minClientVer`）、校验、启动、设置开机自启 | 4、5 |
| 验证本机 443 返回的是目标网站的真实证书 | 5 |
| 输出 Clash 节点配置（含 `support-x25519mlkem768`）和 `vless://` 分享链接 | 第三部分所需参数 |

| 脚本不做（需手动） | 见 |
|---|---|
| 购买实例、绑定静态 IP、检测 IP 是否被墙、Lightsail 防火墙放行 443 | 第零部分 |
| 登录服务器、配置自己的 SSH 密钥 | 第一部分 0.1 |
| 修改 SSH 配置（脚本发现密码登录未关闭只会提示） | 第一部分 0.2 |
| **系统更新（`apt upgrade`）、自动安全更新**：按需自行决定 | 第一部分 0.3、0.4 |
| 用 RealiTLScanner 扫描、筛选候选域名 | 第一部分 3.1、3.2 |
| 收紧 SSH、创建快照 | 第四部分 |

### 2. 可修改的参数

下载脚本后（见第 3 节），在 VPS 上用 `nano setup-xray-reality.sh` 修改开头几行；长期要用的改动建议直接改仓库里的脚本并提交：

| 参数 | 默认值 | 说明 |
|---|---|---|
| `XRAY_VERSION` | `v26.7.28` | 已验证与 mihomo 兼容的版本，**不要随意改成最新版**（原因见第一部分第 1 步） |
| `DEVICES` | `(laptop iphone)` | 为每台设备各生成一个 UUID，名字会写入 `email` 字段 |
| `NODE_NAME` | `Tokyo-VLESS` | 输出的客户端节点名。**换地区时必须改**，例如 `HK-VLESS`，否则在机场订阅中同时加两个节点会重名（见第八部分） |
| `SWAP_SIZE` | `1G` | 已有 swap 时不创建。512 MB、1 GB 及更大内存的机型都可以用 1G，不必修改 |
| `PORT` | `443` | 一般不改 |

> 仓库通过 `.gitattributes` 统一为 **LF 换行**，从 GitHub 下载的脚本不会有换行问题。如果用的是 Windows 上编辑过、未经仓库的副本，运行时报 `$'\r': command not found`，在 VPS 上执行 `sed -i 's/\r$//' setup-xray-reality.sh` 修正。

### 3. 完整流程

**1. 控制台准备（手动）：** 按第零部分创建实例、绑定静态 IP、检测 IP、Lightsail 防火墙放行 443。

**2. 本地扫描（手动）：** 按第一部分 3.1、3.2 在 Windows 上扫描，挑出几个候选域名，先用 `curl.exe -I` 确认国内能访问。

**3. 下载脚本：** 登录 VPS 后，在家目录执行：

```bash
curl -fsSLO https://raw.githubusercontent.com/fanww2026/ProxyClash/main/server/setup-xray-reality.sh
```

> 文件保存为当前目录下的 `setup-xray-reality.sh`，之后的 `check`、`install`、`add-device`、`show` 都用它。
> 想固定使用某个版本时，把链接中的 `main` 换成 tag 名（如 `v8`）或 commit ID。
> 也可以不落盘直接运行：`curl -fsSL <上面的链接> | sudo bash -s -- check 候选1.jp`，但以后用 `show` 等命令时仍要下载，所以推荐先下载。

**4. 检查候选域名：** 登录 VPS 后执行（可一次检查多个）：

```bash
sudo bash setup-xray-reality.sh check 候选1.jp 候选2.jp 候选3.com
```

每个域名会逐项显示 ✓ / ✗ / !，最后汇总哪些满足必要条件：

- ✗（必要条件）：解析失败、在 CDN 上、不支持 TLS 1.3、证书不含该域名、不支持 h2、跳转到其他域名。
- !（提示）：与 VPS 不同 ASN、返回非 2xx 等，可以用，但不是最理想。

从满足条件的域名里挑一个，优先选与 VPS 同 ASN 的。

> 新实例第一次运行 `check` 时，脚本会 **先创建 swap，再安装所需工具**，所以这一步也会改动系统（swap、少量工具），但不会安装 Xray。

**5. 系统更新（手动，可选）：** 按第一部分 0.3、0.4 自行决定是否执行。**放在 `check` 之后做**：这时 swap 已经建好，512 MB 机型执行 `apt upgrade` 时不会因内存不足被中断。

**6. 安装：**

```bash
sudo bash setup-xray-reality.sh install <目标域名>
```

脚本会再检查一次目标；不通过时询问是否继续。整个过程一般一两分钟。结束时输出每台设备的节点配置，例如：

```yaml
# ---------- 设备：laptop ----------
  - name: "Tokyo-VLESS"
    type: vless
    server: <VPS_IP>
    port: 443
    uuid: <laptop 的 UUID>
    ...
    reality-opts:
      public-key: "<公钥>"
      short-id: "<ShortId>"
      support-x25519mlkem768: true
    client-fingerprint: chrome
```

把 **整段输出**（或 `/root/xray-client-info.txt` 的内容）保存到本地仓库的 `local/xray-client-info.txt`，再按第三部分第 2 节用 `render-config.sh` 自动生成各设备的客户端配置。`local/` 目录已被 `.gitignore` 忽略，不会上传。

也可以手动把对应设备的这一段替换到客户端配置文件 `proxies` 下的同名节点。iPhone 等非 Clash 客户端可以使用输出中的 `vless://` 分享链接。

**7. 收尾（手动）：** 按脚本最后的提示：本地 `Test-NetConnection` 测试 443 → 客户端测速、泄漏检测（第三部分）→ 收紧 SSH、创建快照（第四部分）。

### 4. 其他命令

| 命令 | 作用 |
|---|---|
| `sudo bash setup-xray-reality.sh show` | 重新输出所有设备的客户端配置 |
| `sudo bash setup-xray-reality.sh add-device ipad` | 新增一台设备：生成新 UUID，校验、重启 Xray，并输出这台设备的配置。不影响现有设备 |

**删除设备** 脚本没有提供，按第五部分"单独撤销"手动编辑 `config.json` 删掉对应条目后重启 Xray。

### 5. 注意事项

- **客户端信息保存在 `/root/xray-client-info.txt`**（仅 root 可读，`show` / `add-device` 时会更新）。内容等同于密码，保存到本地仓库的 `local/xray-client-info.txt`（不会上传），不要外传。
- **对已搭好的机器再次运行 `install`**：脚本会提示"将重新生成 UUID / 密钥，所有现有客户端都需要更新"，确认后才继续；旧配置自动备份为 `config.json.bak.<时间>`。只想加设备用 `add-device`，只想看配置用 `show`。
- **升级 Xray 不要用 `install`**（会重新生成密钥），按第五部分的升级步骤操作。
- 脚本需要从 GitHub 下载 Xray，VPS 访问 GitHub 失败时安装会中止，稍后重试即可。
- 第一次在新地区使用时，建议在全新实例上运行；跑通后创建快照，以后新开机器优先从快照恢复（第四部分）。

### 6. 不同规格、地区与商家

脚本不依赖内存大小，**512 MB、1 GB 及更高规格的实例都可以直接运行**，不需要修改。

**512 MB 机型（Lightsail $5）：**

- 选 **带公网 IPv4** 的套餐（Nano-0.5GB Linux with public IPv4），**不要选 $3.5 的 IPv6-only 套餐**：没有 IPv4，客户端（`ipv6: false`）连不上，也不能绑定静态 IPv4。
- 流量额度 1 TB（进站 + 出站），个人使用通常足够；CPU 性能基线为 5%（1 GB 机型为 10%），代理日常占用远低于此，可在实例页 **指标** 中查看 CPU 突发容量是否被持续消耗。
- 系统更新务必放在 `check` / `install` 之后（见上文第 3 节第 5 步）。

**换到其他地区：**

- 修改 `NODE_NAME`（如 `HK-VLESS`）。
- 按第零部分第 3 步先检测新 IP 是否被墙。
- 按第一部分 3.1 用新 IP 的网段重新扫描，挑选新地区的伪装目标，再用 `check` 验证。
- `install` 会生成新的 UUID / 密钥，在客户端作为一个新节点添加，不影响原有节点。
- 部分地区（如香港、孟买、悉尼）的 Lightsail 流量额度只有其他地区的一半。

**换到其他 VPS 商家：**

- 系统需为 Ubuntu / Debian（脚本使用 apt），架构需为 x86_64 或 arm64。
- 部分商家镜像自带 iptables 规则（如 Oracle Cloud），可能与 ufw 冲突，搭建后务必从外部测试 443。
- 脚本结尾的提示以 Lightsail 控制台为准，其他商家按其控制台操作对应的防火墙和快照。

---

## 第三部分：客户端配置（Clash Verge Rev）

### 0. 下载正确的客户端

只从官方 GitHub 发布页下载 **Clash Verge Rev**：<https://github.com/clash-verge-rev/clash-verge-rev/releases>

**请使用最新版**，旧版内核可能不支持下文的 `support-x25519mlkem768` 选项。

### 1. 创建本地配置文件

1. 左侧 **订阅 (Profiles)** → 右上角 **新建 (New)** → 类型 **Local** → 命名 `VLESS-Global` → 保存。
2. 右键该卡片 → **编辑文件 (Edit File)**。

### 2. 编写 YAML 配置

**方式一：用仓库模板自动生成（推荐，带分流规则）**

在本地仓库根目录执行（Windows 需先把 `C:\Program Files\Git\bin` 加入 PATH，之后在 PowerShell 中也能直接运行 `bash`，见[仓库 README](../README.md#windows在-powershell-中运行脚本)）：

```bash
bash clash/scripts/render-config.sh          # 为 local/xray-client-info.txt 中的每台设备生成配置
```

脚本把 `clash/config.template.yaml` 中的占位节点替换成对应设备的真实节点，输出到 `local/config-<设备>.yaml`。如果改过 `NODE_NAME`，模板中引用的节点名会一并替换。打开生成的 `local/config-laptop.yaml`，全选复制，在上一步 **编辑文件** 中清空默认内容后粘贴保存。模板或节点更新后，重新运行脚本再粘贴一次。只改分流规则不需要重新生成，规则说明见 [clash/README.md](../clash/README.md)。

**方式二：手动编写（全局代理，不分流）**

清空默认内容，粘贴以下配置（替换所有 `< >` 部分）：

```yaml
ipv6: false

proxies:
  - name: "Tokyo-VLESS"
    type: vless
    server: <VPS_IP>
    port: 443
    uuid: <UUID>
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: <目标域名>
    reality-opts:
      public-key: "<Password，即公钥>"
      short-id: "<ShortId>"
      support-x25519mlkem768: true
    client-fingerprint: chrome

proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - Tokyo-VLESS

dns:
  enable: true
  listen: 127.0.0.1:1053          # 只监听本机，不暴露给局域网
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  respect-rules: true             # DNS 查询本身也按 rules 走，即经代理发出
  nameserver:                     # IP 形式的 DoH，无需额外解析
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
  proxy-server-nameserver:        # 仅用于解析"节点域名"；节点填 IP 时不会用到
    - https://223.5.5.5/dns-query

rules:
  # 局域网直连（路由器、打印机、NAS 等），不需要可删除
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  # 拒绝 QUIC (UDP 443)，让浏览器回落到 TCP（可选）
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT
  # 其余全部走代理
  - MATCH,Proxy
```

**易错点（务必逐字检查）：**

- 字段名是 `servername`，不是 `server-name` 或 `sni`。mihomo 遇到不认识的字段会 **静默忽略**，不报错。
- `public-key`、`short-id`、`support-x25519mlkem768` 必须比 `reality-opts` **多缩进两个空格**；缩进只能用空格，不能用 Tab。
- `public-key` 和 `short-id` **加引号**。ShortId 若恰好全是数字或形如 `12e45678`，不加引号会被 YAML 当成数字，值就变了。
- `support-x25519mlkem768: true` 用于通过新版 Xray 的客户端指纹检查，必须保留。

保存后，在 **订阅** 页重新点一下该配置使其重新加载。

> 若设置中开启了 **DNS 覆写**，会替换配置文件里的 `dns` 段。请关闭，或在覆写中填入相同设置。

### 3. 启用并连接

1. **订阅** 页选中 `VLESS-Global`。
2. **代理** 页选中 `Tokyo-VLESS`，点测速图标，应显示延迟数值而非 timeout。
3. **设置** 页：先安装 **服务模式 (Service Mode)**，再开启 **虚拟网卡模式 (TUN Mode)**。系统代理可开可关，**真正的全局依靠 TUN**。

> 只开系统代理时，只有遵守系统代理设置的程序（主要是浏览器）走代理，系统 DNS 也不经过 Clash。TUN 会接管整机流量和 DNS。

### 4. 泄漏检测

- <https://ipleak.net> 或 <https://browserleaks.com/dns>：IP 应为东京 AWS 地址，DNS 应为 Cloudflare / Google 境外节点，不应出现国内运营商 DNS。
- <https://browserleaks.com/webrtc>：不应显示真实 IP；若泄漏，在浏览器中禁用 WebRTC 或使用相应扩展。

---

## 第四部分：收尾——SSH 只对 Lightsail 浏览器开放

**前提：** 服务端（第一或第二部分）和客户端（第三部分）全部完成，客户端正常上网，泄漏检测通过。

AWS 没有传统的 VNC 控制台，Lightsail 的"浏览器 SSH"本质上也走 22 端口，所以 **不要彻底关闭 22**，而是让 22 只接受 Lightsail 浏览器 SSH 的连接。效果：公网扫描看不到 22，你仍可在控制台里一键登录。

| 端口 | 用途 | 处理 |
|---|---|---|
| 22 (SSH) | 远程管理 | **仅允许 Lightsail 浏览器 SSH** |
| 443 (Xray) | 代理本身 | **对所有 IPv4 开放**，必须保留 |

### 1. 先确认浏览器 SSH 可用

实例页点 **使用 SSH 连接**，能登录、`sudo -i` 后执行 `ufw status` 正常即可。

浏览器 SSH 支持粘贴（快捷键不行时，使用窗口中的剪贴板功能），修改配置一般不需要再开放 22。

### 2. 收紧 SSH 规则

实例页 → **网络** → IPv4 防火墙 → 编辑 SSH 规则 → 允许来源改为 **仅限 Lightsail 浏览器 SSH**（Restrict to Lightsail browser SSH）→ 保存。IPv6 防火墙若有 SSH 规则，同样处理或删除。

> VPS 内的 ufw **保留** `22/tcp`，不要删除，否则浏览器 SSH 也会被挡住。

### 3. 从外部验证

本地 PowerShell，**先完全退出 Clash Verge Rev**：

```powershell
Test-NetConnection <VPS_IP> -Port 22     # TcpTestSucceeded 应为 False
Test-NetConnection <VPS_IP> -Port 443    # TcpTestSucceeded 应为 True
```

测试完重新打开 Clash Verge Rev，确认代理正常。

### 4. 需要本地 SSH 时：临时放开

如需用本地 PowerShell 登录（例如粘贴大量内容）：

1. Lightsail 防火墙中把 SSH 规则来源临时改回 **任何 IPv4 地址**（或只填你当前的公网 IP）；
2. `ssh ubuntu@<VPS_IP>` 完成操作；
3. 立刻改回 **仅限 Lightsail 浏览器 SSH**。

> 密钥登录 + 关闭密码登录要始终保留，这样临时放开的几分钟里也不会被暴力破解。

### 5. 创建快照（强烈建议）

一切正常后，在实例页 **快照 (Snapshots)** 创建一个手动快照。快照按存储量收取少量费用。

快照的用处：

- Lightsail 没有串口控制台，万一 SSH 配置改坏或系统出问题，可以从快照新建实例快速恢复。
- **以后需要新开机器时，优先从快照新建，而不是重新搭建。** 快照里的 Xray 版本和配置都是验证过能用的。重新搭建会装上当时的最新版 Xray，可能遇到新的兼容问题。
- 从快照新建实例后，把静态 IP 改绑到新实例，客户端无需任何改动。
- 快照只能恢复到 **相同或更大** 的套餐，不能降配（降配方法见第五部分）。

> 修改过服务端配置（如新增设备 UUID、更换伪装目标）并验证可用后，记得重新打一个快照，删除旧的。

---

## 第五部分：日常维护与安全习惯

- **日常管理**：Lightsail 控制台 → 使用 SSH 连接 → `sudo -i`。
- **系统补丁**：由自动更新负责。未开启自动重启时，每一两个月执行一次 `reboot`。
- **升级 Xray：能用就不要主动升级服务端。** Xray 为对抗识别会频繁调整 REALITY 的细节，mihomo 跟进往往要几周；服务端一旦先升级，客户端就可能暂时连不上。确实需要升级时：
  1. 先到 mihomo 的 GitHub issues（<https://github.com/MetaCubeX/mihomo/issues>）搜索新版本号，确认没有不兼容的报告；
  2. 升级前打一个快照；
  3. 用安装脚本指定版本升级（`install --version vX.Y.Z`），`xray version` 确认版本，`xray run -test -config /usr/local/etc/xray/config.json` 校验；
  4. **立即用客户端测速**。不通时先确认服务端 `minClientVer` 与客户端 `support-x25519mlkem768` 仍在、Clash Verge Rev 是最新版；仍不行就 **装回原来的版本**（第一部分第 1 步），不要在新版本上反复排查。
- **记住当前版本**：把 `xray version` 的输出记到本地笔记里，下次出问题时能对比。
- **客户端**：跟随 Clash Verge Rev 官方更新，一般不会出问题。
- **流量与费用**：定期在实例页 **指标** 查看流量；保留预算提醒。
- **IP 被墙时**：按第零部分第 3 步换静态 IP，然后只需修改客户端 `server`，服务端无需改动（Xray 监听 `0.0.0.0`）。新 IP 若在不同网段，可重新扫描挑选同机房目标（可选）。
- **更换实例规格（如 1 GB 降到 512 MB），保持客户端不变：**
  1. 旧机器上 `cat /usr/local/etc/xray/config.json`，把内容保存到本地（含私钥，不外传）。
  2. 新建实例（先不绑静态 IP），Lightsail 防火墙放行 443、删除 80；按第二部分依次执行 `check` → 系统更新（可选）→ `install <原目标域名>`。
  3. 用旧的 `config.json` 覆盖新生成的配置，执行 `xray run -test -config /usr/local/etc/xray/config.json && systemctl restart xray`。UUID、密钥、ShortId 与原来一致。
  4. 静态 IP 从旧实例解绑，绑定到新实例。IP 不变，伪装目标沿用，客户端无需改动。再执行 `sudo bash setup-xray-reality.sh show` 按正确 IP 刷新信息文件。
  5. 客户端测速、泄漏检测通过后：收紧 SSH、为新实例打快照，删除旧实例和旧快照（旧快照无法恢复到更小的套餐，留着只会收费）。
- **保密**：UUID、PrivateKey、ShortId 等同于密码，不分享、不发群、不截图；节点多人使用或流量异常时更容易被封。
- **单独撤销**：每台设备一个 UUID，设备丢失时删掉对应条目并重启 Xray。
- **账号安全**：AWS 账户保持 MFA；SSH 私钥妥善保管。
- **正确认识保护范围**：
  - 加密的是"你的设备 ⇄ VPS"这一段，本地运营商只能看到你在和一台东京服务器通信。
  - AWS 理论上能看到你访问了哪些站点（HTTPS 内容仍加密）。
  - 这不是匿名工具，目标网站看到的是 VPS 的 IP。

---

## 第六部分：故障排查

### 测速显示 timeout / 无法上网

按顺序排查：

**1. 看客户端日志。** Clash Verge Rev 左侧 **日志** 页，点一次测速后看新出现的报错：

| 报错关键词 | 含义 | 下一步 |
|---|---|---|
| `i/o timeout`、`connection refused` | 网络不通 | 第 2 步 |
| `REALITY authentication failed` | 连上了 Xray，但验证未通过 | 第 3、4 步 |

**2. 检查端口连通**（先退出 Clash）：

```powershell
Test-NetConnection <VPS_IP> -Port 443
```

为 `False` 时，检查 Lightsail 防火墙是否有 443、`ufw status` 是否有 `443/tcp`、`systemctl status xray` 是否运行；也可能是 IP 被墙（按第零部分第 3 步检测）。

> 客户端测速显示 timeout，日志里却可能是 `REALITY authentication failed`，以日志为准。

**3. `REALITY authentication failed` 的常见原因：**

- **Xray 版本问题（最常见，尤其是新开机器时）**：先在 VPS 上执行 `xray version`。若不是第一部分第 1 步指定的 v26.7.28（例如装到了 v26.11.9），先 **装回 v26.7.28** 再测，见下文"案例"。
- **版本兼容配置**：服务端缺少 `"minClientVer": "1.8.2"`，或客户端缺少 `support-x25519mlkem768: true`，或 Clash Verge Rev 不是最新版。
- 公钥不匹配：在 VPS 上执行 `grep privateKey /usr/local/etc/xray/config.json`，再执行 `xray x25519 -i <私钥>`，输出的 Password 必须与客户端 `public-key` 完全一致（注意两条命令要分开执行）。
- `short-id` 未加引号被 YAML 转成数字，或与服务端 `shortIds` 不一致。
- `servername` 拼写错误、缩进错误，或不在服务端 `serverNames` 中。
- 修改服务端配置后没有重启 Xray。

**4. 让服务端显示它收到了什么：**

把 `realitySettings` 中的 `show` 改为 `true`，然后：

```bash
xray run -test -config /usr/local/etc/xray/config.json && systemctl restart xray
journalctl -u xray -f
```

只看 REALITY 相关的行：

```bash
journalctl -u xray -f | grep REALITY
```

客户端点一次测速，日志会打印收到的 SNI 等信息。Clash 会自动重试、做健康检查，所以点一次测速日志会反复输出多组，这是正常的。

- SNI 为空或不是 `<目标域名>` → 客户端 `servername` 没生效。
- 出现 `forwarded SNI: <目标域名>` → 服务端 **没有认出这是你的客户端**，把连接当作陌生探测转发给了伪装网站，随后出现 `hs.c.isHandshakeComplete.Load(): false`。说明 SNI 已正确送达，**问题不在 `servername`**，而在验证环节：
  - 同一次连接还打印了 `ClientVer`、`ClientShortId` 等行 → 服务端已解出客户端信息，对比 ShortId 是否一致、ClientVer 是否低于 `minClientVer`；
  - 只有 `forwarded SNI` 和 `isHandshakeComplete: false` 两类行 → 服务端在更早的阶段就拒绝了。先确认公钥、`serverNames` 无误，再 **检查 Xray 版本**（第 3 步第一条）。

排查完把 `show` 改回 `false` 并重启 Xray。

**5. 检查伪装目标是否失效**（换过机器、隔了很久没用、或怀疑目标网站有变化时）：

```bash
dig +short <目标域名>
xray tls ping <目标域名>
curl -sI --http2 -o /dev/null -w '%{http_version}\n' https://<目标域名>
```

带 SNI 时为 TLS 1.3、证书包含该域名、`curl` 输出 `2`，就说明目标正常。不满足时，按第一部分第 3 步重新挑选目标。

不确定时可做对照测试：临时把服务端 `target`、`serverNames` 和客户端 `servername` 三处都换成 `www.microsoft.com`（仅测试用）。换了能通说明是原目标的问题，换了也不通则与目标无关。

**6. 确认服务器自身能上网：**

```bash
curl -sI https://www.gstatic.com/generate_204 | head -1     # 应返回 HTTP/2 204
```

### 案例：新开机器后，同样的配置连不上

**现象：** 之前搭建成功，重新开了一台 Lightsail 实例，沿用同一个静态 IP 和同一个伪装目标，按本文重新搭建。UUID、密钥、ShortId 都重新生成并逐项核对过，客户端测速仍是 timeout。服务端开启 `show` 后，日志反复出现：

```text
REALITY remoteAddr: x.x.x.x:xxxx    forwarded SNI: <目标域名>
REALITY remoteAddr: x.x.x.x:xxxx    hs.c.isHandshakeComplete.Load(): false
```

**排查：**

1. 端口通、日志里 SNI 正确 → 排除网络、防火墙和 `servername`；
2. `xray tls ping` 等检查伪装目标一切正常 → 排除伪装目标；
3. `xray version` 显示 **Xray 26.11.9**。新机器上的安装脚本装到了最新版，而上次搭建时装的是旧版。

**原因：** Xray v26.11.9 的 REALITY 服务端与 mihomo 客户端不兼容（MetaCubeX/mihomo #3476），mihomo 发起的连接不会被认作合法客户端，因此被转发给伪装网站。

**解决：** 服务端装回 v26.7.28（第一部分第 1 步，无需先停止服务），重启 Xray 后立即连通。

**教训：**

- 安装时指定版本；
- 验证可用后打快照，以后新开机器从快照恢复；
- 不主动升级服务端（第五部分）。

### 求助时提供的信息

客户端日志报错、`Test-NetConnection` 结果、`journalctl -u xray -f` 输出、`xray version` 和 Clash Verge Rev 内核版本。**发出前打码 UUID、公钥、私钥、ShortId 和 IP。**

---

## 第七部分：常见代理协议简介

客户端和教程里会出现很多协议名称。本部分说明它们的区别，以及本文为什么选 VLESS + Reality。**只是背景知识，不需要改动现有配置。**

### 1. 按"如何躲避识别"分代理解

**第一代：Shadowsocks（Outline 使用的协议）**

- 把流量加密成看起来完全随机的数据，"什么都不像"。
- 问题：正常网络流量都有特征（如 HTTPS 以 TLS 握手开头），纯随机数据反而显眼，可被统计特征和主动探测识别。近几年在国内越来越容易导致 IP 被封。
- 所以 **Outline 客户端连不上本文的服务器**：它只支持 Shadowsocks（及其 WebSocket 变体），不支持 VLESS。

**第二代：VMess（V2Ray 原始协议）**

- 自带加密，功能多，但结构复杂，也有可识别的特征。目前基本被 VLESS 取代。

**第三代：Trojan——伪装成"自己的 HTTPS 网站"**

- 需要 **自己的域名 + 真实证书**，服务器上同时运行一个真网站。
- 客户端完成标准 TLS 握手后发送密码：密码正确 → 代理；密码错误或陌生探测 → 交给背后的真网站，对方只看到普通网页。
- 在防火墙看来就是在访问一个普通 HTTPS 网站。

**第四代：VLESS + XTLS-Vision + Reality（本文使用）**

- **Reality**：不需要自己的域名和证书，握手时"借用"一个真实网站（第一部分第 3 步选的伪装目标）的身份和证书。授权客户端凭公钥 / ShortId 通过验证进入代理；未授权的探测者被转发到那个真网站，看到的是它真实的证书和网页。
- **VLESS**：很轻的外壳，只负责用 UUID 识别用户，本身不加密（加密由 TLS / Reality 完成）。
- **XTLS-Vision**：减少"TLS 套 TLS"留下的流量特征（见下文），同时提高性能。

**另一类：基于 UDP 的 Hysteria2 / TUIC**

- 基于 QUIC（UDP），在丢包严重、晚高峰拥堵的线路上速度表现突出。
- 国内部分地区 / 运营商会对 UDP 限速或干扰，效果因线路而异。

### 2. 对比总览

| 协议 | 伪装方式 | 需要自己的域名 | 当前在国内的情况 |
|---|---|---|---|
| Shadowsocks | 看起来像随机数据 | 不需要 | 容易被识别，不推荐单独使用 |
| VMess | 自有加密格式 | 不需要（可选） | 基本淘汰 |
| Trojan | 伪装成你自己的 HTTPS 网站 | **需要** + 证书 | 可用，但维护较麻烦 |
| VLESS + Reality | 伪装成别人的真实网站 | 不需要 | 目前主流方案之一 |
| Hysteria2 / TUIC | 基于 UDP 的 QUIC | 可选 | 速度快，看线路和运营商 |

### 3. 有自己的域名时，Trojan 是否更好？

不一定，两者是不同的取舍。

**Trojan（自有域名）的优势：**

- **SNI 与 IP 一致**：Reality 的 SNI 声称访问伪装目标，实际连接的却是你的 VPS IP，与该网站真实 IP 不符，防火墙若核对就能发现不一致（这也是第一部分建议挑"同机房、同 ASN"目标的原因）。Trojan 用自己的域名，不存在这个问题。
- **可以套 CDN 救急**：域名可挂到 Cloudflare 等 CDN 后（走 WebSocket / gRPC），IP 被封后仍能经 CDN 使用。Reality 不能套 CDN。

**Trojan 的劣势：**

- **"TLS 套 TLS"特征**：经 Trojan 访问 HTTPS 网站时，外层 TLS 里又跑一次 TLS 握手，这种流量节奏可被统计识别。标准 Trojan 没有处理，VLESS 的 XTLS-Vision 专门处理这一点。
- **域名本身是目标**：域名关联注册和付款信息；证书签发会记录到公开的证书透明度 (CT) 日志；"新域名 + 新证书 + 一个访问者 + 大流量"的组合本身不正常；域名可被单独封锁（SNI 阻断、DNS 污染），被封后需换域名、重签证书。Reality 借用的是正常网站的身份，封锁代价高得多。
- **维护更麻烦**：证书需自动续期，伪装网站需持续正常运行，配置项多，任何一处出错都可能暴露。

| | Trojan（自有域名） | VLESS + Reality |
|---|---|---|
| SNI 与 IP 一致 | ✓ | ✗（靠选同机房目标弥补） |
| 可套 CDN 救急 | ✓ | ✗ |
| 处理 TLS 套 TLS 特征 | ✗ | ✓（Vision） |
| 不依赖自己的域名 | ✗ | ✓ |
| 搭建与维护难度 | 较高 | 较低 |

**结论：** 个人使用，VLESS + Reality 综合更合适，本文继续使用它。

域名的好处不一定要通过 Trojan 获得。常见做法是 **主力用 VLESS + Reality，另备一条"域名 + CDN"的备用通道**（如 VLESS + WebSocket + TLS 套 Cloudflare），平时不用，IP 被封、等待换 IP 期间临时使用。本文暂未包含此方案。

### 4. 选择客户端时看什么

客户端支持的协议列表往往很长，这只表示它"什么都能连"。连接本文的服务器，只需确认客户端同时支持：

- **VLESS**
- **REALITY**
- **XTLS-Vision**（`flow: xtls-rprx-vision`）

另外注意第一部分第 4 步提到的版本检查：服务端 `minClientVer` 会拒绝在握手中声明版本过低的客户端。更换新客户端（尤其是非 mihomo、非 Xray 内核的客户端）后若报 `REALITY authentication failed`，参考第六部分排查。

---

## 第八部分：在机场订阅中加入自建节点（按网站分流）

**场景：** 平时使用机场订阅，只让 **指定网站** 走自己的 AWS 节点（例如需要固定 IP 的网站、机场节点访问受限的网站），其余流量仍按机场规则走。

**做法：** 使用 Clash Verge Rev 订阅卡片右键菜单中的 **编辑节点** 和 **编辑规则**。

- 不需要扩展脚本，也不需要新建代理组：规则可以直接指向节点名。
- 这两处的修改单独保存在本机，**更新机场订阅不会覆盖**，也不会上传给机场。

> **不要直接改机场订阅的文件**，每次更新订阅都会被覆盖。
>
> **也不要用"扩展覆写配置"中的 `prepend-proxies` / `prepend-rules`。** 实测在当前版本的 Clash Verge Rev 中不生效：保存后"规则"页看不到新增的规则。新版的覆写只做同名字段替换，不再支持插入到最前面。

### 1. 前提

- 服务端和客户端（第三部分）已完成，`VLESS-Global` 配置下 `Tokyo-VLESS` 测速正常（说明节点参数无误）。
- 扩展覆写配置中如果之前加过 `prepend-proxies` / `prepend-rules`，**先删掉**，只保留文件原有内容。同名节点重复定义会导致整个配置加载失败。

### 2. 编辑节点：添加 AWS 节点

**订阅** 页 → 右键 **机场订阅** 卡片 → **编辑节点** → 切换到 **高级（文本）模式**，内容整体替换为（替换所有 `< >` 部分，与 `VLESS-Global` 中的参数相同）：

```yaml
prepend:
  - name: Tokyo-VLESS
    type: vless
    server: <VPS_IP>
    port: 443
    uuid: <UUID>
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: <目标域名>
    reality-opts:
      public-key: "<Password，即公钥>"
      short-id: "<ShortId>"
      support-x25519mlkem768: true
    client-fingerprint: chrome
append: []
delete: []
```

保存后关闭，**重新打开一次"编辑节点"确认节点还在**。

**"保存了，下次打开又没了"的常见原因：**

- 使用表单方式时，填好后没有先点 **前置添加 / 后置添加** 就直接点了保存，节点并没有进入列表。
- 高级模式中 YAML 格式有错（缩进不对、用了 Tab），保存时被静默丢弃。缩进只能用空格，`reality-opts` 下的三行比它多缩进两个空格。

### 3. 编辑规则：指定走 AWS 的网站

**订阅** 页 → 右键 **机场订阅** 卡片 → **编辑规则**，两种方式任选：

**表单方式：** 规则类型选 `DOMAIN-SUFFIX` → 规则内容填域名（如 `github.com`）→ 代理策略下拉框选 `Tokyo-VLESS` → 点 **前置添加** → 保存。

> 代理策略下拉框里没有 `Tokyo-VLESS`，说明第 2 步没有成功。

**高级（文本）模式：**

```yaml
prepend:
  - DOMAIN-SUFFIX,github.com,Tokyo-VLESS
  - DOMAIN-SUFFIX,example.com,Tokyo-VLESS
append: []
delete: []
```

**必须用"前置"（`prepend`）。** Clash 的规则从上往下匹配，命中第一条就停止。放在后面的话，机场的规则（尤其是最后的 `MATCH`）会先命中，你的规则永远不会生效。

**常用规则类型：**

| 写法 | 匹配范围 |
|---|---|
| `DOMAIN-SUFFIX,example.com,Tokyo-VLESS` | example.com 及其所有子域名（最常用） |
| `DOMAIN,www.example.com,Tokyo-VLESS` | 只匹配这一个域名 |
| `DOMAIN-KEYWORD,example,Tokyo-VLESS` | 域名中包含该关键词即匹配，范围较大，慎用 |

### 4. 生效与验证

保存后，在 **订阅** 页重新点一下机场订阅，使其重新加载。

1. **规则** 页：最上面应出现 `DOMAIN-SUFFIX  github.com  Tokyo-VLESS`。
2. 打开该网站，**连接** 页：对应连接的代理链应显示 `Tokyo-VLESS`，其他网站仍为机场的节点或策略组。

> 节点没有加入任何代理组，所以 **代理** 页可能看不到 `Tokyo-VLESS`，这是正常的。以"规则"页和"连接"页为准。

### 5. 注意事项

- **一个网站往往用到多个域名**（静态资源、API、登录等）。只写主域名时，页面可能有一部分仍走机场。打开网站后在 **连接** 页查看还有哪些相关域名走了机场，按需补充规则。
- **规则跟着订阅走**：编辑节点 / 编辑规则只对这一个机场订阅生效。更换机场或新导入订阅后，需要重新添加。
- **服务端参数变了**（换 IP、换伪装目标、换密钥）：`VLESS-Global` 和这里的"编辑节点"**两处都要改**。
- **DNS 沿用机场配置**：此方式下 DNS 由机场配置决定，不使用第三部分 `VLESS-Global` 中的 DNS 设置。只需按网站分流时这样即可；需要整机严格防 DNS 泄漏时，切换回 `VLESS-Global`。
- **`VLESS-Global` 可以保留**作为"全部走 AWS"的备用方案。同一时间只能启用一个配置，在 **订阅** 页切换即可。
- **流量**：走 AWS 的网站会消耗 Lightsail 流量额度（进站 + 出站都计入，见第零部分第 1 步），大流量网站（视频、下载）建议仍走机场。

---

## 附录：修订记录

> 各版本记录中的章节编号已按 v7 的编号更新。

### v8.1（2026-12）：放入 Git 仓库

- 文档和脚本放入仓库 `fanww2026/ProxyClash` 的 `server/` 目录，文件名不再带版本号。
- 第二部分：获取脚本改为在 VPS 上 `curl` 下载，不再从本地上传；脚本也支持 `curl ... | sudo bash -s -- <命令>` 方式运行。
- 客户端信息统一保存到本地仓库的 `local/`（已被 `.gitignore` 忽略）；第三部分新增用 `clash/scripts/render-config.sh` 由模板自动生成客户端配置。
- 脚本中去掉了伪装目标示例域名。

### v8（2026-12）

- **脚本适配 512 MB 机型**：swap 在任何 apt 操作之前创建，并设置 `vm.swappiness=10`；Xray 增加 OOM 保护（`OOMScoreAdjust=-500`）。适用于 512 MB、1 GB 及更高规格，无需修改。
- 第二部分完整流程调整顺序：系统更新移到 `check` 之后（此时 swap 已建好）。
- 第二部分新增第 6 节"不同规格、地区与商家"：512 MB 套餐的选择与注意事项、换地区和换商家时需要改什么。
- 第零部分补充 512 MB 套餐选项、IPv6-only 套餐不可用、快照不能降配；第一部分 0.3 补充 512 MB 机型先建 swap 再更新。
- 第五部分新增"更换实例规格"的迁移步骤（沿用旧配置，客户端无需改动）。

### v7（2026-12）

- **新增"第二部分：使用脚本搭建服务端"**：脚本 `setup-xray-reality.sh` 自动完成工具安装、swap、ufw、BBR、安装指定版本 Xray、生成 UUID / 密钥 / ShortId、写入配置并启动、验证伪装，并输出客户端节点配置和分享链接；提供 `check`（检查候选伪装目标）、`install`、`add-device`、`show` 四个命令。系统更新和自动安全更新不由脚本处理，由使用者自行决定。
- 原第二至第七部分顺延为第三至第八部分，文中章节引用同步更新。
- 修订记录从文档开头移到本附录；文档开头新增目录。

### v6（2026-12）

- **安装 Xray 时指定版本 `v26.7.28`，不再装最新版。** Xray v26.11.9 与 mihomo（Clash Verge Rev 内核）存在兼容问题，所有参数正确也会连不上。服务端日志的表现是只有 `forwarded SNI` 和 `hs.c.isHandshakeComplete.Load(): false`。详见第一部分第 1 步、第六部分。
- 第一部分第 1 步新增：安装脚本指定版本失败时，手动下载替换程序。
- 第四部分快照、第五部分升级 Xray：强调"验证可用后打快照、不主动升级服务端"，新开机器优先从快照恢复。
- 第六部分新增：日志只有 `forwarded SNI` 时的判断方法、伪装目标是否失效的检查方法、Xray 版本兼容问题的处理。
- **新增"第八部分：在机场订阅中加入自建节点（按网站分流）"**：用 Clash Verge Rev 的"编辑节点 + 编辑规则"把 AWS 节点加进机场订阅，指定网站走 AWS，其余仍走机场；更新订阅后不会丢失。

### v5

- 新增"第七部分：常见代理协议简介"：Shadowsocks、VMess、Trojan、VLESS + Reality、Hysteria2 / TUIC 的原理与对比，Trojan 与 Reality 的取舍，以及选择客户端时看哪些协议。
- 其余部分与 v4 相同。

### v4

- 新增"第零部分：购买与准备"：Lightsail 选型、流量计费、静态 IP、**搭建前检测 IP 是否被墙**、Lightsail 防火墙。
- 登录方式改为 Ubuntu 默认用户 + 密钥，新增 swap。
- 伪装目标章节补充：如何筛选扫描结果、通配符与裸域名、用 `dig` / `ipinfo` / 无 SNI 证书判断目标真实位置、找不到时的退路。
- **修复新版 Xray 与 mihomo 的兼容问题**：服务端加 `minClientVer`，客户端加 `support-x25519mlkem768`（不加会报 `REALITY authentication failed`）。
- 收尾方式改为：SSH 只对 **Lightsail 浏览器 SSH** 开放（AWS 没有 VNC 控制台）。
- 新增"第六部分：故障排查"。
