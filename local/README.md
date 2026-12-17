# local/ —— 私密文件目录（不会上传）

这个目录除本说明外的所有内容都被 `.gitignore` 忽略，用来放节点密钥等不能公开的文件：

| 文件 | 来源 | 用途 |
|---|---|---|
| `xray-client-info.txt` | VPS 上 `sudo bash setup-xray-reality.sh show` 的输出（或 `/root/xray-client-info.txt`），整段复制保存 | 渲染脚本的输入 |
| `config-<设备>.yaml` | `bash clash/scripts/render-config.sh` 生成 | 导入 Clash Verge Rev 等客户端 |

流程：

```bash
# 1. 把 VPS 上 show 的输出整段保存为 local/xray-client-info.txt
# 2. 生成配置（Windows 用 Git Bash）
bash clash/scripts/render-config.sh
```

提交前可以用 `git status` 确认这里的文件没有出现在待提交列表中。
