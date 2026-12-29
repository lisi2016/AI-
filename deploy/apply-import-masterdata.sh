#!/bin/bash
# ============================================================================
# 方案 A 上线：让「院系 / 教学班」可以在后台「导入中心」维护
#
#   在服务器上执行（需要 root）：
#     cd /root && bash apply-import-masterdata.sh status     # 先看现状
#     cd /root && bash apply-import-masterdata.sh apply      # 备份 → 解包 → 重启 → 探活
#     cd /root && bash apply-import-masterdata.sh rollback   # 出事时一键还原
#
#   前置：把 kcsq-import-masterdata-20261011.tar.gz 上传到 /tmp/
#         （包内顶层目录会被 --strip-components=1 剥掉，解到 $APP_DIR）
#
#   本脚本只覆盖 5 个文件，不碰 data/、不碰其它源码、不碰 systemd unit。
#   幂等：重复执行结果一致；每次执行前都会把被覆盖的文件备份到
#         /root/attendance-backup-<时间戳>/
# ============================================================================
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/apps/attendance}"
TARBALL="${TARBALL:-/tmp/kcsq-import-masterdata-20261011.tar.gz}"
SERVICE="${SERVICE:-attendance}"
PORT="${PORT:-}"                 # 留空则从 systemd unit 里现读
DRY_RUN="${DRY_RUN:-0}"          # DRY_RUN=1 时只解包+校验，不重启、不 curl
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_ROOT="${BACKUP_ROOT:-/root}"
BACKUP_DIR="$BACKUP_ROOT/attendance-backup-$STAMP"
# 同一秒内重复执行也不覆盖上一次的备份
_n=1; while [ -e "$BACKUP_DIR" ]; do _n=$((_n + 1)); BACKUP_DIR="$BACKUP_ROOT/attendance-backup-$STAMP-$_n"; done

# 本方案改动的文件（备份/还原/校验都以这份清单为准）
FILES="src/io.js
src/routes/admin.routes.js
src/routes/index.js
public/admin/js/pages/import.js
tools/import-masterdata-test.js"

TARBALL_SHA256_EXPECT="68967119dfe9ccddea1c15eda19c128ddd4b8290f13f2dba1c1c527084e01cf8"
# 允许覆盖（重新打包 / 离线自测时用）
EXPECT_SHA256="${EXPECT_SHA256:-$TARBALL_SHA256_EXPECT}"

c_ok()   { printf '  \033[32m[OK]\033[0m %s\n'   "$*"; }
c_warn() { printf '  \033[33m[!!]\033[0m %s\n'   "$*"; }
c_bad()  { printf '  \033[31m[FAIL]\033[0m %s\n' "$*"; }
die()    { c_bad "$*"; exit 1; }
hr()     { echo "----------------------------------------------------------------"; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v openssl  >/dev/null 2>&1; then openssl dgst -sha256 "$1" | awk '{print $NF}'
  else echo ''; fi
}

detect_port() {
  local p="$PORT"
  if [ -z "$p" ] && command -v systemctl >/dev/null 2>&1; then
    p="$(systemctl show -p Environment "$SERVICE" 2>/dev/null | tr ' ' '\n' | grep -E '^PORT=' | head -1 | cut -d= -f2- || true)"
    [ -z "$p" ] && p="$(systemctl cat "$SERVICE" 2>/dev/null | grep -oE 'PORT=[0-9]+' | head -1 | cut -d= -f2 || true)"
  fi
  [ -z "$p" ] && p=8081
  echo "$p"
}

