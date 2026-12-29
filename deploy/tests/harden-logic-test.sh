#!/usr/bin/env bash
# ============================================================================
# harden-attendance.sh 的离线逻辑测试（不需要 systemd / root / 服务器）
#
#   做法：用假 systemctl + 假 curl 把完整流程跑一遍。假 curl 会根据假 unit 里
#   的 Environment=DEV_MODE= 返回 devMode，因此 wait_devmode 的校验是真校验；
#   假 curl 还能模拟「微信返回 40029（配置正确）」与「未配置（配置缺失）」两种结果，
#   用来验证 prod 阶段的自动回滚是否真的会触发。
#
#   运行：bash tests/harden-logic-test.sh
#   退出码 0 = 全部通过。
# ============================================================================
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
DEPLOY=$(cd "$HERE/.." && pwd)
T=$(mktemp -d)
T="${T%/}"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  [PASS] %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf '  [FAIL] %s\n' "$*"; }
check(){ if [ "$2" = "$3" ]; then ok "$1 ($3)"; else bad "$1：期望 '$3'，实际 '$2'"; fi; }
has()  { if grep -qF -- "$2" "$3" 2>/dev/null; then ok "$1"; else bad "$1（$3 中未找到 '$2'）"; fi; }
not_has(){ if grep -qF -- "$2" "$3" 2>/dev/null; then bad "$1（$3 中不该出现 '$2'）"; else ok "$1"; fi; }
trap 'rm -rf "$T"' EXIT

echo "== 准备测试沙箱：$T =="
mkdir -p "$T/unit" "$T/template" "$T/bin" "$T/etc"
cp "$DEPLOY/attendance.service" "$T/template/attendance.service"

cat > "$T/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-active) [ "${FAKE_SYSTEMCTL_INACTIVE:-0}" = "1" ] && exit 3; exit 0 ;;
  show)      echo 99999; exit 0 ;;
  *)         exit 0 ;;
esac
EOF
cat > "$T/bin/journalctl" <<'EOF'
#!/usr/bin/env bash
echo "(fake journalctl) $*"
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
# 假 curl：FAKE_WX_MODE=ok → 微信 40029；=missing → 未配置；=badappid → 40013
# 并且忠实模拟 -f 的语义：带 -f 且响应为错误状态（>=400）时，不输出响应体且退出 22。
# 真后端对微信失败返回 HTTP 502，所以「探测接口不能加 -f」这件事必须能被测出来。
url=""; hasf=no
for a in "$@"; do
  case "$a" in http*) url="$a" ;; esac
  case "$a" in -*f*) hasf=yes ;; esac
done
dm=$(sed -n 's/^Environment=DEV_MODE=//p' "$FAKE_UNIT" 2>/dev/null | tail -n1)
[ "$dm" = "0" ] && dmj=false || dmj=true
emit(){ # emit <http_status> <body>
  if [ "$1" -ge 400 ] && [ "$hasf" = "yes" ]; then exit 22; fi
  printf '%s\n' "$2"
  exit 0
}
case "$url" in
  */api/v1/health) emit 200 "{\"code\":0,\"service\":\"fake\",\"devMode\":$dmj}" ;;
  */api/v1/auth/login)
    case "${FAKE_WX_MODE:-ok}" in
      missing)  emit 502 '{"code":50002,"msg":"服务端未配置 WX_APPID / WX_APPSECRET，无法调用微信接口"}' ;;
      badappid) emit 502 '{"code":50002,"msg":"微信 code2Session 返回异常：{\"errcode\":40013,\"errmsg\":\"invalid appid\"}"}' ;;
      *)        emit 502 '{"code":50002,"msg":"微信 code2Session 返回异常：{\"errcode\":40029,\"errmsg\":\"invalid code\"}"}' ;;
    esac ;;
esac
emit 200 '{}'
EOF
chmod +x "$T/bin/systemctl" "$T/bin/journalctl" "$T/bin/curl"
export PATH="$T/bin:$PATH"
export FAKE_WX_MODE=ok

