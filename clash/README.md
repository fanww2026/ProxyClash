# Clash 分流规则说明

适用：mihomo（Clash Meta）内核，桌面端 Clash Verge Rev 和 iOS 端的 Clash 系客户端。

本仓库是公开的。规则文件里只放域名和 IP 段。节点信息、自建服务的私有域名、家里或公司的内网地址都不要放进来，它们只放在 `local/`。

## 1. 工作方式

```
config.template.yaml ──render-config.sh──> local/config-<设备>.yaml ──导入──> 客户端
   （不含节点）           （填入 local/xray-client-info.txt 中的节点）

客户端启动后按 rule-providers 下载规则，每天自动更新：
  ├─ MetaCubeX 社区规则（.mrs）  raw.githubusercontent.com
  ├─ vendor/forecho/ 券商、银行   raw.githubusercontent.com（本仓库 main 分支）
  └─ rules/ 自己的规则            raw.githubusercontent.com（本仓库 main 分支）
```

- 规则不写在配置文件里。**改规则只需要 push 到 `main`**，客户端下次更新规则集时就会生效，不用重新生成、重新导入配置。
- 所有规则集每天自动更新一次（`interval: 86400`）：社区规则保持最新；自己改的规则不用逐台设备操作，电脑、手机一天内都会自动拿到。
- 只有改了 `config.template.yaml`（增删规则集、调整顺序、改 DNS）或者节点变了，才需要重新运行 `render-config.sh` 再导入。

## 2. 目录

```
clash/
├── README.md               # 本文档
├── config.template.yaml    # 主配置模板：DNS、Proxy 组、rule-providers、rules 顺序
├── rules/                  # 自己维护的规则（classical yaml）
│   ├── reject.yaml         # 拦截
│   ├── override.yaml       # 例外：强制走代理，优先级最高
│   ├── broker.yaml         # 个人补充的券商网站（上游 Broker 没收录的）
│   ├── direct.yaml         # 社区规则没覆盖、要直连的
│   └── proxy.yaml          # 被社区规则判成国内直连、但要走代理的
├── vendor/forecho/         # 券商、银行规则，原样复制自 forecho/broker-rules，不手动修改
│   ├── Broker.yaml
│   ├── Bank.yaml
│   └── SOURCE.md           # 来源、同步日期、上游版本
└── scripts/
    ├── render-config.sh    # 模板 + 节点信息 → local/config-<设备>.yaml
    ├── check-rules.sh      # 检查规则格式；查询域名 / IP 会命中哪条规则
    └── update-vendor.sh    # 同步 vendor/ 的上游规则
```