# ---------------------------------------------------------------------------
cmd_status() {
  hr; echo "现状检查"; hr
  echo "APP_DIR   = $APP_DIR"
  echo "TARBALL   = $TARBALL"
  echo "SERVICE   = $SERVICE"
  echo "PORT      = $(detect_port)"

  if command -v systemctl >/dev/null 2>&1; then
    echo -n "服务状态  = "; systemctl is-active "$SERVICE" 2>/dev/null || echo "(未安装 systemd unit)"
  fi

  if [ -d "$APP_DIR" ]; then
    c_ok "$APP_DIR 存在"
  else
    c_bad "$APP_DIR 不存在 —— 确认部署路径"
  fi

  # 关键：线上 io.js 里 IMPORT_TYPES 是否已含 depts/classes
  local io="$APP_DIR/src/io.js" p
  if [ -f "$io" ]; then
    p="$(grep -oE "IMPORT_TYPES *= *\[[^]]*\]" "$io" | head -1 || true)"
    echo "线上 IMPORT_TYPES = ${p:-（没找到，可能不是预期版本）}"
    if grep -q "depts" "$io"; then
      c_warn "线上已经是方案 A 版本（或已部分更新）—— 重复执行 apply 是安全的"
    else
      c_ok "线上还是旧的 4 类型版本 → 需要 apply"
    fi
  else
    c_bad "$APP_DIR/src/io.js 不存在"
  fi

  if [ -f "$TARBALL" ]; then
    local got; got="$(sha256_of "$TARBALL")"
    c_ok "补丁包存在：$(wc -c <"$TARBALL") 字节  sha256=$got"
    if [ -n "$got" ] && [ "$got" != "$EXPECT_SHA256" ]; then
      c_bad "sha256 与本方案打包时的记录不一致（记录值 $EXPECT_SHA256）"
    fi
    echo "--- 包内文件 ---"; tar -tzf "$TARBALL"
  else
    c_bad "补丁包不在 $TARBALL（先上传）"
  fi

  echo "--- 备份目录 ---"
  ls -1d "$BACKUP_ROOT"/attendance-backup-* 2>/dev/null || echo "  (还没有备份)"
  hr
}

cmd_apply() {
  hr; echo "开始更新（方案 A：院系 / 教学班纳入导入中心）"; hr

  [ -f "$TARBALL" ] || die "补丁包不存在：$TARBALL"
  [ -d "$APP_DIR" ] || die "应用目录不存在：$APP_DIR"

  local got; got="$(sha256_of "$TARBALL")"
  if [ -n "$got" ] && [ "$got" != "$EXPECT_SHA256" ]; then
    die "补丁包 sha256 不符：期望 $EXPECT_SHA256，实际 $got"
  fi

  # ---- 1) 备份将被覆盖的文件 ----
  mkdir -p "$BACKUP_DIR"
  local f missing=0
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ -f "$APP_DIR/$f" ]; then
      mkdir -p "$BACKUP_DIR/$(dirname "$f")"
      cp -p "$APP_DIR/$f" "$BACKUP_DIR/$f"
    else
      c_warn "线上没有 $f（新增文件，无需备份）"
      missing=$((missing + 1))
    fi
  done <<EOF
