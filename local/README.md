# local/ —— 私密文件目录（不会上传）

这个目录除本说明外的所有内容都被 `.gitignore` 忽略，用来放节点密钥等不能公开的文件：

| 文件 | 来源 | 用途 |
|---|---|---|
| `xray-client-info.txt` | VPS 上 `sudo bash setup-xray-reality.sh show` 的输出（或 `/root/xray-client-info.txt`），整段复制保存 | 渲染脚本的输入 |
| `config-<设备>.yaml` | `bash clash/scripts/render-config.sh` 生成 | 导入 Clash Verge Rev 等客户端 |
| `.rule-cache/` | `bash clash/scripts/check-rules.sh <域名>` 自动下载 | 社区规则的文本缓存，可以随时删除 |

流程：

```bash
# 1. 把 VPS 上 show 的输出整段保存为 local/xray-client-info.txt
# 2. 生成配置（Windows 用 Git Bash；PowerShell 中用 & "C:\Program Files\Git\bin\bash.exe" 代替 bash）
bash clash/scripts/render-config.sh
```

提交前可以用 `git status` 确认这里的文件没有出现在待提交列表中。

## xray-client-info.txt 的格式

最省事的做法是把 VPS 上 `show` 的输出整段复制进来。手动编写时，最少需要下面这些：

```yaml
# ---------- 设备：laptop ----------
  - name: "Tokyo-VLESS"
    type: vless
    server: 1.2.3.4
    port: 443
    uuid: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: www.example.jp
    reality-opts:
      public-key: "客户端公钥"
      short-id: "abcd1234"
      support-x25519mlkem768: true
    client-fingerprint: chrome
```

- **设备标题行**必须一字不差：`# ---------- 设备：名字 ----------`。“设备：”是全角冒号，两边各 10 个 `-`。设备名决定输出文件名，上例生成 `local/config-laptop.yaml`。
- **节点段**从 `  - name:` 开始，到下一个空行结束，缩进要保留：`- name` 前 2 个空格，其余字段前 4 个，`reality-opts` 下面 6 个。
- `server`、`uuid`、`public-key`、`short-id` 不能为空，也不能是 `<填写>`。
- `name` 可以随便起，脚本会把模板中 `Proxy` 组引用的节点名一起替换。
- 多台设备就写多段，每段一个标题行，段与段之间空一行。标题行和节点段以外的内容（注释、`vless://` 分享链接）会被忽略。

从 `vless://` 分享链接中取值：`uuid` 在 `vless://` 和 `@` 之间，`server` 在 `@` 和端口之间，`servername` 是 `sni=`，`public-key` 是 `pbk=`（客户端公钥，不是服务器私钥），`short-id` 是 `sid=`。
