#!/usr/bin/env bash
# ============================================================================
# 课时签到后端（systemd 服务 attendance）生产安全加固
#
#   完成三件事里的两件（第三件「改后台弱口令」见 rotate-web-passwords.sh）：
#     · 把 TOKEN_SECRET / CODE_SECRET 换成随机密钥，并从 unit 挪到独立环境文件（权限 600）
#     · 按阶段把 DEV_MODE 从 1（开发）切到 0（生产），关闭「直传 openid 即可绑定」的宽松路径
#
#   在**服务器上以 root 执行**，可重复执行（幂等）。每步都会先备份 unit 与环境文件。
#
#   用法：
#     sudo bash harden-attendance.sh status      # 只体检，不改动
#     sudo bash harden-attendance.sh seal        # 第一步：轮换密钥（不改 DEV_MODE，随时可做）
#     sudo bash harden-attendance.sh prod        # 第二步：切生产模式（需先填好 WX_APPSECRET）
#     sudo bash harden-attendance.sh secrets     # 只重新生成两个密钥
#     sudo bash harden-attendance.sh rollback    # 应急回滚：DEV_MODE=1 并重启（密钥不回滚）
#
#   prod 阶段的硬前提（脚本自检，不通过直接拒跑，不会把线上打瘫）：
#     /etc/attendance.env 的 WX_APPID / WX_APPSECRET 必须是小程序 wx93424039f392ad42
#     在微信公众平台「开发管理 → 开发设置」里的真实值。
#     缺 AppSecret 时 DEV_MODE=0 会让**所有小程序用户无法登录**（后端返回 50002）。
#     切完后脚本用一次无效 code 调 /auth/login 反查微信接口：只有拿到「code 无效(40029)」
#     才算配置正确；若报「未配置 / AppID 无效(40013) / AppSecret 无效(40125)」会自动回滚。
#
#   设计要点：
#     · 密钥只存在于 /etc/attendance.env，unit 内不再内联任何密钥（unit 会被审计/日志读到）；
#     · unit 用 `EnvironmentFile=/etc/attendance.env`（**不带** `-`）：文件缺失时服务启动失败，
#       宁可起不来，也不让密钥静默回落到代码默认值（那个默认值是公开可查的）；
#     · DEV_MODE 只在 unit 里维护一处，避免 unit 与 env 文件同名变量谁覆盖谁的歧义。
# ============================================================================
set -euo pipefail

SERVICE=attendance
UNIT=/etc/systemd/system/${SERVICE}.service
ENVF=/etc/attendance.env
HEALTH=http://127.0.0.1:8081/api/v1/health
LOGIN=http://127.0.0.1:8081/api/v1/auth/login
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR=/root/attendance-backup-$STAMP
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
STAGE="${1:-status}"

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
mask() {
  local v="${1:-}"
  if [ -z "$v" ]; then echo '(空)'
  elif [ "${#v}" -le 8 ]; then echo '****'
  else echo "${v:0:4}…${v: -4}(len=${#v})"; fi
}
rand_hex32() { openssl rand -hex 32; }

preflight() {
  [ "$(id -u)" = "0" ] || die "请用 root 执行：sudo bash $0 $STAGE"
  local c
  for c in systemctl curl openssl sed install grep awk; do
    command -v "$c" >/dev/null 2>&1 || die "缺少命令：$c"
  done
  [ -f "$UNIT" ] || die "找不到 $UNIT（本机没有课时签到后端服务？服务名不对请改脚本里的 SERVICE=）"
}

