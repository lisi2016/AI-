#!/bin/bash
# 部署课时签到后端更新（含备份）→ 重启 → 验证
set -e
STAMP=$(date +%Y%m%d-%H%M%S)
BK=/opt/backups
mkdir -p "$BK"

echo "=== 1. 备份当前线上代码与数据 ==="
tar -czf "$BK/attendance-$STAMP.tar.gz" -C /opt/apps attendance --exclude=attendance/node_modules 2>/dev/null
ls -lh "$BK/attendance-$STAMP.tar.gz" | awk '{print "  已备份: "$9" ("$5")"}'

echo "=== 2. 解压新代码（保留 data/ 与 node_modules/）==="
tar -xzf /tmp/attendance-tf.tar.gz -C /opt/apps/attendance --strip-components=1
echo "  完成"

echo "=== 3. 重启服务 ==="
systemctl restart attendance
sleep 5
echo -n "  attendance="
systemctl is-active attendance

echo "=== 4. 探活 ==="
curl -s -o /dev/null -w '  health=%{http_code}\n' http://127.0.0.1:8081/health
curl -s -o /dev/null -w '  admin=%{http_code}\n' http://127.0.0.1:8081/admin/

echo "=== 5. 版本核对（关键文件时间）==="
ls -l --time-style=+%m-%d\ %H:%M /opt/apps/attendance/src/io.js /opt/apps/attendance/src/routes/admin.routes.js /opt/apps/attendance/public/admin/js/pages/import.js /opt/apps/attendance/tools/import-masterdata-test.js 2>/dev/null | awk '{print "  "$6" "$7" "$8}'

echo "=== 6. 启动日志尾部 ==="
journalctl -u attendance -n 8 --no-pager | tail -6
