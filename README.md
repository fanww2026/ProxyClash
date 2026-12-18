# ProxyClash

自建代理的两部分：**服务端搭建**（VLESS + XTLS-Vision + REALITY，Xray-core）和 **本地 Clash（mihomo）分流配置**。

```
ProxyClash/
├── server/                       # 一、服务端搭建
│   ├── GUIDE.md                  # 搭建与配置指南（Lightsail、手动 / 脚本、客户端、维护、排障）
│   └── setup-xray-reality.sh     # 服务端一键脚本：check / install / add-device / show
├── clash/                        # 二、本地 Clash 配置与规则
│   ├── README.md                 # 规则说明：规则顺序、新增规则、测试和发布
│   ├── config.template.yaml      # 客户端配置模板（rule-providers 写法，不含节点信息）
│   ├── rules/                    # 自己维护的规则：override / reject / direct / proxy
│   ├── vendor/forecho/           # 券商、银行规则，原样复制自 forecho/broker-rules，不手动修改
│   └── scripts/
│       ├── render-config.sh      # 模板 + 节点信息 → 可直接导入的配置
│       ├── check-rules.sh        # 检查规则格式；查询域名 / IP 会命中哪条规则
│       └── update-vendor.sh      # 同步 vendor/ 的上游规则
└── local/                        # 私密文件（节点信息、生成的配置），除 README 外不进仓库
```

## 服务端：新机器上搭建

登录 VPS 后下载脚本（不需要从本地上传）：

```bash
curl -fsSLO https://raw.githubusercontent.com/fanww2026/ProxyClash/main/server/setup-xray-reality.sh
```

```bash
sudo bash setup-xray-reality.sh check 候选1.jp 候选2.jp   # 检查候选伪装目标
sudo bash setup-xray-reality.sh install <目标域名>         # 完整搭建
```

购买实例、挑选伪装目标、收尾加固等手动步骤见 [server/GUIDE.md](server/GUIDE.md)。

## 客户端：生成 Clash 配置

1. 把 VPS 上 `sudo bash setup-xray-reality.sh show` 的输出整段保存为 `local/xray-client-info.txt`。
2. 在仓库根目录运行（Windows 先按下方 [Windows：在 PowerShell 中运行脚本](#windows在-powershell-中运行脚本) 把 Git 的 bin 目录加入 PATH）：

   ```bash
   bash clash/scripts/render-config.sh
   ```

3. 得到 `local/config-<设备>.yaml`，按 GUIDE.md 第三部分导入 Clash Verge Rev。

分流规则不写在配置里，客户端启动后通过 rule-providers 从本仓库 `main` 分支（GitHub 直链）和 MetaCubeX 社区规则下载，每天自动更新。改规则只需要 push 到 `main`，不用重新生成配置。规则顺序、新增规则、测试和发布的步骤见 [clash/README.md](clash/README.md)。

## Windows：在 PowerShell 中运行脚本

仓库中的脚本（`*.sh`）用 bash 运行，Windows 上用 Git for Windows 自带的 bash。要在 PowerShell 中直接输入 `bash clash/scripts/...`，需要先把 **`C:\Program Files\Git\bin`** 加入 PATH（只需做一次）：

```powershell
[Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path", "User") + ";C:\Program Files\Git\bin", "User")
```

关掉 PowerShell 重新打开，确认 `bash` 指向 Git 自带的那个：

```powershell
Get-Command bash -All
```

- 第一行是 `C:\Program Files\Git\bin\bash.exe` 就可以了。之后本仓库文档中的 `bash ...` 命令在 PowerShell 和 Git Bash 中都能直接运行，路径用 `/` 分隔。
- 第一行如果是 `C:\Windows\System32\bash.exe`（装了 WSL 才会有），`bash` 会进入 WSL。这时改用完整路径运行：`& "C:\Program Files\Git\bin\bash.exe" clash/scripts/...`。
- 只加 `Git\bin`，不要加 `Git\usr\bin`：后者有 `find`、`sort` 等大量命令，会和 Windows 自带的同名命令冲突。

## 什么不能进仓库

仓库是公开的。节点信息（服务器 IP、UUID、公钥、ShortId）、私钥、自建服务的私有域名、内网地址都只放在 `local/`。`.gitignore` 已忽略 `local/` 下除 README 外的所有文件，以及任何位置的 `xray-client-info*.txt`、`config-*.yaml`。
