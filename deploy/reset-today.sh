#!/bin/bash
# 部署后复位当天的测试会话（停服务 → 清理 → 起服务）
set -e
systemctl stop attendance
sleep 1
cd /opt/apps/attendance
node tools/reset-sessions.js
systemctl start attendance
sleep 4
echo -n "attendance="
systemctl is-active attendance
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:8081/health