# --- 加载被测脚本（只加载函数，不执行分发）---
export HARDEN_LIB_ONLY=1
# shellcheck disable=SC1091
. "$DEPLOY/harden-attendance.sh"
set +e   # 被测脚本自带 set -e；测试里要自己判断成败，不能被它中断

SERVICE=attendance
UNIT="$T/unit/attendance.service"
ENVF="$T/etc/attendance.env"
HEALTH="http://127.0.0.1:1/api/v1/health"
LOGIN="http://127.0.0.1:1/api/v1/auth/login"
ENDPOINT_LOCKED=1   # 测试自己指定探测地址，阻止 resolve_endpoints 覆盖
BACKUP_DIR="$T/backup"
SCRIPT_DIR="$T/template"
export FAKE_UNIT="$UNIT"

echo
echo "== 1. 模板本身 =="
generate_unit > "$T/gen.service"
has "模板默认 DEV_MODE=0（fail-closed）" "Environment=DEV_MODE=0" "$T/gen.service"
has "模板引用环境文件" "EnvironmentFile=/etc/attendance.env" "$T/gen.service"
not_has "模板不带 '-' 前缀（缺文件应启动失败）" "EnvironmentFile=-" "$T/gen.service"
not_has "模板内不内联密钥" "TOKEN_SECRET" "$T/gen.service"

echo
echo "== 2. 环境文件创建与弱密钥替换 =="
# 先探测本沙箱是否支持 unix 权限位（MSYS 挂载 noacl 时 chmod 是空操作）
PROBE="$T/permprobe"; : > "$PROBE"; chmod 600 "$PROBE" 2>/dev/null
PERM_OK=no
[ "$(stat -c %a "$PROBE" 2>/dev/null)" = "600" ] && PERM_OK=yes
ensure_env_file
[ -f "$ENVF" ] && ok "已创建 $ENVF" || bad "未创建环境文件"
if [ "$PERM_OK" = "yes" ]; then
  check "权限为 600" "$(stat -c %a "$ENVF" 2>/dev/null)" "600"
else
  echo "  [SKIP] 本沙箱不生效 unix 权限位（挂载 noacl，chmod 是空操作）→ 改做静态断言"
  has "脚本用 chmod 600 收紧密钥文件" 'chmod 600 "$ENVF"' "$DEPLOY/harden-attendance.sh"
  has "set_env 用 install -m 600 写入" 'install -m 600' "$DEPLOY/harden-attendance.sh"
fi
check "TOKEN_SECRET 长度" "$(printf '%s' "$(get_env TOKEN_SECRET)" | wc -c | tr -d ' ')" "64"
set_env TOKEN_SECRET "dev-token-secret-change-me"
ensure_env_file
if [ "$(get_env TOKEN_SECRET)" = "dev-token-secret-change-me" ]; then
  bad "默认 TOKEN_SECRET 未被替换"
else
  ok "默认 TOKEN_SECRET 已被随机值替换"
fi

echo
echo "== 3. 从 unit 内联配置迁移到环境文件 =="
rm -f "$ENVF"
cat > "$UNIT" <<'EOF'
[Service]
Environment=DEV_MODE=1
Environment=TOKEN_SECRET=inline-token-value-should-be-migrated
Environment=WX_APPSECRET=inline-appsecret
[Install]
WantedBy=multi-user.target
EOF
absorb_inline_env
check "内联 TOKEN_SECRET 已迁移" "$(get_env TOKEN_SECRET)" "inline-token-value-should-be-migrated"
check "内联 WX_APPSECRET 已迁移" "$(get_env WX_APPSECRET)" "inline-appsecret"