脚本都在仓库根目录用 `bash clash/scripts/<脚本>` 运行。**Windows 需要先把 `C:\Program Files\Git\bin` 加入 PATH**，之后在 PowerShell 中也能直接用 `bash` 命令，设置和检查方法见 [仓库 README](../README.md#windows在-powershell-中运行脚本)。

## 3. 规则顺序

规则从上往下匹配，**第一条命中就生效**。当前顺序（以 `config.template.yaml` 的 `rules:` 为准）：

| # | 规则 | 出口 | 内容 |
|---|---|---|---|
| 1 | `AND,((NETWORK,UDP),(DST-PORT,443))` | REJECT | 拒绝 QUIC，让浏览器回落到 TCP |
| 2 | `private` | DIRECT | 局域网域名（`.local`、`.lan`、路由器管理页等） |
| 3 | `private_ip` | DIRECT | 局域网、保留 IP 段 |
| 4 | `my_reject` | REJECT | `rules/reject.yaml`：广告、统计 |
| 5 | `my_override` | Proxy | `rules/override.yaml`：个人例外，排在所有上游、社区规则之前 |
| 6 | `Broker` | Proxy | 券商（富途、老虎、长桥、嘉信、TradingView 等），上游 vendor |
| 7 | `my_broker` | Proxy | `rules/broker.yaml`：个人补充的券商网站 |
| 8 | `Bank` | DIRECT | 银行（汇丰香港、众安、Wise 等） |
| 9 | `my_direct` | DIRECT | `rules/direct.yaml`：Apple、Microsoft 等 |
| 10 | `my_proxy` | Proxy | `rules/proxy.yaml` |
| 11 | `ai` | Proxy | ChatGPT、Claude、Gemini 等；包括 kimi.ai 这类也在 geosite/cn 里的国际版 |
| 12 | `google` | Proxy | Google、YouTube 全家；包括 `google.cn` 等 |
| 13 | `telegram_ip` | Proxy | Telegram 的 IP 段 |
| 14 | `cn` | DIRECT | 国内域名（geosite/cn，含整个 `.cn`） |
| 15 | `not_cn` | Proxy | 境外网站（geolocation-!cn：x.com、GitHub、Reddit 等） |
| 16 | `cn_ip` | DIRECT | 解析 IP 后在国内的，兜住前面没收录的国内网站 |
| 17 | `MATCH` | Proxy | 其余全部走代理 |

排序原则：

1. 拒绝类、局域网放最前。
2. 个人例外（override）放在所有上游、社区规则之前，才能覆盖它们。
3. 具体服务（券商、银行、AI、Google、Telegram）放在宽泛规则（`cn`、`not_cn`、`cn_ip`）之前。券商、银行还排在 `my_direct`、`my_proxy` 之前，避免被 `apple.com` 这类整域名规则提前分走。
4. `not_cn` 排在 `cn` 后面：两个列表都有的域名（如 sony.com）按国内处理。
5. 域名规则在前，需要解析 IP 的 `cn_ip` 在后（见第 8 节）。

社区规则来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat/tree/meta/geo) 的 meta 分支。每个 `.mrs` 旁边都有同名的 `.list` 文本版，想看某个域名在不在里面，可以打开 `.list` 搜索，也可以用 `check-rules.sh` 直接查。

## 4. 新增或修改规则

### 4.1 先查：现在会怎么走

```bash
bash clash/scripts/check-rules.sh example.com app.example.com
```

输出示例：

```
www.hsbc.com.hk
  → Bank ⇒ DIRECT    命中：DOMAIN-SUFFIX,hsbc.com.hk（第 12 行）
    后面也命中（不生效）：
      not_cn ⇒ Proxy（+.hsbc.com.hk）

some-unknown-site.xyz
  到 cn_ip 时会先解析 IP：IP 在 cn_ip 中 ⇒ DIRECT；不在则继续往下
  → MATCH ⇒ Proxy
```

- `→` 这一行是实际生效的规则和出口；“后面也命中”的是排在后面、被挡住的规则。
- **结果已经是想要的出口，就不用加规则。** 自己维护的规则越少越好。
- 不知道某个 App 用了哪些域名：打开 Clash Verge Rev 的 **连接** 页，使用这个 App，看新出现的连接。

脚本按模板的规则顺序模拟匹配：自己的规则和 vendor 读工作区里的文件（改完不用 push 就能测），社区规则下载 `.list` 文本版，缓存在 `local/.rule-cache/`，一天更新一次（`REFRESH=1` 强制更新）。国内直连 GitHub 下载失败时，先让脚本走客户端的代理（端口以客户端设置为准，Clash Verge Rev 默认 7897），只对当前窗口有效：

```powershell
$env:https_proxy = "http://127.0.0.1:7897"    # PowerShell
```

```bash
export https_proxy=http://127.0.0.1:7897      # Git Bash、Linux
```

### 4.2 选文件

| 想要的效果 | 写到哪里 |
|---|---|
| 券商、交易相关网站，上游 Broker 没收录（`check-rules.sh` 查不到 `Broker` 命中） | `rules/broker.yaml` |
| 某网站要走代理，但现在被判成直连（通常因为它在 geosite/cn 里） | `rules/proxy.yaml` |
| 某网站要直连，但现在走代理（不在 geosite/cn 里的国内或常用服务） | `rules/direct.yaml` |
| 拦截广告、统计 | `rules/reject.yaml` |
| 要走代理，但被前面的规则抢走了：券商/银行规则里的某个域名、`apple.com` 整体直连中的某个子域、`direct.yaml` 中的某个子域 | `rules/override.yaml` |
| 要直连，但被券商规则或 `override.yaml` 抢走了 | 目前没有对应文件，见下方说明 |