# 按 unit / 环境文件里实际生效的 PORT 决定本机探测地址
# （不写死 8081：万一线上 unit 改过端口，写死会让探测打到空端口并误判失败）
resolve_endpoints() {
  [ -n "${ENDPOINT_LOCKED:-}" ] && return 0
  local p ef
  p=$(get_env PORT)
  [ -n "$p" ] || p=$(sed -n 's/^Environment=PORT=//p' "$UNIT" | tail -n1)
  if [ -z "$p" ]; then
    while IFS= read -r ef; do
      ef="${ef#-}"
      [ -n "$ef" ] && [ -f "$ef" ] || continue
      p=$(sed -n 's/^PORT=//p' "$ef" | tail -n1)
      [ -n "$p" ] && break
    done < <(sed -n 's/^EnvironmentFile=//p' "$UNIT") || true
  fi
  p="${p:-8081}"
  HEALTH="http://127.0.0.1:${p}/api/v1/health"
  LOGIN="http://127.0.0.1:${p}/api/v1/auth/login"
  log "本机探测端口 ${p}（取自 unit / 环境文件的 PORT，默认 8081）"
}

# ---------------------------------------------------------------- 环境文件读写
get_env() { # get_env KEY → 值（无则空串）
  local k="$1"
  [ -f "$ENVF" ] || { echo ""; return 0; }
  sed -n "s/^${k}=//p" "$ENVF" | tail -n1
}
set_env() { # set_env KEY VALUE（替换或追加；最终权限 600）
  local k="$1" v="$2" tmp
  tmp=$(mktemp)
  if [ -f "$ENVF" ] && grep -qE "^${k}=" "$ENVF"; then
    sed "s|^${k}=.*|${k}=${v}|" "$ENVF" > "$tmp"
  else
    { [ -f "$ENVF" ] && cat "$ENVF"; } > "$tmp" || true
    printf '%s=%s\n' "$k" "$v" >> "$tmp"
  fi
  install -m 600 "$tmp" "$ENVF"
  rm -f "$tmp"
}

# 把旧 unit 里可能内联的密钥/配置搬到环境文件（只在环境文件缺该项时才搬）
absorb_inline_env() {
  [ -f "$UNIT" ] || return 0
  local k v moved="" ef
  for k in TOKEN_SECRET CODE_SECRET WX_APPID WX_APPSECRET INTERNAL_JOB_TOKEN; do
    v=$(sed -n "s/^Environment=${k}=//p" "$UNIT" | tail -n1)
    [ -n "$v" ] || continue
    if [ -z "$(get_env "$k")" ]; then
      set_env "$k" "$v"
      moved="$moved $k"
    fi
  done
  # 旧 unit 若引用了别的环境文件，也把里面的配置搬过来：否则换 unit 会把它们丢掉
  while IFS= read -r ef; do
    ef="${ef#-}"
    [ -n "$ef" ] || continue
    [ "$ef" = "$ENVF" ] && continue
    if [ ! -f "$ef" ]; then
      warn "旧 unit 引用的环境文件不存在：$ef"
      continue
    fi
    for k in TOKEN_SECRET CODE_SECRET WX_APPID WX_APPSECRET INTERNAL_JOB_TOKEN; do
      [ -z "$(get_env "$k")" ] || continue
      v=$(sed -n "s/^${k}=//p" "$ef" | tail -n1)
      [ -n "$v" ] || continue
      set_env "$k" "$v"
      moved="$moved $k(来自 $ef)"
    done
  done < <(sed -n 's/^EnvironmentFile=//p' "$UNIT") || true
  [ -n "$moved" ] && log "已把旧配置迁移到 $ENVF：$moved"
  return 0
}

