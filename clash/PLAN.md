# Clash 规则仓库整理方案

> 整理日期：2026-12-16
> 状态：规则迁移已完成（2026-12-18，结果见 4.5），待桌面端、手机端实测（第 7 节）
> 2026-12-17 更新：规则不另建 `clash-rules` 仓库，放在 `fanww2026/ProxyClash` 的 `clash/` 目录。下文链接已按此修改。
> 2026-12-18 更新：建立 `main` 分支；641 条内联规则迁移为 rule-providers，自己维护的只剩 63 条；`config.template.yaml` 已改成 3.4 的写法。和最初方案不同的地方：券商、银行规则排到个人直连/代理之前（见 3.5）；只有一个节点，不再按服务分策略组，券商走代理、银行直连（见 3.6）；增加 `geolocation-!cn`，境外网站按域名直接走代理（见 3.2、6.2）。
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
    ├── legacy/aws.yaml        # 迁移前的原配置；第 4 节的行号都指这个文件，新配置实测通过后删除
    ├── rules/                 # 自己维护，手写 Clash classical yaml
    │   ├── override.yaml      # 对上游/社区规则的例外，优先级最高
    │   ├── reject.yaml        # 个人补充的拦截规则（含 DOMAIN-KEYWORD）
    │   ├── proxy.yaml         # 社区规则未覆盖、需要走代理的
    │   └── direct.yaml        # 社区规则未覆盖、需要直连的
    ├── vendor/
    │   └── forecho/           # 上游原样复制，只覆盖，不修改
    │       ├── Broker.yaml
    │       ├── Bank.yaml
    │       └── SOURCE.md      # 记录来源地址、上次同步日期、上游版本
    ├── scripts/
    │   ├── update-vendor.sh   # 拉取上游最新规则
    │   └── render-config.sh   # 模板 + local/ 中的节点信息 → local/config-<设备>.yaml
    └── config.template.yaml   # 主配置模板（rule-providers 写法），不含任何节点信息
```

**节点信息怎么进配置**：模板的 `proxies:` 中有一段 `# >>> NODES` … `# <<< NODES` 标记，里面是占位节点。把 VPS 上 `setup-xray-reality.sh show` 的输出保存为 `local/xray-client-info.txt`，运行 `bash clash/scripts/render-config.sh`，脚本会把标记段替换成各设备的真实节点，输出 `local/config-<设备>.yaml`。迁移到 rule-providers 写法时保留这对标记即可。

### 3.2 规则来源分工

| 类别 | 来源 | 格式 | 说明 |
|---|---|---|---|
| 局域网域名 | MetaCubeX `geosite/private` | mrs | 社区维护 |
| 局域网、私有 IP | MetaCubeX `geoip/private` | mrs | 替代原配置的 10 条私有地址 IP-CIDR |
| AI 服务 | MetaCubeX `geosite/category-ai-!cn` | mrs | 替代现有的 openai、claude 等手写规则；排在 cn 前（kimi.ai、qwen.ai 等国际版也在 geosite/cn 里） |
| Google | MetaCubeX `geosite/google` | mrs | 替代 google、youtube 等关键词规则 |
| Telegram | MetaCubeX `geoip/telegram` | mrs | 替代手写的 Telegram IP 段 |
| 国内域名、IP | MetaCubeX `geosite/cn`、`geoip/cn` | mrs | 替代大部分国内 DIRECT 列表 |
| 境外网站 | MetaCubeX `geosite/geolocation-!cn` | mrs | x.com、YouTube、GitHub、Reddit 等；排在 cn 后、cn_ip 前 |
| 券商 | forecho `Broker.yaml` | yaml（classical） | vendor 复制，走代理 |
| 银行 | forecho `Bank.yaml` | yaml（classical） | vendor 复制，直连 |
| 个人差异 | 自己仓库 `rules/*.yaml` | yaml（classical） | 自己维护 |

