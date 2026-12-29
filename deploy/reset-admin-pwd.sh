#!/bin/bash
# 重置月总结系统管理员密码（停服务 → 重置 → 起服务 → 验证）
set -e
NEWPWD="${1:-admin123}"
systemctl stop mrgs
sleep 1
node /tmp/reset-admin-password.js "$NEWPWD"
systemctl start mrgs
sleep 3
echo -n "mrgs="
systemctl is-active mrgs
echo "--- 登录验证 ---"
curl -s -X POST http://127.0.0.1:8080/api/settings/login \
  -H "Content-Type: application/json" \
  -d "{\"password\":\"$NEWPWD\"}" | head -c 200
echo ""
curl -s -o /dev/null -w 'bootstrap=%{http_code}\n' http://127.0.0.1:8080/api/bootstrap