ensure_env_file() {
  if [ ! -f "$ENVF" ]; then
    log "创建 $ENVF（随机密钥；权限 600）"
    {
      echo "# 课时签到后端（attendance）环境变量 —— 由 harden-attendance.sh 生成"
      echo "# 本文件含密钥：权限必须 600，且不要提交到代码仓库或打包进部署 tar。"
      echo "# DEV_MODE 不放这里：它只由 systemd unit 的 Environment=DEV_MODE= 决定。"
      echo "TOKEN_SECRET=$(rand_hex32)"
      echo "CODE_SECRET=$(rand_hex32)"
      echo "WX_APPID=wx93424039f392ad42"
      echo "WX_APPSECRET="
    } > "$ENVF"
  else
    log "$ENVF 已存在：仅补齐缺失项，不覆盖已有值"
    [ -n "$(get_env TOKEN_SECRET)" ] || set_env TOKEN_SECRET "$(rand_hex32)"
    [ -n "$(get_env CODE_SECRET)" ]  || set_env CODE_SECRET  "$(rand_hex32)"
    [ -n "$(get_env WX_APPID)" ]     || set_env WX_APPID "wx93424039f392ad42"
  fi
  chmod 600 "$ENVF"
  # 仍是仓库内置兜底值 → 强制替换（这两个默认值公开可查，等于没有密钥）
  local k v
  for k in TOKEN_SECRET CODE_SECRET; do
    v=$(get_env "$k")
    case "$v" in
      ''|dev-token-secret-change-me|dev-code-secret-change-me)
        warn "$k 是默认值/空值 → 生成随机新值"
        set_env "$k" "$(rand_hex32)" ;;
    esac
  done
}

rotate_secrets() {
  [ -f "$ENVF" ] && cp -a "$ENVF" "$ENVF.bak.$STAMP"
  set_env TOKEN_SECRET "$(rand_hex32)"
  set_env CODE_SECRET  "$(rand_hex32)"
  log "TOKEN_SECRET / CODE_SECRET 已重新生成为随机值"
}

# ---------------------------------------------------------------- unit 安装与 DEV_MODE
generate_unit() {
  cat <<'EOF'
[Unit]
Description=Attendance Backend (课时签到后端)
After=network.target

[Service]
WorkingDirectory=/opt/apps/attendance
ExecStart=/usr/bin/node server.js
Restart=always
RestartSec=3
Environment=NODE_ENV=production
Environment=PORT=8081
# 生产安全：DEV_MODE=0 关闭开发模式（不再接受「直接传 openid」的绑定路径）
# DEV_MODE 只在此处维护一处，避免与 env 文件同名变量产生歧义
Environment=DEV_MODE=0
# 密钥 / AppSecret 放在外部文件（权限 600），不进 unit
# 刻意**不加** `-` 前缀：文件缺失时服务启动失败，避免密钥静默回落到代码默认值
EnvironmentFile=/etc/attendance.env

[Install]
WantedBy=multi-user.target
EOF
}

backup_current() {
  mkdir -p "$BACKUP_DIR"
  cp -a "$UNIT" "$BACKUP_DIR/${SERVICE}.service"
  [ -f "$ENVF" ] && cp -a "$ENVF" "$BACKUP_DIR/attendance.env" || true
  log "原配置已备份 → $BACKUP_DIR"
}

install_unit() {
  # 关键：**不整份覆盖**线上 unit。运维可能改过 ExecStart / WorkingDirectory / User / PORT
  # （Nginx 反代就是按 PORT 转发的），覆盖会把服务改到别的端口，等于线上中断。
  # 因此只做最小加固：去掉内联密钥、补 NODE_ENV=production 与 EnvironmentFile。
  if [ ! -f "$UNIT" ]; then
    local src="$SCRIPT_DIR/${SERVICE}.service"
    if [ -f "$src" ]; then
      install -m 644 "$src" "$UNIT"
      log "本机没有 unit → 用随包模板新建（$src）"
    else
      generate_unit > "$UNIT"
      chmod 644 "$UNIT"
      log "本机没有 unit → 用脚本内置模板新建"
    fi
    return 0
  fi

  log "原地加固 unit（保留原有 ExecStart / WorkingDirectory / User / PORT 等设置）"
  echo "  加固前的关键行（便于核对差异）："
  grep -E '^(WorkingDirectory|ExecStart|User|Group|Environment=|EnvironmentFile=)' "$UNIT" | sed 's/^/    /' || true

  local tmp
  tmp=$(mktemp)
  grep -vE '^Environment=(TOKEN_SECRET|CODE_SECRET|WX_APPID|WX_APPSECRET|INTERNAL_JOB_TOKEN)=' "$UNIT" > "$tmp" || true
  install -m 644 "$tmp" "$UNIT"
  rm -f "$tmp"

  unit_add_line "Environment=NODE_ENV=production"
  unit_add_line "EnvironmentFile=$ENVF"
  log "已加固 unit：内联密钥已移除，EnvironmentFile=$ENVF 已就位（unit 已备份）"
}