echo
echo "== 3b. 旧 unit 引用的其它环境文件也要迁移（不能换 unit 就丢配置） =="
cat > "$T/unit/other.env" <<'EOF'
WX_APPID=wx-from-other-envfile
INTERNAL_JOB_TOKEN=token-from-other-envfile
EOF
cat > "$UNIT" <<EOF
[Service]
Environment=DEV_MODE=1
EnvironmentFile=-$T/unit/other.env
[Install]
WantedBy=multi-user.target
EOF
rm -f "$ENVF"
absorb_inline_env
check "已迁移 WX_APPID" "$(get_env WX_APPID)" "wx-from-other-envfile"
check "已迁移 INTERNAL_JOB_TOKEN" "$(get_env INTERNAL_JOB_TOKEN)" "token-from-other-envfile"

echo
echo "== 4. DEV_MODE 行改写/追加 =="
set_dev_mode 0
check "改写为 0" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT")" "0"
set_dev_mode 1
check "改写为 1" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT")" "1"
cat > "$UNIT" <<'EOF'
[Service]
Environment=PORT=8081
[Install]
WantedBy=multi-user.target
EOF
set_dev_mode 0
check "无该行时追加" "$(grep -c '^Environment=DEV_MODE=0$' "$UNIT")" "1"
check "追加位置紧邻 [Install] 之前" \
  "$(( $(grep -n '^Environment=DEV_MODE=0$' "$UNIT" | cut -d: -f1) + 1 ))" \
  "$(grep -n '^\[Install\]$' "$UNIT" | cut -d: -f1)"
cat > "$UNIT" <<'EOF'
[Service]
ExecStart=/usr/bin/node server.js
EOF
set_dev_mode 0
check "没有 [Install] 段也能写入 DEV_MODE" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "0"

echo
echo "== 4b. 探测端口跟随 unit 的 PORT（不写死 8081） =="
cat > "$UNIT" <<'EOF'
[Service]
Environment=PORT=9393
EOF
unset ENDPOINT_LOCKED
resolve_endpoints >/dev/null 2>&1
check "HEALTH 端口跟随 unit" "$HEALTH" "http://127.0.0.1:9393/api/v1/health"
check "LOGIN 端口跟随 unit" "$LOGIN" "http://127.0.0.1:9393/api/v1/auth/login"
ENDPOINT_LOCKED=1
HEALTH="http://127.0.0.1:1/api/v1/health"
LOGIN="http://127.0.0.1:1/api/v1/auth/login"

echo
echo "== 5. seal 阶段：原地加固 unit（不整份覆盖）且 DEV_MODE 必须保持 1 =="
cat > "$UNIT" <<'EOF'
[Unit]
Description=kcsq backend
[Service]
User=appuser
Group=appuser
WorkingDirectory=/opt/apps/attendance
ExecStart=/usr/local/bin/node server.js --keep-my-flags
Environment=PORT=9393
Environment=DEV_MODE=1
Environment=TOKEN_SECRET=old-inline
Environment=CUSTOM_FLAG=keep-me
[Install]
WantedBy=multi-user.target
EOF
rm -f "$ENVF"
do_seal >/dev/null 2>&1
check "seal 后 unit 里的 DEV_MODE" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "1"
has "补上 EnvironmentFile（指向本脚本使用的密钥文件）" "EnvironmentFile=$ENVF" "$UNIT"
has "补上 NODE_ENV=production" "Environment=NODE_ENV=production" "$UNIT"
not_has "内联 TOKEN_SECRET 已移除" "Environment=TOKEN_SECRET=" "$UNIT"
check "补的两行都落在 [Install] 之前（不能落到 [Install] 段里）" \
  "$(awk '/^EnvironmentFile=|^Environment=NODE_ENV=/{ln[++n]=NR} /^\[Install\]/{i=NR} END{print (n==2 && i && ln[1]<i && ln[2]<i) ? "yes" : "no"}' "$UNIT")" "yes"