> 需要“强制直连”的例外时，新建 `rules/override-direct.yaml`，在模板的 `rule-providers` 中照 `my_override` 加一行 `my_override_direct`，在 `rules:` 中把 `RULE-SET,my_override_direct,DIRECT` 放在 `my_override` 前面，然后重新生成配置（第 6 节）。

### 4.3 写法

```yaml
payload:
  # 注释说明用途，方便以后清理
  - DOMAIN-SUFFIX,example.com          # example.com 及所有子域
  - DOMAIN,api.example.com             # 只匹配这一个域名
  - DOMAIN-KEYWORD,examplecdn          # 域名中任意位置包含这个词
  - IP-CIDR,1.2.3.0/24,no-resolve
  - IP-CIDR6,2001:db8::/32,no-resolve
```

- **不写策略**：不要写 `,Proxy`、`,DIRECT`。出口由主配置 `rules:` 中这个规则集那一行决定。
- 域名一律小写；`DOMAIN-SUFFIX` 直接写 `example.com`，不要写 `.example.com`、`*.example.com`、`+.example.com`。
- 优先用 `DOMAIN-SUFFIX`。`DOMAIN-KEYWORD` 容易误伤，比如 `gmail` 会命中 `suningmail.com`，只在拦截规则里用。
- IP 规则都加 `,no-resolve`。一条不加，整个规则集都会对域名先做 DNS 解析，拖慢连接。
- 每条或每组规则写注释，说明是什么服务、为什么要加。

### 4.4 测试和发布

1. **检查格式**：

   ```bash
   bash clash/scripts/check-rules.sh
   ```

   有错误时会指出文件和行号，比如写了策略、大写字母、重复规则，退出码不为 0。

2. **确认命中**：再查一次要改的域名，`→` 这一行应该变成新规则：

   ```bash
   bash clash/scripts/check-rules.sh example.com
   ```

3. **提交并 push 到 `main`**。

4. **客户端更新规则集**：push 后等几分钟（GitHub 直链有约 5 分钟缓存），在 Clash Verge Rev 左侧 **规则** 页，点页面右上角的 **规则集合** 按钮，在弹出的列表里点 **更新全部**，或者点对应规则集右边的更新图标，确认更新时间和条数变了。不手动更新的话，客户端会在一天内自动更新。

   > 看不到 **规则集合** 按钮：当前启用的配置里没有规则集，这个按钮就不会出现。先确认 **订阅** 页中启用的是用新模板生成的配置。

5. **实际验证**：访问对应网站或打开 App，在 **连接** 页看这条连接命中的规则和出口是否正确。

> 只改了规则文件就不用重新生成、重新导入配置。手机端同理：push 后在客户端更新规则集即可。

## 5. 同步券商、银行规则

```bash
bash clash/scripts/update-vendor.sh
```