# 在 [Service] 段内补一行（已存在则不动）；用 awk 避免路径里的 / 与 sed 冲突
unit_add_line() {
  local line="$1" tmp
  grep -qF -- "$line" "$UNIT" && return 0
  tmp=$(mktemp)
  awk -v line="$line" '
    /^\[Install\]/ && !ins { print line; ins=1 }
    { print }
    END { if (!ins) print line }
  ' "$UNIT" > "$tmp"
  install -m 644 "$tmp" "$UNIT"
  rm -f "$tmp"
  return 0
}

set_dev_mode() { # set_dev_mode 0|1
  local v="$1"
  if grep -qE '^Environment=DEV_MODE=' "$UNIT"; then
    sed -i "s|^Environment=DEV_MODE=.*|Environment=DEV_MODE=${v}|" "$UNIT"
    log "unit 已改写 Environment=DEV_MODE=${v}"
  else
    unit_add_line "Environment=DEV_MODE=${v}"
    log "unit 已补上 Environment=DEV_MODE=${v}"
  fi
}

# ---------------------------------------------------------------- 服务与运行时观测
restart_service() {
  systemctl daemon-reload
  systemctl restart "$SERVICE"
  sleep 3
  if ! systemctl is-active --quiet "$SERVICE"; then
    journalctl -u "$SERVICE" -n 40 --no-pager || true
    warn "$SERVICE 启动失败（常见原因：$ENVF 不存在或权限不对）"
    return 1
  fi
  log "$SERVICE 已重启并处于 active"
  return 0
}

health_json() { curl -sS --max-time 10 "$HEALTH" 2>/dev/null || true; }
health_devmode() { health_json | sed -n 's/.*"devMode":\([a-z]*\).*/\1/p' | head -n1; }

wait_devmode() { # wait_devmode true|false
  local want="$1" i got
  for i in $(seq 1 15); do
    got=$(health_devmode)
    [ "$got" = "$want" ] && { log "健康检查确认 devMode=${got}"; return 0; }
    sleep 1
  done
  warn "15 秒内未变为 devMode=${want}（当前 '${got:-无响应}'）"
  return 1
}

runtime_env() { # 打印进程真实生效的关键变量（值已脱敏）
  local pid v
  pid=$(systemctl show -p MainPID --value "$SERVICE" 2>/dev/null || echo 0)
  if [ -z "${pid:-}" ] || [ "${pid:-0}" = "0" ]; then
    warn "服务未运行，读不到运行时环境"
    return 0
  fi
  echo "  进程 $pid 实际生效的配置："
  for k in DEV_MODE NODE_ENV TOKEN_SECRET CODE_SECRET WX_APPID WX_APPSECRET; do
    v=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n "s/^${k}=//p" | head -n1 || true)
    printf '    %-13s = %s\n' "$k" "$(mask "$v")"
    if [ "$k" = "TOKEN_SECRET" ] && [ "$v" = "dev-token-secret-change-me" ]; then
      warn "TOKEN_SECRET 仍是仓库默认值：任何知道该默认值的人都能伪造登录令牌！"
    fi
  done
  return 0
}

