# Clash 规则仓库整理方案

> 整理日期：2026-12-16
> 状态：方案稿；仓库与模板已建好（见 3.1），规则迁移尚未实施
> 2026-12-17 更新：规则不另建 `clash-rules` 仓库，放在 `fanww2026/ProxyClash` 的 `clash/` 目录。下文链接已按此修改。
> 适用：mihomo（Clash Meta）内核；桌面端和 iOS 端都使用 Clash 系客户端

---

## 1. 背景与目标

现状：

- 当前配置是单个 yaml 文件，所有分流规则内联在 `rules:` 中，共 **641 条**：
  - DOMAIN-SUFFIX 540 条
  - DOMAIN-KEYWORD 46 条
  - IP-CIDR / IP-CIDR6 35 条
  - DOMAIN 16 条
  - 其他（AND / GEOSITE / GEOIP / MATCH）4 条
- 规则多、重复、难维护。
- 想新增券商、银行的分流规则，参考项目：[forecho/broker-rules](https://github.com/forecho/broker-rules)。

目标：

1. 把规则从主配置中拆出去，用 `rule-providers` 加载。
2. 建一个自己的 Git 仓库，按自己的方式组织规则。
3. 引入券商、银行规则，并且之后能方便地同步上游更新。
4. 尽量减少需要自己维护的规则数量。

---

## 2. 讨论过程与决策

### 2.1 规则写进 yaml，还是用 rule-providers？

| 方式 | 优点 | 缺点 |
|---|---|---|
| 复制进主 yaml | 不依赖网络，启动时不用下载 | 上游变化要手动同步，文件越来越长 |
| rule-providers | 规则独立维护、自动更新，主配置简洁 | 首次需要下载；下载失败时规则为空 |

**决策：用 rule-providers。**

### 2.2 要不要 fork forecho/broker-rules？

调研了它的构建工具（详见附录 B），发现几处不适合拿来放个人规则：

1. **规则集是写死的**：`Build/index.ts` 只处理 `Source/broker` 和 `Source/bank` 两个目录，只输出 Broker、Topstep、Bank 三个规则集。要加自己的规则集就得改上游文件，以后同步时会冲突。
2. **只支持 4 种规则类型**：`DOMAIN-SUFFIX`、`DOMAIN`、`IP-CIDR`、`IP-CIDR6`。`DOMAIN-KEYWORD` 会被跳过，而现有配置里有 46 条关键词规则。
3. **生成的文件带日期**：文件头有 `# UPDATED: 日期`。fork 如果自己构建一次，即使规则内容没变，日期也会不同，之后和上游同步时 `rule/` 目录必然冲突。
4. **多平台输出用不上**：它的主要价值是一份源文件生成 Surge、Loon、QX 等 6 个平台的格式，而我只用 Clash。

**决策：不 fork，自建仓库。**

### 2.3 上游规则怎么同步？

**决策：把上游生成好的 Clash yaml 原样复制到自己仓库的 `vendor/` 目录，更新时直接覆盖。**

为了保证“直接覆盖”一直安全，有一条规则必须遵守：

> **`vendor/` 里的文件永远不手动修改。** 想调整上游规则（比如某个券商改走代理），写到自己的 `override.yaml` 里，在 rules 中排到上游规则前面去覆盖。

更新不需要 CI，一个脚本就够了（见 3.7）。

### 2.4 仓库公开还是私有？

| | 公开 | 私有 |
|---|---|---|
| 拉取方式 | 直接用 raw 或 jsDelivr 链接 | 需要 GitHub token，并在 provider 中配置 `header` |
| CDN 加速 | 可以用 jsDelivr，国内访问更稳 | 不能用 jsDelivr |
| 维护成本 | 无 | token 会过期；过期后规则静默停止更新 |
| 隐私 | 别人能看到你分流了哪些网站 | 不公开 |

**决策：公开。** 规则文件里没有密钥。按 2.5 的思路整理后，自己维护的规则只剩少量个人差异，公开的影响很小。

**不能进仓库的内容**：节点信息（server、uuid、public-key、short-id）、自建服务的私有域名、家庭或公司的内网地址。这些放在本地配置里。

私有仓库的拉取方式保留在附录 A，以后需要时参考。

### 2.5 参考社区主流做法

主流思路：**自己尽量不维护大列表，引用社区每天自动更新的分类规则集，自己只写个人差异。**

现有的 641 条规则，大部分来自早年 ACL4SSR、lhie1 时期的手工列表。Twitter、Dropbox、Twitch、Telegram、Google 这些大块，现在社区都有现成的分类规则集。

**决策：社区规则打底 + 券商银行规则 vendor 复制 + 自己只维护个人差异（目标几十条）。**

---

## 3. 最终方案

### 3.1 仓库结构

规则放在 `ProxyClash` 仓库的 `clash/` 目录下（与服务端的 `server/` 并列）：

```
ProxyClash/
├── server/                    # 服务端搭建（GUIDE.md、setup-xray-reality.sh）
├── local/                     # 私密文件，已被 .gitignore 忽略（节点信息、生成的配置）
└── clash/
    ├── PLAN.md                # 本文档
    ├── legacy/aws.yaml        # 迁移前的原配置；第 4 节的行号都指这个文件，迁移完删除
    ├── rules/                 # 自己维护，手写 Clash classical yaml
    │   ├── override.yaml      # 对上游/社区规则的例外，优先级最高
    │   ├── reject.yaml        # 个人补充的拦截规则（含 DOMAIN-KEYWORD）
    │   ├── proxy.yaml         # 社区规则未覆盖、需要走代理的
    │   └── direct.yaml        # 社区规则未覆盖、需要直连的
    ├── vendor/
    │   └── forecho/           # 上游原样复制，只覆盖，不修改
    │       ├── Broker.yaml
    │       ├── Bank.yaml
    │       └── SOURCE.md      # 记录来源地址和上次同步日期
    ├── scripts/
    │   ├── update-vendor.sh   # 拉取上游最新规则
    │   └── render-config.sh   # 模板 + local/ 中的节点信息 → local/config-<设备>.yaml
    └── config.template.yaml   # 主配置模板，不含任何节点信息
```

**节点信息怎么进配置**：模板的 `proxies:` 中有一段 `# >>> NODES` … `# <<< NODES` 标记，里面是占位节点。把 VPS 上 `setup-xray-reality.sh show` 的输出保存为 `local/xray-client-info.txt`，运行 `bash clash/scripts/render-config.sh`，脚本会把标记段替换成各设备的真实节点，输出 `local/config-<设备>.yaml`。迁移到 rule-providers 写法时保留这对标记即可。

### 3.2 规则来源分工

| 类别 | 来源 | 格式 | 说明 |
|---|---|---|---|
| 局域网、私有地址 | MetaCubeX `geosite/private` | mrs | 社区维护 |
| AI 服务 | MetaCubeX `geosite/category-ai-!cn` | mrs | 替代现有的 openai、claude 等手写规则 |
| Google | MetaCubeX `geosite/google` | mrs | 替代 google、youtube 等关键词规则 |
| Telegram | MetaCubeX `geoip/telegram` | mrs | 替代手写的 Telegram IP 段 |
| 国内域名、IP | MetaCubeX `geosite/cn`、`geoip/cn` | mrs | 替代大部分国内 DIRECT 列表 |
| 券商 | forecho `Broker.yaml` | yaml（classical） | vendor 复制 |
| 银行 | forecho `Bank.yaml` | yaml（classical） | vendor 复制 |
| 个人差异 | 自己仓库 `rules/*.yaml` | yaml（classical） | 自己维护 |

> 注意：MetaCubeX 的具体文件名以 [meta 分支](https://github.com/MetaCubeX/meta-rules-dat/tree/meta) 中实际存在的为准。

可选的其他社区来源（用来补充冷门服务）：

- [Loyalsoldier/clash-rules](https://github.com/Loyalsoldier/clash-rules)：老牌项目，每天自动构建，有 gfw、tld-not-cn、cncidr 等。
- [blackmatrix7/ios_rule_script](https://github.com/blackmatrix7/ios_rule_script)：按单个服务拆得很细，适合补冷门 App。
- [SukkaW/Surge](https://github.com/SukkaW/Surge)：广告拦截和 CDN 分类做得很好。

### 3.3 规则文件格式

**自己维护的文件**用 classical yaml，支持所有规则类型，包括 `DOMAIN-KEYWORD`：

```yaml
# rules/proxy.yaml
payload:
  - DOMAIN-SUFFIX,example.com
  - DOMAIN-KEYWORD,somekeyword
  - IP-CIDR,1.2.3.0/24,no-resolve
```

注意：规则文件里**不写策略**（不要写 `,Proxy` 或 `,DIRECT`），策略在主配置的 `rules:` 中由 `RULE-SET,名称,策略` 指定。

**mrs 格式**：mihomo 专用的二进制格式，匹配快、占内存少，在手机上差别明显。限制是只能放纯域名（`behavior: domain`）或纯 IP（`behavior: ipcidr`），**不支持 `DOMAIN-KEYWORD`**。社区规则用 mrs，自己的规则用 classical yaml。

### 3.4 主配置模板（config.template.yaml）

```yaml
ipv6: false
allow-lan: false
mode: rule
log-level: silent
unified-delay: true
external-controller: 127.0.0.1:9000
secret: ""

# DNS 部分沿用现有配置，此处省略
# 建议：把 nameserver-policy、fake-ip-filter 中的 geosite: 写法改成 rule-set:（见第 6.3 节）

proxies:
  # 节点信息只放在本地，不进仓库
  - name: "Tokyo-VLESS"
    type: vless
    server: <填写>
    # ...

proxy-groups:
  - name: Proxy
    type: select
    proxies: [Tokyo-VLESS]
  - name: AI
    type: select
    proxies: [Proxy, DIRECT]
  - name: Broker
    type: select
    proxies: [DIRECT, Proxy]
  - name: Bank
    type: select
    proxies: [DIRECT, Proxy]

# 锚点：mihomo 会忽略不认识的顶层字段
# 省略 path 时，mihomo 会用 URL 的 MD5 作为本地文件名
p:
  domain: &domain {type: http, interval: 86400, behavior: domain,    format: mrs,  proxy: Proxy}
  ip:     &ip     {type: http, interval: 86400, behavior: ipcidr,    format: mrs,  proxy: Proxy}
  class:  &class  {type: http, interval: 86400, behavior: classical, format: yaml, proxy: Proxy}

rule-providers:
  # —— 社区规则（MetaCubeX meta 分支）——
  private:     {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/private.mrs"}
  ai:          {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.mrs"}
  google:      {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/google.mrs"}
  telegram_ip: {<<: *ip,     url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/telegram.mrs"}
  cn:          {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/cn.mrs"}
  cn_ip:       {<<: *ip,     url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.mrs"}

  # —— 券商、银行（vendor 复制自 forecho）——
  Broker:      {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/vendor/forecho/Broker.yaml"}
  Bank:        {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/vendor/forecho/Bank.yaml"}

  # —— 自己的规则 ——
  my_override: {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/override.yaml"}
  my_reject:   {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/reject.yaml"}
  my_proxy:    {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/proxy.yaml"}
  my_direct:   {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/direct.yaml"}

rules:
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT   # 拒绝 QUIC，让浏览器回落到 TCP
  - RULE-SET,private,DIRECT
  - RULE-SET,my_reject,REJECT
  - RULE-SET,my_override,Proxy                   # 个人例外，优先级最高
  - RULE-SET,my_direct,DIRECT
  - RULE-SET,my_proxy,Proxy
  - RULE-SET,Broker,Broker
  - RULE-SET,Bank,Bank
  - RULE-SET,ai,AI
  - RULE-SET,google,Proxy
  - RULE-SET,telegram_ip,Proxy,no-resolve
  - RULE-SET,cn,DIRECT
  - RULE-SET,cn_ip,DIRECT
  - MATCH,Proxy
```

> 如果 override 中既有要直连的，也有要代理的，可以拆成 `override-direct.yaml` 和 `override-proxy.yaml` 两个文件。

### 3.5 规则顺序原则

规则从上往下匹配，**第一条命中就生效**。排序遵循：

1. 拒绝类（QUIC、广告）放最前。
2. 局域网、私有地址直连。
3. **个人例外（override）** 放在所有社区或上游规则之前，才能覆盖它们。
4. 具体服务（券商、银行、AI、Google、Telegram）放在宽泛规则之前。
5. 宽泛规则（`cn`、`cn_ip`）靠后。
6. `MATCH` 兜底放最后。

现有配置里有 `DOMAIN-KEYWORD,amazon`、`DOMAIN-SUFFIX,cn,DIRECT` 这类宽泛规则。如果放在券商规则前面，会把券商域名提前拦走。

### 3.6 策略组设计

- 按服务拆分 select 组（Proxy、AI、Broker、Bank 等），每组可以单独切换。
- **券商、银行要特别注意风控**：
  - 很多券商和银行会检查登录 IP，可能把机房 IP（比如 AWS 东京）标为高风险。IP 来回切换也可能触发二次验证甚至冻结账户。
  - 国内银行基本都应直连。
  - 境外券商按每家实际能不能用来选择直连或代理，选定后尽量固定，不要频繁切换。

### 3.7 上游同步脚本

```bash
#!/usr/bin/env bash
# clash/scripts/update-vendor.sh（在仓库根目录运行）
set -euo pipefail

base=https://raw.githubusercontent.com/forecho/broker-rules/main/rule/Clash
dest=clash/vendor/forecho

for f in Broker Bank; do
  curl -fsSL "$base/$f.yaml" -o "$dest/$f.yaml"
done

echo "同步日期：$(date +%F)" > "$dest/SOURCE.md"
echo "来源：https://github.com/forecho/broker-rules/tree/main/rule/Clash" >> "$dest/SOURCE.md"

git diff --stat "$dest"
```

流程：运行脚本，看一下 diff，确认后 commit 并 push。

---

## 4. 现有配置迁移清单

迁移时需要处理的问题（基于当前 641 条规则的检查结果；行号指 `clash/legacy/aws.yaml`）：

### 4.1 冲突（必须处理）

| 规则 | 位置 | 问题 |
|---|---|---|
| `DOMAIN-SUFFIX,licdn.com` | 第 213 行 Proxy，第 595 行 DIRECT | 先匹配的 Proxy 生效，第 595 行永远不会命中，需要确认真实意图 |

### 4.2 重复（迁移时去掉）

| 规则 | 出现位置（行号） |
|---|---|
| `DOMAIN-SUFFIX,entrust.net` | 101、288 |
| `DOMAIN-KEYWORD,blogspot` | 141、204 |
| `DOMAIN-KEYWORD,gmail` | 142、147 |
| `DOMAIN-SUFFIX,periscope.tv` | 155、390 |
| `DOMAIN-SUFFIX,tweetdeck.com` | 159、443 |
| `DOMAIN-SUFFIX,vine.co` | 176、477 |
| `DOMAIN-SUFFIX,db.tt` | 186、272 |
| `DOMAIN-SUFFIX,jtvnw.net` | 343、446 |
| `DOMAIN-SUFFIX,tmblr.co` | 436、440 |
| `DOMAIN-SUFFIX,mzstatic.com` | 531、535 |

### 4.3 其他

- `DOMAIN-SUFFIX,smartdnsProxy.com`（第 408 行）：域名里有大写字母，可能是之前批量把 `PROXY` 替换成 `Proxy` 时误改的，建议改回小写 `smartdnsproxy.com`。
- 苹果相关规则（第 99–115 行走 Proxy，第 530–540 行走 DIRECT）是有意的“先例外、后整体”写法，迁移时要保持这个顺序，放进 `override` 或单独的 apple 规则集。

### 4.4 迁移思路

1. 逐条对照社区规则（geosite、geoip 分类），**已经被覆盖的删掉**。比如 Twitter、Dropbox、Twitch、Telegram、Google、YouTube、国内常见网站。
2. 社区规则没覆盖、或者你的分流意图和社区不同的，**保留到 `rules/` 下对应文件**。
3. 关键词类规则（广告拦截的 DOMAIN-KEYWORD）放进 `rules/reject.yaml`。
4. 迁移后，先在桌面端测试一段时间，确认常用网站和 App 分流正确，再同步到手机。

---

## 5. 注意事项

- **节点信息不进仓库**：仓库只放 `config.template.yaml`，节点用占位符；真实节点只放在 `local/`，由 `render-config.sh` 合成。
- **下载规则要走代理**：rule-provider 都加上 `proxy: Proxy`。国内直连 `raw.githubusercontent.com` 经常失败。
- **jsDelivr 有缓存延迟**：分支链接（`@main`）可能有最多约 12 小时的缓存。push 后想立刻生效，可以访问 `https://purge.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/<文件路径>` 手动刷新缓存，或者临时改用 raw 链接。
- **首次启动的坑**：provider 下载失败时，会用 `path` 中的缓存文件；第一次启动如果下载不下来，这组规则就是空的。可以在面板中查看各 provider 的状态和更新时间。
- **许可证**：forecho/broker-rules 是 AGPL-3.0。公开仓库中保留 vendor 文件原有的头部注释（作者、仓库地址），并在 `SOURCE.md` 中注明来源。

---

## 6. 性能注意事项

**结论：几百到几千条规则本身不会带来可感知的性能问题。真正影响性能的是 DNS 解析，以及手机上的内存占用。**

### 6.1 规则数量本身影响很小

- **每个连接只匹配一次**：连接建立时从上往下找第一条命中的规则，之后这个连接的所有数据都走选定的出口。匹配开销按连接算，不按流量算。
- **单条匹配非常快**：域名后缀、关键词这类比较都是字符串操作，几百条全部走一遍也就是微秒级。
- **规则集比逐条写更快**：
  - 内联规则和 `classical` 规则集是逐条比较的。
  - `behavior: domain` 的规则集在内部用前缀树（trie）组织，查找时间基本只和域名长度有关，和规则数量无关。所以 `geosite/cn` 这种几万条的列表也能很快查完。
  - 因此**大列表用 `domain` / `ipcidr` 加 mrs 格式**，只有个人维护的少量混合规则用 `classical`。

### 6.2 真正的开销：IP 类规则触发 DNS 解析

当前使用 fake-ip 模式，连接进来时 mihomo 只有域名。规则匹配时：

| 规则类型 | 是否需要 DNS |
|---|---|
| DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、domain 规则集 | 不需要，直接比较字符串 |
| IP-CIDR、GEOIP、ipcidr 规则集（未加 `no-resolve`） | **需要**：匹配到这一条时，先做 DNS 解析，拿到 IP 再比较 |
| 同上，但加了 `no-resolve` | 不需要；只匹配直接用 IP 发起的连接，域名连接跳过这一条 |

DNS 解析要等网络响应，是几十毫秒级的开销，比规则匹配慢几个数量级。所以要注意：

1. **域名规则放前面，IP 规则放后面**。这样大部分连接在域名阶段就命中，不用走到需要 DNS 的规则。
2. **只需要匹配直连 IP 的连接时，加 `no-resolve`**。比如 Telegram 的 IP 段，Telegram 客户端本来就是直接连 IP 的。
3. **末尾的 `cn_ip`（或 `GEOIP,CN`）故意不加 `no-resolve`**：前面都没命中的域名在这里解析一次，看 IP 是否在国内，用来兜住 geosite 没收录的国内网站。代价是这部分域名的首次连接会多一次 DNS 查询，可以接受。

### 6.3 手机端：关注内存

iOS 对 VPN 扩展的内存限制比较紧，超过上限扩展会被系统直接杀掉，表现为连接突然断开。

- **规则集用 mrs 格式**：二进制、加载快、内存占用小。
- **尽量不用 `GEOSITE` 和 `geosite:xxx` 写法**：这会把整个 `geosite.dat` 数据库加载进内存，比单独几个 mrs 规则集大得多。

当前配置中依赖 geosite 数据库的地方：

| 位置 | 当前写法 | 建议改成 |
|---|---|---|
| `dns.nameserver-policy` | `"geosite:cn,private"` | `"rule-set:cn,private"` |
| `dns.fake-ip-filter` | `"geosite:private"` | `"rule-set:private"` |
| `rules` | `GEOSITE,cn,DIRECT` | `RULE-SET,cn,DIRECT`（模板中已改） |

全部改完后，整个配置就不再依赖 geosite.dat。

> 改之前请确认手机客户端的 mihomo 内核版本支持 `nameserver-policy` 和 `fake-ip-filter` 中的 `rule-set:` 写法。如果不支持，保留 geosite 写法也能用，只是内存占用会高一些。

### 6.4 汇总

| 因素 | 影响 | 建议 |
|---|---|---|
| 规则条数（几百到几千） | 可忽略 | 不用担心 |
| 大列表用内联或 classical | 小 | 大列表改用 domain/ipcidr 规则集 |
| IP 规则触发 DNS 解析 | **明显** | 域名规则在前、IP 规则在后；能加 `no-resolve` 就加 |
| geosite.dat 整库加载 | 手机上**明显** | 改用 mrs 规则集；DNS 配置中改用 `rule-set:` |

---

## 7. 实施步骤

- [x] 仓库按 3.1 建好目录（放在 `ProxyClash/clash/`，不另建仓库）
- [ ] 写好 `scripts/update-vendor.sh`，运行一次，拉取 Broker、Bank
- [ ] 按第 4 节整理现有规则，拆分到 `rules/` 下各文件
- [x] 写 `config.template.yaml`（暂为原配置去掉节点信息）和 `render-config.sh`
- [ ] 迁移后把 `config.template.yaml` 改成 3.4 的 rule-providers 写法（保留 NODES 标记）
- [ ] 核对 MetaCubeX meta 分支中的实际文件名
- [ ] 按 6.3 把 DNS 配置中的 `geosite:` 改成 `rule-set:`（先确认客户端内核版本支持）
- [ ] 桌面端加载新配置测试：查看 provider 状态，检查常用网站、App、券商、银行的分流
- [ ] 手机端同步配置，确认客户端能正常拉取 rule-providers
- [ ] 以后定期运行 `update-vendor.sh` 同步券商、银行规则

---

## 附录 A：私有仓库的拉取方式（备用）

如果以后改为私有仓库：

1. 在 GitHub 的 Settings → Developer settings → Fine-grained tokens 新建 token：
   - Repository access：只选这个规则仓库
   - Permissions：Contents 设为 Read-only，其他都不给
2. rule-provider 用 `header` 字段带上 token（mihomo 支持自定义请求头），通过 GitHub API 拉取原文件：

```yaml
p:
  class: &class
    type: http
    behavior: classical
    format: yaml
    interval: 86400
    proxy: Proxy
    header:
      Authorization:
        - "Bearer github_pat_xxxxxxxx"
      Accept:
        - "application/vnd.github.raw+json"

rule-providers:
  my_proxy:
    <<: *class
    url: "https://api.github.com/repos/fanww2026/ProxyClash/contents/clash/rules/proxy.yaml?ref=main"
```

注意：

- token 过期后，Clash 会继续使用缓存的旧文件，**不会报错**，只是规则不再更新。
- 带 token 的配置文件不要分享，也不要提交到仓库。
- 私有仓库不能用 jsDelivr。

## 附录 B：forecho/broker-rules 构建工具调研记录

- 源文件：`Source/broker/*.conf`、`Source/bank/*.conf`，Surge ruleset 语法，不带策略。
- 构建入口：`Build/index.ts`，硬编码三个规则集：
  - Broker：`Source/broker` 下除 `topstep.conf` 外的所有 `.conf`
  - Topstep：`Source/broker/topstep.conf`
  - Bank：`Source/bank` 下所有 `.conf`
- 解析器：`Build/lib/rule-output.ts`，只支持 `DOMAIN-SUFFIX`、`DOMAIN`、`IP-CIDR`、`IP-CIDR6`，其他类型打印 warn 后跳过。
- 输出：每个规则集 7 个文件，包括 Surge、Loon、Shadowrocket、Clash、Stash、QuantumultX 和根目录 Surge 版。Clash 版位于 `rule/Clash/<名称>.yaml`。
- 文件头包含 `# UPDATED: YYYY-MM-DD`；写文件前会和现有内容比较，日期不同也算变化。
- CI：`.github/workflows/build.yml`，在 `Source/**`、`Build/**` 有变动时触发，构建后自动提交 `rule/`。

## 附录 C：参考链接

- forecho/broker-rules：https://github.com/forecho/broker-rules
- mihomo rule-providers 文档：https://wiki.metacubex.one/config/rule-providers/
- MetaCubeX/meta-rules-dat：https://github.com/MetaCubeX/meta-rules-dat
- Loyalsoldier/clash-rules：https://github.com/Loyalsoldier/clash-rules
- blackmatrix7/ios_rule_script：https://github.com/blackmatrix7/ios_rule_script
- SukkaW/Surge：https://github.com/SukkaW/Surge
