#!/usr/bin/env bash
# ============================================================================
# 修改课时签到后端「Web 后台」账号口令（教务处 ADMIN001 / 院系管理员 2017001）
#
#   走公开接口完成，**不停服、不直接改 data/users.json**，因此没有与运行中进程
#   抢写文件的竞态风险：
#       POST /api/v1/auth/login   { no, password }               → token
#       POST /api/v1/auth/password{ oldPassword, newPassword }   → 改密
#   随后用新口令再登录一次做验证。改动会写入审计日志（auth.password.change）。
#
#   在**服务器上执行**（普通用户即可，只要本机 8081 可访问；也可在能访问该地址的
#   任意机器上执行，用 BASE= 指定地址）。
#
#   用法：
#     sudo bash rotate-web-passwords.sh                          # 交互输入新口令（不回显）
#     NEW_PASSWORD='你的强口令' sudo -E bash rotate-web-passwords.sh   # 非交互
#     OLD_PASSWORD='旧口令' ACCOUNTS='ADMIN001' bash rotate-web-passwords.sh
#     BASE=http://8.138.41.74 bash rotate-web-passwords.sh
#
#   口令要求（后端 assertNewPassword）：6–64 位、不含空白字符；本脚本额外要求 ≥ 12 位。
#   注意：连续 5 次登录失败会锁定该账号 15 分钟（后端 webauth.js），本脚本正常路径不会触发。
# ============================================================================
set -euo pipefail

BASE="${BASE:-http://127.0.0.1:8081}"
OLD_PASSWORD="${OLD_PASSWORD:-123456}"      # 演示/默认口令
NEW_PASSWORD="${NEW_PASSWORD:-}"
ACCOUNTS="${ACCOUNTS:-ADMIN001,2017001}"
MIN_LEN=12

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || die "缺少命令：curl"

# ---------------------------------------------------------------- 取新口令
if [ -z "$NEW_PASSWORD" ]; then
  if [ -t 0 ]; then
    printf '请输入新口令（≥%d 位，输入不回显）：' "$MIN_LEN"
    read -rs NEW_PASSWORD; echo
    printf '再输入一次确认：'
    local_confirm=""; read -rs local_confirm; echo
    [ "$NEW_PASSWORD" = "$local_confirm" ] || die "两次输入不一致"
  else
    die "非交互环境请显式传入：NEW_PASSWORD='新口令' bash $0"
  fi
fi
case "$NEW_PASSWORD" in *[[:space:]]*) die "新口令不能包含空白字符" ;; esac
[ "${#NEW_PASSWORD}" -ge "$MIN_LEN" ] || die "新口令太短（${#NEW_PASSWORD} 位，至少 $MIN_LEN 位）"
[ "$NEW_PASSWORD" != "$OLD_PASSWORD" ] || die "新口令与旧口令相同"

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
OLD_JSON=$(json_escape "$OLD_PASSWORD")
NEW_JSON=$(json_escape "$NEW_PASSWORD")

post() { # post PATH JSON_BODY [TOKEN]  → 响应体（写到 stdout）
  local path="$1" body="$2" token="${3:-}"
  if [ -n "$token" ]; then
    printf '%s' "$body" | curl -sS --max-time 15 -X POST "$BASE$path" \
      -H 'Content-Type: application/json' -H "Authorization: Bearer $token" --data-binary @-
  else
    printf '%s' "$body" | curl -sS --max-time 15 -X POST "$BASE$path" \
      -H 'Content-Type: application/json' --data-binary @-
  fi
}
json_field() { sed -n "s/.*\"$2\":\"\([^\"]*\)\".*/\1/p" <<<"$1" | head -n1; }

echo "=== 修改后台口令 ==="
echo "目标：$BASE"
echo "账号：$ACCOUNTS"
echo

FAILED=0
for NO in $(printf '%s' "$ACCOUNTS" | tr ',' ' '); do
  [ -n "$NO" ] || continue
  echo "---- $NO ----"

  LOGIN_OUT=$(post /api/v1/auth/login "{\"no\":\"$NO\",\"password\":\"$OLD_JSON\"}" || true)
  TOKEN=$(json_field "$LOGIN_OUT" token)
  if [ -z "$TOKEN" ]; then
    warn "$NO 用旧口令（$OLD_PASSWORD）登录失败，未做修改。后端返回："
    echo "     $(echo "$LOGIN_OUT" | head -c 220)"
    echo "     可能原因：口令已经改过（那就无需再改）；或账号被锁定（连续失败 5 次锁定 15 分钟）。"
    FAILED=$((FAILED+1))
    continue
  fi
  log "$NO 旧口令登录成功，正在改密…"

  CHG_OUT=$(post /api/v1/auth/password \
    "{\"oldPassword\":\"$OLD_JSON\",\"newPassword\":\"$NEW_JSON\"}" "$TOKEN" || true)
  if ! grep -q '"code":0' <<<"$CHG_OUT"; then
    warn "$NO 改密失败：$(echo "$CHG_OUT" | head -c 220)"
    FAILED=$((FAILED+1))
    continue
  fi

  VERIFY_OUT=$(post /api/v1/auth/login "{\"no\":\"$NO\",\"password\":\"$NEW_JSON\"}" || true)
  if [ -n "$(json_field "$VERIFY_OUT" token)" ]; then
    log "$NO 改密成功，且已用新口令登录验证通过"
  else
    warn "$NO 改密返回成功，但新口令登录验证失败（请人工确认）：$(echo "$VERIFY_OUT" | head -c 220)"
    FAILED=$((FAILED+1))
  fi
done

echo
if [ "$FAILED" -gt 0 ]; then
  warn "有 $FAILED 个账号未完成，请按上面提示处理。"
fi
echo "全部处理完毕。请把新口令交给对应责任人（教务处 / 院系管理员），并建议在后台「修改密码」页自行再改一次。"
echo "验收（在能访问 $BASE 的机器上执行）："
echo "  node tools/verify-hardening.js --base $BASE"
echo "提示：运行该探针会各发 1 次旧口令登录尝试，属预期；不要短时间反复运行（5 次失败会锁定 15 分钟）。"