# ---------------------------------------------------------------- 微信配置探测（只读、无副作用）
probe_wx() {
  local out
  # 注意：微信配置错误时后端返回 HTTP 502，**不能**加 curl -f（-f 会把 502 的响应体丢掉，
  # 于是「配置正确」也会被误判成失败并触发回滚）。
  out=$(curl -sS --max-time 15 -X POST "$LOGIN" \
    -H 'Content-Type: application/json' \
    -d '{"code":"harden-probe-invalid-code"}' 2>/dev/null || true)
  if [ -z "$out" ]; then
    warn "微信探测失败：/auth/login 无响应（服务没起来？或探测端口不对）"
    return 1
  fi
  case "$out" in
    *40029*) log "微信探测通过：AppID/AppSecret 可用（微信返回 code 无效 40029，属预期）"; return 0 ;;
    *WX_APPID*) warn "微信探测不通过：服务端没读到 WX_APPID/WX_APPSECRET → 切生产会让小程序无法登录"; return 1 ;;
    *40013*) warn "微信探测不通过：AppID 无效（40013）"; return 1 ;;
    *40125*|*appsecret*) warn "微信探测不通过：AppSecret 无效（40125）"; return 1 ;;
    *) warn "微信探测结果无法判定，请人工确认：$(echo "$out" | head -c 220)"; return 1 ;;
  esac
}

require_wx_config() {
  local appid secret
  appid=$(get_env WX_APPID)
  secret=$(get_env WX_APPSECRET)
  [ -n "$appid" ] || die "prod 阶段需要 WX_APPID（当前为空）"
  case "$appid" in wx*) ;; *) die "WX_APPID 格式异常：$appid（应以 wx 开头）" ;; esac
  [ -n "$secret" ] || die "WX_APPSECRET 为空。请先取到 wx93424039f392ad42 的 AppSecret，写入 $ENVF 后重跑：
      sudo sed -i 's|^WX_APPSECRET=.*|WX_APPSECRET=你的AppSecret|' $ENVF
      sudo bash $0 prod"
  case "$secret" in your*|YOUR*|xxx*|XXX*|TODO*|占位*) die "WX_APPSECRET 仍是占位符" ;; esac
  [ "${#secret}" -ge 16 ] || die "WX_APPSECRET 长度异常（${#secret} 位，通常 32 位）"
  log "已读取 WX_APPID=$appid · WX_APPSECRET=$(mask "$secret")"
}

# ---------------------------------------------------------------- 各阶段
do_status() {
  log "服务状态：$(systemctl is-active "$SERVICE" 2>/dev/null || true)"
  resolve_endpoints
  runtime_env
  local dm; dm=$(health_devmode)
  printf '  健康检查 devMode = %s\n' "${dm:-无响应}"
  echo "  环境文件 $ENVF："
  if [ -f "$ENVF" ]; then
    stat -c '    %n  权限=%a  属主=%U' "$ENVF" 2>/dev/null || ls -l "$ENVF"
    local k
    for k in TOKEN_SECRET CODE_SECRET WX_APPID WX_APPSECRET; do
      printf '    %-13s = %s\n' "$k" "$(mask "$(get_env "$k")")"
    done
  else
    warn "  不存在：密钥仍在用代码兜底值（等于没有密钥）"
  fi
  echo "  unit 中的 DEV_MODE：$(grep -E '^Environment=DEV_MODE=' "$UNIT" || echo 未设置)"
  echo
  echo "  下一步："
  [ "${dm:-}" = "false" ] || echo "    · sudo bash $0 seal     （先轮换密钥，不需要 AppSecret）"
  [ "${dm:-}" = "false" ] || echo "    · 填好 WX_APPSECRET 后：sudo bash $0 prod"
  echo "    · sudo bash rotate-web-passwords.sh（改掉 123456 弱口令）"
  echo "    · 在本地：node tools/verify-hardening.js --base http://8.138.41.74"
}

do_seal() {
  log "阶段 seal：轮换密钥（DEV_MODE 保持原值，不影响绑定/登录路径）"
  resolve_endpoints
  absorb_inline_env
  ensure_env_file
  rotate_secrets
  backup_current
  install_unit
  set_dev_mode 1
  restart_service || die "$SERVICE 启动失败（密钥已轮换、unit 已加固，配置都在；修好 $ENVF 后重跑 bash $0 seal）"
  wait_devmode true || warn "DEV_MODE 预期仍为 1；若显示 false 且未配置 AppSecret，会导致小程序登录失败，请立即 bash $0 rollback"
  runtime_env
  cat <<EOF

  密钥已轮换完毕。副作用：
    · 此前签发的所有登录令牌立即失效，用户重新进入小程序会自动重新登录；
    · 已绑定的工号/学号、历史课时数据、审计链不受影响。
  下一步（需要 AppSecret）：
    1) sudo sed -i 's|^WX_APPSECRET=.*|WX_APPSECRET=你的AppSecret|' $ENVF
    2) sudo bash $0 prod
    3) sudo bash rotate-web-passwords.sh