has "保留运维的 ExecStart" "ExecStart=/usr/local/bin/node server.js --keep-my-flags" "$UNIT"
has "保留运维的 User" "User=appuser" "$UNIT"
has "保留运维的 WorkingDirectory" "WorkingDirectory=/opt/apps/attendance" "$UNIT"
has "保留运维的 PORT=9393（Nginx 就是按它转发）" "Environment=PORT=9393" "$UNIT"
has "保留运维自定义环境变量" "Environment=CUSTOM_FLAG=keep-me" "$UNIT"
not_has "没有整份换成模板（模板的 RestartSec 不该被塞进来）" "RestartSec=" "$UNIT"
check "seal 用了随机 TOKEN_SECRET（非默认值）" "$([ "$(get_env TOKEN_SECRET)" != "dev-token-secret-change-me" ] && echo yes)" "yes"
check "seal 生成了备份 unit" "$([ -f "$BACKUP_DIR/attendance.service" ] && echo yes)" "yes"
[ -n "$(ls -d "$T"/backup* 2>/dev/null)" ] && ok "备份目录存在" || bad "备份目录缺失"

echo
echo "== 6. prod 阶段：未配 AppSecret 必须拒跑且不改 DEV_MODE =="
set_env WX_APPSECRET ""
if ( do_prod ) >/dev/null 2>&1; then
  bad "缺少 WX_APPSECRET 时 prod 竟然执行了"
else
  ok "缺少 WX_APPSECRET 时 prod 拒跑"
fi
check "DEV_MODE 仍为 1" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "1"

echo
echo "== 7. prod 阶段：微信配置不可用必须自动回滚 =="
set_env WX_APPSECRET "0123456789abcdef0123456789abcdef"
export FAKE_WX_MODE=missing
if ( do_prod ) >/dev/null 2>&1; then
  bad "微信未配置时 prod 竟然成功"
else
  ok "微信未配置时 prod 失败退出"
fi
check "已自动回滚 DEV_MODE=1" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "1"
export FAKE_WX_MODE=badappid
if ( do_prod ) >/dev/null 2>&1; then bad "AppID 无效时 prod 竟然成功"; else ok "AppID 无效时 prod 失败退出"; fi

echo
echo "== 7b. prod 阶段：切完起不来必须立刻回滚（不能停在 DEV_MODE=0 的死状态） =="
export FAKE_WX_MODE=ok
export FAKE_SYSTEMCTL_INACTIVE=1
if ( do_prod ) >/dev/null 2>&1; then bad "服务起不来时 prod 竟然成功"; else ok "服务起不来时 prod 失败退出"; fi
unset FAKE_SYSTEMCTL_INACTIVE
check "已回滚 DEV_MODE=1" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "1"

echo
echo "== 8. prod 阶段：微信配置可用时切到 0 =="
export FAKE_WX_MODE=ok
S_PROD=$(get_env TOKEN_SECRET)
if ( do_prod ) >/dev/null 2>&1; then ok "prod 执行成功"; else bad "prod 意外失败"; fi
check "DEV_MODE=0 已生效" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "0"
check "密钥未被 prod 再次轮换（保持原值）" "$(get_env TOKEN_SECRET)" "$S_PROD"

echo
echo "== 9. rollback 与 secrets =="
S1=$(get_env TOKEN_SECRET)
( do_rollback ) >/dev/null 2>&1
check "rollback 后 DEV_MODE=1" "$(sed -n 's/^Environment=DEV_MODE=//p' "$UNIT" | tail -n1)" "1"
( do_secrets ) >/dev/null 2>&1
if [ "$(get_env TOKEN_SECRET)" != "$S1" ]; then ok "secrets 阶段确实换了新密钥"; else bad "secrets 阶段密钥未变"; fi

echo
echo "== 10. 脱敏函数不泄露完整密钥 =="
M=$(mask "0123456789abcdef0123456789abcdef")
case "$M" in *0123456789abcdef*) bad "mask 泄露了完整值：$M" ;; *) ok "mask 输出：$M" ;; esac
check "mask 空值" "$(mask '')" "(空)"

echo
echo "================ 结果：$PASS 通过 / $FAIL 失败 ================"
[ "$FAIL" -eq 0 ] || exit 1
