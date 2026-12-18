#!/usr/bin/env bash
# =============================================================================
# 同步上游规则到 clash/vendor/（只覆盖，不手动修改；例外写进 clash/rules/override.yaml）
#
# 用法（在仓库任意目录运行；Windows 需先把 C:\Program Files\Git\bin 加入 PATH，见仓库 README）：
#   bash clash/scripts/update-vendor.sh
#
# 下载失败或内容异常（没有 payload:）时不会覆盖现有文件。
# 规则没有变化时不改 SOURCE.md，避免无意义的提交。
# 运行后看一下 git diff，确认无误再 commit、push。
# =============================================================================
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
base=https://raw.githubusercontent.com/forecho/broker-rules/main/rule/Clash
dest=$root/clash/vendor/forecho
files=(Broker Bank)

die() { printf '错误：%s\n' "$*" >&2; exit 1; }

mkdir -p "$dest"
tmpdir=$(mktemp -d); trap 'rm -rf "$tmpdir"' EXIT

# 先全部下载到临时目录并检查，全部成功后才覆盖
for f in "${files[@]}"; do
  curl -fsSL --retry 3 "$base/$f.yaml" -o "$tmpdir/$f.yaml" || die "下载 $f.yaml 失败（国内直连 GitHub 不稳定时可开代理后重试）"
  grep -q '^payload:' "$tmpdir/$f.yaml" || die "$f.yaml 内容异常（没有 payload:），未覆盖"
  n=$(grep -c '^[[:space:]]*- ' "$tmpdir/$f.yaml" || true)
  ((n > 0)) || die "$f.yaml 中没有规则，未覆盖"
done

changed=()
for f in "${files[@]}"; do
  if ! cmp -s "$tmpdir/$f.yaml" "$dest/$f.yaml" 2>/dev/null; then
    cp "$tmpdir/$f.yaml" "$dest/$f.yaml"
    changed+=("$f")
  fi
done

if ((${#changed[@]} == 0)); then
  echo "上游没有变化（${files[*]}）。"
  exit 0
fi

{
  echo "# vendor/forecho"
  echo
  echo "从 [forecho/broker-rules](https://github.com/forecho/broker-rules) 原样复制的 Clash 规则集（AGPL-3.0），保留原文件头。"
  echo
  echo "- 来源：https://github.com/forecho/broker-rules/tree/main/rule/Clash"
  echo "- 同步日期：$(date +%F)"
  echo "- 同步方式：\`bash clash/scripts/update-vendor.sh\`"
  echo
  echo "| 文件 | 上游 UPDATED | 规则数 |"
  echo "|---|---|---|"
  for f in "${files[@]}"; do
    up=$(sed -n 's/^# UPDATED: *//p' "$dest/$f.yaml" | head -1)
    n=$(grep -c '^[[:space:]]*- ' "$dest/$f.yaml" || true)
    echo "| $f.yaml | ${up:-?} | $n |"
  done
  echo
  echo "**不要手动修改这里的文件**：下次同步会被直接覆盖。要调整上游规则（比如某个域名改走别的出口），写到 \`clash/rules/override.yaml\`。"
} > "$dest/SOURCE.md"

echo "已更新：${changed[*]}"
git -C "$root" diff --stat -- clash/vendor 2>/dev/null || true