EOF
}

do_secrets() {
  log "阶段 secrets：只重新生成 TOKEN_SECRET / CODE_SECRET"
  resolve_endpoints
  absorb_inline_env
  ensure_env_file
  rotate_secrets
  restart_service || die "$SERVICE 启动失败（新密钥已写入 $ENVF；请查 journalctl -u $SERVICE -n 40）"
  runtime_env
}

do_prod() {
  log "阶段 prod：切 DEV_MODE=0（生产模式）"
  resolve_endpoints
  absorb_inline_env
  ensure_env_file
  require_wx_config
  backup_current
  install_unit
  set_dev_mode 0
  if ! restart_service; then
    warn "切生产后服务起不来 → 立刻回滚 DEV_MODE=1（不能让小程序一直挂着）"
    set_dev_mode 1
    restart_service || true
    wait_devmode true || true
    die "已回滚到 DEV_MODE=1。请查 journalctl -u $SERVICE -n 40（多半是 $ENVF 内容/权限），修好后重跑 bash $0 prod"
  fi

  if ! wait_devmode false; then
    warn "未生效 → 自动回滚到 DEV_MODE=1"
    set_dev_mode 1; restart_service || true; wait_devmode true || true
    journalctl -u "$SERVICE" -n 30 --no-pager || true
    die "切生产失败，已回滚。请检查 $ENVF 的 WX_APPID/WX_APPSECRET"
  fi

  if ! probe_wx; then
    warn "微信接口不可用 → 自动回滚到 DEV_MODE=1（否则小程序将无法登录）"
    set_dev_mode 1; restart_service || true; wait_devmode true || true
    cat <<EOF

  已回滚。请到微信公众平台核对 wx93424039f392ad42 的 AppSecret 后重跑：
    sudo sed -i 's|^WX_APPSECRET=.*|WX_APPSECRET=新AppSecret|' $ENVF
    sudo bash $0 prod
EOF
    exit 1
  fi

  runtime_env
  cat <<EOF

  已切换到生产模式（DEV_MODE=0）。此后：
    · /auth/bind 必须携带 /auth/login 下发的 bindTicket，直传 openid 会被 40101 拒绝；
    · 不再把登录令牌落盘到 data/dev-login-tokens.json。
  验收（在本地电脑执行）：
    node tools/verify-hardening.js --base http://8.138.41.74
  应急回滚（1 条命令，密钥不回滚）：
    sudo bash $0 rollback
EOF
}

do_rollback() {
  warn "应急回滚：DEV_MODE=1（恢复开发模式，便于继续联调）"
  resolve_endpoints
  backup_current
  set_dev_mode 1
  restart_service || warn "重启未成功，请手工排查：journalctl -u $SERVICE -n 40"
  wait_devmode true || warn "健康检查未确认 devMode=true，请看 journalctl -u $SERVICE -n 40"
  runtime_env
  echo "  unit 备份目录：$BACKUP_DIR（含回滚前的 unit 与环境文件）"
}

# ---------------------------------------------------------------- 分发（HARDEN_LIB_ONLY=1 时只加载函数，供离线测试）
if [ "${HARDEN_LIB_ONLY:-0}" = "1" ]; then
  return 0 2>/dev/null || true
fi

preflight
case "$STAGE" in
  status)   do_status ;;
  seal)     do_seal ;;
  secrets)  do_secrets ;;
  prod)     do_prod ;;
  rollback) do_rollback ;;
  *)        die "未知阶段：$STAGE（可用：status | seal | secrets | prod | rollback）" ;;
esac