$FILES
EOF
  c_ok "已备份到 $BACKUP_DIR（缺失 $missing 个待新增文件）"
  echo "$STAMP" > "$BACKUP_DIR/.stamp"

  # ---- 2) 解包 ----
  tar -xzf "$TARBALL" -C "$APP_DIR" --strip-components=1
  c_ok "已解包到 $APP_DIR"

  # ---- 3) 校验新能力已就位 ----
  local io="$APP_DIR/src/io.js" ar="$APP_DIR/src/routes/admin.routes.js" ui="$APP_DIR/public/admin/js/pages/import.js"
  grep -q "IMPORT_TYPES" "$io"                        || { rollback_internal "$BACKUP_DIR"; die "io.js 校验失败（IMPORT_TYPES 缺失）"; }
  grep -q "depts" "$io"                               || { rollback_internal "$BACKUP_DIR"; die "io.js 校验失败（depts 未纳入）"; }
  grep -q "resolveMaster" "$io"                       || { rollback_internal "$BACKUP_DIR"; die "io.js 校验失败（缺少 resolveMaster）"; }
  grep -q "nextMasterId" "$io"                        || { rollback_internal "$BACKUP_DIR"; die "io.js 校验失败（缺少 nextMasterId）"; }
  # 注意：路由里的类型清单来自 io.IMPORT_TYPES.join('|')，所以这里查 IMPORT_TYPES 而不是字面量 depts
  grep -q "导入类型仅支持" "$ar"                       || { rollback_internal "$BACKUP_DIR"; die "admin.routes.js 校验失败（缺类型错误文案）"; }
  grep -q "io.IMPORT_TYPES" "$ar"                     || { rollback_internal "$BACKUP_DIR"; die "admin.routes.js 校验失败（类型白名单未就位）"; }
  grep -q "import/precheck" "$ar"                     || { rollback_internal "$BACKUP_DIR"; die "admin.routes.js 校验失败（缺 precheck 路由）"; }
  grep -q "导出当前数据" "$ui"                         || { rollback_internal "$BACKUP_DIR"; die "import.js 校验失败（缺「导出当前数据」按钮）"; }
  grep -q "depts" "$ui"                               || { rollback_internal "$BACKUP_DIR"; die "import.js 校验失败（缺院系页签）"; }
  c_ok "新能力标记全部就位（6 类型 / precheck / resolveMaster / 导出当前数据）"

  # ---- 4) 语法检查（有 node 才做）----
  if command -v node >/dev/null 2>&1; then
    local nv; nv="$(node -v 2>/dev/null || echo '?')"
    for f in src/io.js src/routes/admin.routes.js src/routes/index.js public/admin/js/pages/import.js tools/import-masterdata-test.js; do
      node --check "$APP_DIR/$f" >/dev/null 2>&1 || { rollback_internal "$BACKUP_DIR"; die "node --check 失败：$f"; }
    done
    c_ok "node --check 通过（node $nv）"
  else
    c_warn "PATH 里没有 node，跳过语法检查（不影响重启后的功能验证）"
  fi

  # ---- 5) 重启 + 探活 ----
  if [ "$DRY_RUN" = "1" ]; then
    c_warn "DRY_RUN=1：跳过 systemctl restart 与探活"
    hr; echo "回滚命令： bash $0 rollback $BACKUP_DIR"; hr
    return 0
  fi

  command -v systemctl >/dev/null 2>&1 || die "没有 systemctl，无法重启（请手工重启后核对）"
  systemctl restart "$SERVICE"
  sleep 5
  local st; st="$(systemctl is-active "$SERVICE" 2>/dev/null || true)"
  if [ "$st" != "active" ]; then
    c_bad "服务未起来（is-active=$st）→ 自动回滚"
    rollback_internal "$BACKUP_DIR"
    systemctl restart "$SERVICE" || true
    sleep 3
    echo -n "回滚后服务状态 = "; systemctl is-active "$SERVICE" || true
    die "已回滚到更新前版本，请看 journalctl -u $SERVICE -n 50"
  fi
  c_ok "服务已重启（active）"

  local port; port="$(detect_port)"
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/api/v1/health" || true)"
  [ "$code" = "200" ] && c_ok "本机 /api/v1/health = 200（port $port）" || c_bad "本机 /api/v1/health = ${code:-连不上}（port $port）"

  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/admin/" || true)"
  [ "$code" = "200" ] && c_ok "本机 /admin/ = 200" || c_warn "本机 /admin/ = ${code:-连不上}"

  echo "--- 启动日志尾部 ---"
  journalctl -u "$SERVICE" -n 10 --no-pager 2>/dev/null || true

  hr
  echo "完成。请用浏览器强刷（Ctrl+F5）打开 http://8.138.41.74/admin/ →「数据」→「导入中心」，"
  echo "应当能看到最左边两个页签「院系」「教学班」，且有「导出当前数据（含 ID）」按钮。"
  echo "出问题就回滚： bash $0 rollback $BACKUP_DIR"
  hr
}

rollback_internal() {
  local dir="$1" f
  c_warn "正在回滚（$dir）…"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ -f "$dir/$f" ]; then
      mkdir -p "$APP_DIR/$(dirname "$f")"
      cp -p "$dir/$f" "$APP_DIR/$f"
    else
      rm -f "$APP_DIR/$f"
    fi
  done <<EOF
$FILES
EOF
  c_ok "文件已还原"
}

cmd_rollback() {
  local dir="${1:-}"
  if [ -z "$dir" ]; then dir="$(ls -1d "$BACKUP_ROOT"/attendance-backup-* 2>/dev/null | sort | tail -1 || true)"; fi
  [ -n "$dir" ] && [ -d "$dir" ] || die "找不到备份目录（用法：bash $0 rollback /root/attendance-backup-XXXX）"
  hr; echo "回滚到：$dir"; hr
  rollback_internal "$dir"
  if [ "$DRY_RUN" = "1" ]; then c_warn "DRY_RUN=1：跳过重启"; hr; return 0; fi
  command -v systemctl >/dev/null 2>&1 && { systemctl restart "$SERVICE"; sleep 4; echo -n "服务状态 = "; systemctl is-active "$SERVICE" || true; }
  hr
}

case "${1:-status}" in
  status)   cmd_status ;;
  apply)    cmd_apply ;;
  rollback) cmd_rollback "${2:-}" ;;
  *) echo "用法：bash $0 {status|apply|rollback [备份目录]}"; exit 2 ;;
esac
