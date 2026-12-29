#!/bin/bash
# ============================================================================
# 离线自测：apply-import-masterdata.sh 的 备份 / 解包 / 标记校验 / 回滚 逻辑
#
#   本机跑（不会碰任何真实环境、不需要 root、不需要 systemd）：
#     bash deploy/tests/import-masterdata-apply-test.sh
#
#   做法：在 $TMPDIR 下搭一个「旧版本的假 /opt/apps/attendance」，
#         用它跑 status / apply(DRY_RUN=1) / rollback，逐项断言。
#   注意：DRY_RUN=1 会跳过 systemctl 与 curl，因此本测试只覆盖文件层逻辑。
# ============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DEPLOY="$(cd "$HERE/.." && pwd)"
SCRIPT="$DEPLOY/apply-import-masterdata.sh"
TARBALL="$DEPLOY/kcsq-import-masterdata-20261011.tar.gz"

# 只留没有 node 的 PATH：让脚本走「跳过语法检查」分支（node --check 由 pwsh 侧单独验）
SAFE_PATH="/usr/bin:/bin"

FILES="src/io.js
src/routes/admin.routes.js
src/routes/index.js
public/admin/js/pages/import.js
tools/import-masterdata-test.js"

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
no()  { FAIL=$((FAIL + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1（期望 [$3]，实际 [$2]）"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else no "$1（输出里没有：$3）"; fi; }
not_has() { if printf '%s' "$2" | grep -qF -- "$3"; then no "$1（不该出现：$3）"; else ok "$1"; fi; }
sec() { printf '\n== %s ==\n' "$*"; }

[ -f "$SCRIPT" ]  || { echo "缺脚本：$SCRIPT"; exit 1; }
[ -f "$TARBALL" ] || { echo "缺补丁包：$TARBALL"; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/kcsq-apply-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

APP="$WORK/app"
BK="$WORK/backup"
REF="$WORK/ref"
mkdir -p "$APP/src/routes" "$APP/public/admin/js/pages" "$APP/tools" "$APP/data" "$BK" "$REF"

# ---- 造假：旧版本（4 类型、无 resolveMaster、无 tools 测试脚本）----
printf "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];\n" > "$APP/src/io.js"
printf '// old admin routes\n' > "$APP/src/routes/admin.routes.js"
printf '// old routes index\n' > "$APP/src/routes/index.js"
printf '// old import page\n' > "$APP/public/admin/js/pages/import.js"
printf '[{"id":"D00000001","name":"护理学院"}]\n' > "$APP/data/depts.json"
rm -f "$APP/tools/import-masterdata-test.js"

run() { # run <命令> [额外环境变量...]
  local cmd="$1"; shift
  env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$TARBALL" BACKUP_ROOT="$BK" DRY_RUN=1 "$@" bash "$SCRIPT" "$cmd" 2>&1
}

# ===========================================================================
sec "1) status：识别旧版本"
out="$(run status)"; rc=$?
chk "status 退出码" "$rc" 0
has "指出线上缺 depts" "$out" "需要 apply"
has "列出包内文件" "$out" "attendance/src/io.js"
has "打印线上 IMPORT_TYPES" "$out" "IMPORT_TYPES = ['tasks','students','whitelist','cadres']"
has "校验补丁包 sha256" "$out" "sha256="

# ===========================================================================
sec "2) apply（DRY_RUN）：解包 + 标记校验 + 备份"
out="$(run apply)"; rc=$?
chk "apply 退出码" "$rc" 0
has "备份已生成" "$out" "已备份到"
has "标记校验通过" "$out" "新能力标记全部就位"
has "跳过 node 检查提示" "$out" "跳过语法检查"
has "提示回滚命令" "$out" "rollback"

tar -xzf "$TARBALL" -C "$REF" --strip-components=1
while IFS= read -r f; do
  [ -z "$f" ] && continue
  chk "内容与补丁包逐字节一致：$f" "$(sha256sum "$APP/$f" | cut -d' ' -f1)" "$(sha256sum "$REF/$f" | cut -d' ' -f1)"
done <<EOF
$FILES
EOF

has "io.js 已含 resolveMaster" "$(cat "$APP/src/io.js")" "resolveMaster"
has "io.js 已含 depts" "$(cat "$APP/src/io.js")" "depts"
chk "data/ 没被动过" "$(cat "$APP/data/depts.json")" '[{"id":"D00000001","name":"护理学院"}]'

BK1="$(ls -1d "$BK"/attendance-backup-* | sort | head -1)"
[ -d "$BK1" ] && ok "备份目录存在：$(basename "$BK1")" || no "备份目录没生成"
chk "备份里的 io.js = 旧版本" "$(cat "$BK1/src/io.js")" "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];"
[ -f "$BK1/tools/import-masterdata-test.js" ] && no "新增文件不该有备份" || ok "新增文件没有旧备份（回滚时会删除）"

# ===========================================================================
sec "3) status：识别新版本"
out="$(run status)"; rc=$?
chk "status 退出码" "$rc" 0
has "指出已是方案 A" "$out" "已经是方案 A 版本"

# ===========================================================================
sec "4) 幂等：再 apply 一次"
out="$(run apply)"; rc=$?
chk "第二次 apply 退出码" "$rc" 0
chk "io.js 仍与补丁包一致" "$(sha256sum "$APP/src/io.js" | cut -d' ' -f1)" "$(sha256sum "$REF/src/io.js" | cut -d' ' -f1)"
nb="$(ls -1d "$BK"/attendance-backup-* | wc -l | tr -d ' ')"
chk "备份目录数（不应覆盖上一个）" "$nb" 2

# ===========================================================================
sec "5) rollback <指定备份>：还原旧文件、删掉新增文件"
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$TARBALL" BACKUP_ROOT="$BK" DRY_RUN=1 bash "$SCRIPT" rollback "$BK1" 2>&1)"; rc=$?
chk "rollback 退出码" "$rc" 0
has "回滚到指定目录" "$out" "$BK1"
chk "io.js 恢复旧内容" "$(cat "$APP/src/io.js")" "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];"
[ -f "$APP/tools/import-masterdata-test.js" ] && no "回滚应删除新增文件" || ok "回滚删除了新增文件"
has "admin.routes.js 也恢复了" "$(cat "$APP/src/routes/admin.routes.js")" "old admin routes"

# ===========================================================================
sec "6) rollback 不带参数：自动取最新备份"
out="$(run apply)"; rc=$?
chk "再装一次（生成第 3 个备份）" "$rc" 0
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$TARBALL" BACKUP_ROOT="$BK" DRY_RUN=1 bash "$SCRIPT" rollback 2>&1)"; rc=$?
chk "无参 rollback 退出码" "$rc" 0
has "报出用了哪个备份" "$out" "回滚到："
chk "io.js 又回到旧内容" "$(cat "$APP/src/io.js")" "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];"

# ===========================================================================
sec "7) 负例：补丁包被篡改 → 拒绝执行"
cp "$TARBALL" "$WORK/bad.tar.gz"; printf 'x' >> "$WORK/bad.tar.gz"
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$WORK/bad.tar.gz" BACKUP_ROOT="$BK" DRY_RUN=1 bash "$SCRIPT" apply 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "篡改包退出码非 0（$rc）" || no "篡改包竟然通过了"
has "给出 sha256 不符" "$out" "sha256 不符"

# ===========================================================================
sec "8) 负例：补丁包不存在 / 应用目录不存在"
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$WORK/nope.tar.gz" BACKUP_ROOT="$BK" DRY_RUN=1 bash "$SCRIPT" apply 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "缺包退出码非 0（$rc）" || no "缺包竟然通过了"
has "提示补丁包不存在" "$out" "补丁包不存在"

out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$WORK/no-such-dir" TARBALL="$TARBALL" BACKUP_ROOT="$BK" DRY_RUN=1 bash "$SCRIPT" apply 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "缺应用目录退出码非 0（$rc）" || no "缺应用目录竟然通过了"
has "提示应用目录不存在" "$out" "应用目录不存在"

sec "9) 负例：rollback 目录不存在"
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" BACKUP_ROOT="$WORK/empty" DRY_RUN=1 bash "$SCRIPT" rollback 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "找不到备份时退出码非 0（$rc）" || no "竟然通过了"
has "提示找不到备份目录" "$out" "找不到备份目录"

# ===========================================================================
sec "10) 最关键的护栏：解包后缺标记 → 必须自动回滚"
NM="$WORK/nm/attendance"
mkdir -p "$NM/src/routes" "$NM/public/admin/js/pages" "$NM/tools"
printf "const IMPORT_TYPES = ['depts','classes'];\n" > "$NM/src/io.js"      # 故意缺 resolveMaster/nextMasterId
printf "导入类型仅支持\nio.IMPORT_TYPES\nimport/precheck\n" > "$NM/src/routes/admin.routes.js"
printf '// x\n' > "$NM/src/routes/index.js"
printf "导出当前数据 depts\n" > "$NM/public/admin/js/pages/import.js"
printf '// x\n' > "$NM/tools/import-masterdata-test.js"
tar -czf "$WORK/nomarker.tar.gz" -C "$WORK/nm" attendance
nmsha="$(sha256sum "$WORK/nomarker.tar.gz" | cut -d' ' -f1)"
printf "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];\n" > "$APP/src/io.js"
printf '[{"id":"D00000001","name":"护理学院"}]\n' > "$APP/data/depts.json"
out="$(env -i PATH="$SAFE_PATH" HOME="$HOME" APP_DIR="$APP" TARBALL="$WORK/nomarker.tar.gz" BACKUP_ROOT="$BK" DRY_RUN=1 EXPECT_SHA256="$nmsha" bash "$SCRIPT" apply 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "缺标记包退出码非 0（$rc）" || no "缺标记包竟然通过了"
has "指出 io.js 校验失败" "$out" "io.js 校验失败"
has "执行了自动回滚" "$out" "正在回滚"
chk "io.js 已还原成导入前内容" "$(cat "$APP/src/io.js")" "const IMPORT_TYPES = ['tasks','students','whitelist','cadres'];"
chk "data/ 依旧没被动过" "$(cat "$APP/data/depts.json")" '[{"id":"D00000001","name":"护理学院"}]'

# ===========================================================================
printf '\n==================================================================\n'
printf '离线自测结果： %d 通过 / %d 失败\n' "$PASS" "$FAIL"
printf '==================================================================\n'
[ "$FAIL" -eq 0 ] || exit 1