> 注意：MetaCubeX 的具体文件名以 [meta 分支](https://github.com/MetaCubeX/meta-rules-dat/tree/meta) 中实际存在的为准。
> 2026-12-18 已核对：上表 8 个 `.mrs` 文件都存在。每个文件旁边还有同名的 `.list`（纯文本），想查某个域名在不在规则集里，看 `.list` 最方便。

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

以仓库中的 [`config.template.yaml`](config.template.yaml) 为准。DNS 部分沿用原配置，只把 `geosite:` 改成 `rule-set:`（见 6.3）；`proxies:` 是 NODES 占位段。策略组、规则集和规则如下：

```yaml
# 只有一个节点，规则里直接写 Proxy 或 DIRECT，不再按服务分组
# 保留这一个 Proxy 组：rules、DNS 的 #Proxy、规则集下载都引用它；以后加节点只改这里
proxy-groups:
  - name: Proxy
    type: select
    url: https://connectivitycheck.gstatic.com/generate_204
    expected-status: "204"
    proxies:
      - Tokyo-VLESS

# 锚点：mihomo 会忽略不认识的顶层字段
# 省略 path 时，mihomo 用 URL 的 MD5 作为本地缓存文件名
# 规则文件都通过 Proxy 下载：国内直连 GitHub、jsDelivr 不稳定
p:
  domain: &domain {type: http, interval: 86400, behavior: domain,    format: mrs,  proxy: Proxy}
  ip:     &ip     {type: http, interval: 86400, behavior: ipcidr,    format: mrs,  proxy: Proxy}
  class:  &class  {type: http, interval: 86400, behavior: classical, format: yaml, proxy: Proxy}

rule-providers:
  # —— 社区规则（MetaCubeX/meta-rules-dat 的 meta 分支，每天自动更新）——
  private:     {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/private.mrs"}
  private_ip:  {<<: *ip,     url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/private.mrs"}
  ai:          {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.mrs"}
  google:      {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/google.mrs"}
  telegram_ip: {<<: *ip,     url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/telegram.mrs"}
  cn:          {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/cn.mrs"}
  not_cn:      {<<: *domain, url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/geolocation-!cn.mrs"}
  cn_ip:       {<<: *ip,     url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.mrs"}

  # —— 券商、银行（vendor/ 原样复制自 forecho/broker-rules）——
  Broker:      {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/vendor/forecho/Broker.yaml"}
  Bank:        {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/vendor/forecho/Bank.yaml"}

  # —— 自己的规则（clash/rules/）——
  my_reject:   {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/reject.yaml"}
  my_override: {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/override.yaml"}
  my_direct:   {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/direct.yaml"}
  my_proxy:    {<<: *class,  url: "https://cdn.jsdelivr.net/gh/fanww2026/ProxyClash@main/clash/rules/proxy.yaml"}

# 从上往下匹配，第一条命中就生效（顺序原则见 PLAN 3.5）
rules:
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT   # 拒绝 QUIC，让浏览器回落到 TCP
  - RULE-SET,private,DIRECT
  - RULE-SET,private_ip,DIRECT,no-resolve
  - RULE-SET,my_reject,REJECT
  - RULE-SET,my_override,Proxy                   # 个人例外，排在所有上游、社区规则之前
  - RULE-SET,Broker,Proxy                        # 券商走代理
  - RULE-SET,Bank,DIRECT                         # 银行直连
  - RULE-SET,my_direct,DIRECT
  - RULE-SET,my_proxy,Proxy
  - RULE-SET,ai,Proxy                            # 排在 cn 前：kimi.ai、qwen.ai 等国际版也在 geosite/cn 里
  - RULE-SET,google,Proxy
  - RULE-SET,telegram_ip,Proxy,no-resolve
  - RULE-SET,cn,DIRECT
  - RULE-SET,not_cn,Proxy                        # 境外网站（x.com、YouTube、GitHub 等）按域名直接走代理，省一次 DNS
  - RULE-SET,cn_ip,DIRECT                        # 故意不加 no-resolve：兜住 geosite 没收录的国内网站
  - MATCH,Proxy
```

> 如果 override 中既有要直连的，也有要代理的，可以拆成 `override-direct.yaml` 和 `override-proxy.yaml` 两个文件。

### 3.5 规则顺序原则

规则从上往下匹配，**第一条命中就生效**。排序遵循：

1. 拒绝类（QUIC、广告）放最前。
2. 局域网、私有地址直连。
3. **个人例外（override）** 放在所有社区或上游规则之前，才能覆盖它们。
4. 具体服务（券商、银行、AI、Google、Telegram）放在宽泛规则之前。券商、银行还排在个人的 `my_direct`、`my_proxy` 前面：这两个文件里是 `apple.com`、`microsoft.com` 这类整域名规则，放在前面可能把券商、银行用到的域名提前分走；券商、银行规则要调整，统一用 override。
5. 宽泛规则（`cn`、`not_cn`、`cn_ip`）靠后。`not_cn`（geolocation-!cn）排在 `cn` 后面：两个列表都有的域名（如 sony.com）先按国内直连，和迁移前一致。
6. `MATCH` 兜底放最后。

现有配置里有 `DOMAIN-KEYWORD,amazon`、`DOMAIN-SUFFIX,cn,DIRECT` 这类宽泛规则。如果放在券商规则前面，会把券商域名提前拦走。

### 3.6 策略组设计

- **只有一个节点，不按服务分组**（2026-12-18 定）：只保留一个 `Proxy` 组，规则里直接写 `Proxy` 或 `DIRECT`。保留这个组是因为 rules、DNS 的 `#Proxy`、规则集下载都引用它，以后加节点只改这里；节点名由 `render-config.sh` 自动替换。
  - 以后有了多个节点、想让某类服务单独选节点时，再加 select 组（比如 `AI: [Proxy, 节点B]`），把对应规则的策略改成组名。
- **券商走代理，银行直连**（2026-12-18 定）：`RULE-SET,Broker,Proxy`、`RULE-SET,Bank,DIRECT`。
  - 券商：雪盈（snowball）、华盛通（hstong）、尊嘉（zr66）、各家的 `.cn` 域名、Broker 里的国内 IP 段，迁移前是直连的，现在也走代理。
  - 银行：HSBC HK、ZA Bank、Wise 等迁移前落到 `MATCH,Proxy` 走代理，现在改为直连，第一次登录可能要求重新验证。
  - 上游 `Bank.yaml` 里有 Google Firebase 的 `crashlytics.com`、`app-measurement.com`，银行直连后所有 App 的崩溃上报、统计都会直连 Google 而失败，所以在 `override.yaml` 里改回走代理。`appsflyersdk.com`、`api.mixpanel.com`、`online-metrix.net` 等统计、风控域名国内可以直连，随银行直连。
- **券商、银行要特别注意风控**：
  - 很多券商和银行会检查登录 IP，可能把机房 IP（比如 AWS 东京）标为高风险。IP 来回切换也可能触发二次验证甚至冻结账户。
  - 国内银行基本都应直连。
  - 境外券商按每家实际能不能用来选择直连或代理，选定后尽量固定，不要频繁切换。

### 3.7 上游同步脚本

脚本：[`scripts/update-vendor.sh`](scripts/update-vendor.sh)。

```bash
bash clash/scripts/update-vendor.sh
```

- 先把 Broker、Bank 都下载到临时目录，检查有 `payload:` 且规则数不为 0，全部通过才覆盖。下载失败不会把现有文件清空。
- 上游没有变化时什么都不改（`SOURCE.md` 的日期也不动），避免无意义的提交。
- 有变化时重写 `vendor/forecho/SOURCE.md`：来源、同步日期、上游文件头里的 `UPDATED` 日期和规则数。

流程：运行脚本，看一下 `git diff`，确认后 commit 并 push。push 后 jsDelivr 有缓存，见第 5 节。

---

## 4. 现有配置迁移清单

迁移时需要处理的问题（基于当前 641 条规则的检查结果；行号指 `clash/legacy/aws.yaml`）。4.1–4.3 都已在迁移中处理，结果见 4.5。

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

### 4.5 迁移结果（2026-12-18）

**方法**：写了一个离线模拟脚本，把原配置的 641 条规则和新配置（社区规则用 MetaCubeX 的 `.list` 文本版、vendor、`rules/`）都按“从上往下、第一条命中”跑一遍，测试约 3500 个域名和 IP（原配置和 vendor 里出现的所有域名、它们的 `www.` 和任意子域，以及 geosite 中含各关键词的域名）。逐条尝试删除个人规则，**删掉后所有测试域名的出口都不变，才删**。最后用 mihomo v1.19.35 实际加载渲染后的配置（`mihomo -t` 通过，14 个 provider 全部加载），抽查 40 多个域名和 IP 的命中规则，都符合预期。

**数量**：

| 文件 | 条数 | 内容 |
|---|---|---|
| `rules/reject.yaml` | 22 | 原第 77–98 行，原样保留 |
| `rules/override.yaml` | 11 | Apple 子域例外（ocsp、App Store、Siri、地图、iCloud 专用代理等）；上游 Bank 中的 Google Firebase 两个域名（见 3.6） |
| `rules/direct.yaml` | 22 | Apple、Microsoft 整体直连，Akamai、Steam 下载等 geosite/cn 没收录的 |
| `rules/proxy.yaml` | 8 | geosite/cn 收录、但原配置走代理的：LinkedIn `.cn`、`gfx.ms`/`sfx.ms`（geosite/cn 收录了整个 `.ms` 顶级域）、bjango、sony、dytt8 |
| 合计 | **63** | 原 641 条 |

**删掉的规则为什么不影响分流**：

- 大部分代理规则（Twitter、Dropbox、Twitch、Instagram 和 200 多个零散网站）不在 geosite/cn 里，删掉后由 `not_cn`（geolocation-!cn）或 `MATCH,Proxy` 走代理，结果一样。
- 大部分直连规则（国内网站）已经在 geosite/cn 里。
- Google、YouTube、Gmail 等由 `google` 规则集接管，Telegram IP 由 `telegram_ip` 接管，私有地址由 `private`、`private_ip` 接管。
- Twitter、Twitch 的 IP 段都不在 geoip/cn 里，删掉后同样走 `MATCH,Proxy`。

**4.1–4.3 的处理**：

- `licdn.com` 冲突：按实际生效的结果（第 213 行，走代理）处理。第 595 行的 DIRECT 本来就不会命中，删除；`licdn.com` 不在 geosite/cn，靠 `MATCH,Proxy` 走代理，不需要单独写。
- 4.2 的重复项全部合并（实际上它们都被社区规则覆盖，一条也没有留下）。
- `smartdnsProxy.com`：不在任何列表中，落到 `MATCH,Proxy`，和原来一样，删除。
- 苹果规则：例外放进 `override.yaml`，整体直连放进 `direct.yaml`，顺序由 `my_override` 排在 `my_direct` 前面来保证。
- `DOMAIN-SUFFIX,cn,DIRECT` 删除：geosite/cn 里本来就有 `+.cn`，而且放在券商规则后面，不会再把 `futu.cn` 这类券商域名提前分走（3.5 提到的问题）。

**有意改变的分流**（模拟中出现差异、确认后接受的）：

1. **删掉了所有代理、直连类的 DOMAIN-KEYWORD**（google、youtube、gmail、facebook、github、amazon、baidu、officecdn 等 26 条）。这些服务都已经被规则集或 `MATCH,Proxy` 覆盖，关键词剩下的作用只有误伤：
   - 原来误走代理、现在按 geosite/cn 直连：`suningmail.com`、`qingmail.com`（含 gmail）、`kkgithub.com`、`hellogithub.com`、`githubim.com`、`githubshare.com`（含 github）、`rcolab.com`（含 colab）、`youtube-dubbing.com`、`tb-whatsapp.com`、`facebook.wang`、`facebookol.com`、`facebooksx.com`、`images-amazon.com`、`aftersale-amazon.com`、`awsamazonlab.com`、`awsonamazon.com`、`amazonlumberyard.wang`。
   - 原来直连、现在走代理：`baidu.jp`、`2019baidu.xyz`、`officecdn.com`（Office 真正的下载域名 `officecdn.microsoft.com` 和 `*.akamaized.net` 仍然直连）。
   - 拦截类关键词（reject.yaml）全部保留。
2. **券商规则全部走代理、银行规则全部直连**（见 3.6）。上游把 `appsflyersdk.com`、`api.mixpanel.com`、`tradingview.com` 等通用的统计、行情域名也放在这两个文件里，它们随之走代理或直连。

> 模拟只覆盖“按域名匹配”这一层。原配置和新配置末尾都有按 IP 判断国内（`GEOIP,CN` / `cn_ip`），这一层两边一样，没有模拟。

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
4. **`cn_ip` 前面加 `not_cn`（geolocation-!cn）**：常见境外网站（x.com、YouTube、GitHub 等）在域名阶段就命中走代理，不用为了 `cn_ip` 先解析一次。只有两个列表都没收录的域名才会走到 `cn_ip`。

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

全部改完后，整个配置就不再依赖 geosite.dat。（2026-12-18：模板中三处都已改完。）

> mihomo v1.19.35 已验证支持 `nameserver-policy` 和 `fake-ip-filter` 中的 `rule-set:` 写法（`mihomo -t` 通过）。手机客户端的内核如果比较旧、加载配置时报错，把这两处改回 `geosite:` 写法也能用，只是内存占用会高一些（模板注释里有原写法）。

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
- [x] 写好 `scripts/update-vendor.sh`，运行一次，拉取 Broker、Bank（2026-12-18，上游版本 2026-12-14）
- [x] 按第 4 节整理现有规则，拆分到 `rules/` 下各文件（641 → 63 条，见 4.5）
- [x] 写 `config.template.yaml`（暂为原配置去掉节点信息）和 `render-config.sh`
- [x] 迁移后把 `config.template.yaml` 改成 3.4 的 rule-providers 写法（保留 NODES 标记）
- [x] 核对 MetaCubeX meta 分支中的实际文件名
- [x] 按 6.3 把 DNS 配置中的 `geosite:` 改成 `rule-set:`（mihomo v1.19.35 验证通过；旧内核不支持时改回）
- [ ] 桌面端加载新配置测试：查看 provider 状态，检查常用网站、App、券商、银行的分流
  - 重新运行 `bash clash/scripts/render-config.sh` 生成新配置
  - 在面板的“规则集”页确认 14 个 provider 都下载成功、条数不为 0
  - 重点检查：Apple（App Store、iCloud）、Microsoft 更新、券商 App 的登录（走代理）、银行 App 的登录（直连）
- [ ] 手机端同步配置，确认客户端能正常拉取 rule-providers
- [ ] 两端都没有问题后，删除 `legacy/aws.yaml`（4.5 和第 4 节的行号都指向它，删除后以 git 历史为准）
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
