#!/bin/bash
# sing-box 配置每日备份 —— 保留 30 天
set -euo pipefail

DIR=/root/singbox_backup
DAILY="$DIR/daily"
KEEP_DAYS=30
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$DAILY/singbox-$STAMP.tar.gz"

umask 077
mkdir -p "$DAILY"

# 要备份的文件（存在才打包）。规则缓存与来源清单一并保存，避免恢复
# config.json 后引用的 local rule_set 文件缺失。
FILES="etc/singbox/config.json"
for path in \
  etc/singbox/sub.json \
  etc/singbox/xbsj.json \
  etc/singbox/rules.sources.json \
  etc/singbox/rules \
  etc/systemd/system/sing-box.service \
  etc/init.d/sing-box; do
  if [ -e "/$path" ]; then FILES="$FILES $path"; fi
done

tar -czf "$OUT" -C / $FILES

# 校验压缩包可读，坏了就删掉并以非 0 退出，方便 cron 日志里看出来
if ! tar -tzf "$OUT" >/dev/null 2>&1; then
  echo "$(date '+%F %T') FAIL 归档校验失败，已删除 $OUT" >&2
  rm -f "$OUT"
  exit 1
fi

# 保留 30 天
DELETED=$(find "$DAILY" -maxdepth 1 -name 'singbox-*.tar.gz' -mtime +"$KEEP_DAYS" -print | wc -l)
find "$DAILY" -maxdepth 1 -name 'singbox-*.tar.gz' -mtime +"$KEEP_DAYS" -exec rm -f {} +

echo "$(date '+%F %T') ok $(basename "$OUT") $(du -h "$OUT" | cut -f1) kept=$(ls -1 "$DAILY"/singbox-*.tar.gz | wc -l) pruned=$DELETED"