- 从 [forecho/broker-rules](https://github.com/forecho/broker-rules) 下载最新的 `Broker.yaml`、`Bank.yaml`，全部下载成功、内容正常才覆盖；上游没有变化时什么都不改。
- 有变化时看一下 `git diff`，确认后 commit、push，再按 4.4 第 4、5 步更新规则集、验证。
- **`vendor/` 里的文件永远不手动修改**，否则下次同步会被覆盖。要补充上游没有的券商网站，写到 `rules/broker.yaml`；要改变上游某个域名的出口，写到 `rules/override.yaml`。
- 同步后可以顺手查一下 `broker.yaml` 里的域名：`check-rules.sh` 显示 `Broker` 命中，说明上游已经收录，可以从 `broker.yaml` 删掉。
- 上游是 AGPL-3.0，文件保留原有的头部注释，来源记在 `SOURCE.md`。
- 上游 `Bank.yaml` 里有 Google Firebase 的 `crashlytics.com`、`app-measurement.com`。银行直连会让所有 App 的崩溃上报直连 Google 而失败，所以 `override.yaml` 把这两个改回代理。同步后如果上游又加了类似的通用 Google 域名，同样处理。

## 6. 修改主配置模板

改 `config.template.yaml` 后需要重新生成配置并导入客户端：

```bash
bash clash/scripts/render-config.sh
```

- `proxies:` 中 `# >>> NODES` 到 `# <<< NODES` 之间是占位节点，由脚本替换成 `local/xray-client-info.txt` 中的真实节点，不要在模板里填真实信息。文件格式见 [local/README.md](../local/README.md)。
- 新增规则集要改两处：`rule-providers` 中加一行，`rules:` 中按第 3 节的原则插到合适的位置。`check-rules.sh` 直接读模板，改完就能用它测试新顺序。
- 只有一个节点，所以只有一个 `Proxy` 组，规则里直接写 `Proxy` 或 `DIRECT`。以后有了多个节点、想让某类服务单独选节点时，再加 select 组，把对应规则的出口改成组名。

## 7. 注意事项

- **规则集通过 Proxy 下载**：所有 rule-provider 都配了 `proxy: Proxy`，因为国内直连 GitHub 不稳定。节点不通时规则集会下载失败，客户端继续用本地缓存；第一次启动就下载失败的话，该规则集为空。可以在 **规则** 页的 **规则集合** 中查看每个规则集的更新时间和条数。
- **DNS 中的 `rule-set:` 写法**：`nameserver-policy` 和 `fake-ip-filter` 引用了 `cn`、`private` 规则集，需要较新的 mihomo 内核（v1.19.35 已验证）。旧内核加载配置报错时，改回模板注释中的 `geosite:` 写法。
- **为什么用 GitHub 直链而不是 jsDelivr**：jsDelivr 的优势是国内直连稳定，但这里规则集都走代理下载，用不上；它的分支链接还有最长约 12 小时的缓存，每次 push 后都要手动刷新。GitHub 直链缓存只有约 5 分钟。
- **更新间隔**：`interval` 写在模板的 `p:` 锚点里，三类规则集共用。不要删掉：没有 `interval` 时客户端只在第一次下载，之后不再更新。

## 8. 性能

- 规则条数本身影响很小：每个连接只在建立时匹配一次。`domain`、`ipcidr` 类型的 `.mrs` 规则集内部用前缀树查找，几万条也很快。
- **真正的开销是 DNS 解析**：域名连接匹配到没有 `no-resolve` 的 IP 规则（这里只有 `cn_ip`）时，要先解析 IP，多花几十毫秒。所以域名规则放前面，`not_cn` 让常见境外网站在域名阶段就命中，只有两个列表都没收录的域名才会走到 `cn_ip`。
- **手机端注意内存**：iOS 对 VPN 扩展的内存限制较紧，超出会被系统杀掉。社区规则都用 `.mrs`，DNS 中也用 `rule-set:` 而不是 `geosite:`，整个配置不加载 `geosite.dat`。新增社区规则集时同样用 `.mrs`，不要用 `GEOSITE`、`GEOIP` 规则。
- 自己维护的少量规则用 classical yaml（支持 `DOMAIN-KEYWORD` 和混合类型），逐条匹配，几十条没有影响。

## 9. 参考

- mihomo rule-providers 文档：https://wiki.metacubex.one/config/rule-providers/
- MetaCubeX/meta-rules-dat：https://github.com/MetaCubeX/meta-rules-dat
- forecho/broker-rules：https://github.com/forecho/broker-rules
- 其他社区规则（补充冷门服务时参考）：[blackmatrix7/ios_rule_script](https://github.com/blackmatrix7/ios_rule_script)、[Loyalsoldier/clash-rules](https://github.com/Loyalsoldier/clash-rules)、[SukkaW/Surge](https://github.com/SukkaW/Surge)
- 2026-12 从 641 条内联规则迁移到 rule-providers 的方案和逐条处理记录，见 git 历史中的 `clash/PLAN.md`（提交 ec4ee35）。
