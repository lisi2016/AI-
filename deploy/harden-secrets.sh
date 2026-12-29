#!/usr/bin/env bash
# ============================================================================
# 已废弃（保留文件名以兼容旧的操作习惯/脚本）：原 harden-secrets.sh 的实现有缺陷：
#   · 用 sed 锚定**字面量** `Environment=DEV_MODE=1` 插入密钥行，
#     一旦 unit 被改成 DEV_MODE=0 就静默不生效（密钥根本没写进 unit，也没有任何校验）；
#   · 只注入两个密钥，不设置 DEV_MODE，也不验证结果。
# 现在统一由 harden-attendance.sh 完成（幂等、有备份、校验 devMode、失败自动回滚）。
#
# 本脚本仅做转发：harden-secrets.sh         → harden-attendance.sh seal
#                harden-secrets.sh status  → harden-attendance.sh status
# 如需切生产模式 / 回滚，直接用：
#   sudo bash harden-attendance.sh prod
#   sudo bash harden-attendance.sh rollback
# ============================================================================
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
case "${1:-seal}" in
  status|secrets|prod|rollback|seal) NEXT="$1" ;;
  *) NEXT=seal ;;
esac
echo "[已废弃] harden-secrets.sh → harden-attendance.sh $NEXT"
exec bash "$HERE/harden-attendance.sh" "$NEXT"
