# Handoff — 课时签到微信小程序 · 全量测试 + 真机就绪 — 2026-10-14

> 完整过程记录见 `docs/miniapp/会话记录-2026-10-14.md`；人类可读交接见 `docs/miniapp/会话交接.md`。

- **State:** 小程序端全部测试层 **470 通过 / 0 失败**
  （L1 92 + L2 136/138/65 + L3 24 + L4 15）；**线上后端 L3 另跑一次 27/0**。
  L4 UI 自动化从「阻塞」→「全绿」；L2 的 4 条失效断言已修复并新增 4 条。
  **真机测试已就绪（预览二维码已生成，走查未执行）；备案 HTTPS 域名仍无（真机测试不需要）。**
- **Landed/committed:** **无提交**。改动均为工作区文件（1 个 tracked 修改 + 未跟踪文件更新）。
- **Branches/PRs:** `main`；无分支、无 PR。
- **CI:** 无 CI 配置。
- **Blockers:** 无。

## 本轮改动文件

| 文件 | 说明 |
|---|---|
| `tools/miniapp-ui-e2e.js` | 重写启动方式（弃用 automator.launch）+ 就绪等待/切页重试 + MP-UI-05 修正与增强 |
| `tools/miniapp-session-selftest.js` | 40901 用例重写为「复用 + toast」；新增「已确认课时必须弹窗」4 条（+34/-9） |
| `docs/miniapp/小程序测试文档.md` | 实测数字全量更新；7.2「已修复」；7.3 记载真根因；S9/第八节同步；**新增 3.4 真机测试节** |
| `docs/miniapp/会话交接.md` | 加入第 3/4 轮记录与最新环境状态 |
| `docs/miniapp/会话记录-2026-10-14.md` | 本次会话完整过程记录（时间线 / 根因 / 命令 / 遗留） |
| `tools/screenshots/preview-qr.png` + `preview-info.json` | 真机预览二维码与包体积（由 `cli preview` 生成） |

## 关键技术结论（勿重走）

1. **`Failed to launch wechat web devTools ... cliPath` 的真根因不是服务端口**（端口开了照样报）：
   `miniprogram-automator@0.12.1` 的 `launch()` 不带 shell 直接 `spawn(cli.bat, …)`；
   Node ≥ 18.20.2 / 20.12.2（CVE-2024-27980 修复）在 Windows 下同步抛 `EINVAL`。
   正解 = 自行 `spawn(cmd, { shell: true })` 启动 `cli auto --project <p> --auto-port 9420`，
   再 `automator.connect({ wsEndpoint: 'ws://127.0.0.1:9420' })`。
   已内置到 `tools/miniapp-ui-e2e.js`（含端口复用探测、进程树清理）。
2. **冷启动要等首次编译**：端口就绪 ≠ 页面就绪；过早 `reLaunch` 抛
   `Cannot destructure property 'rawPath' of 't.getPageMetaByWebviewId(...)' as it is null`。
   必须先轮询 `currentPage()` 直到拿到 page.path（≤90s），关键切页带重试。
3. **`MiniProgram.close()` 会发 `Tool.close`**：跑完自动关闭 IDE 项目窗口（正常）。
   脚本退出后会 `taskkill /T` 清理自己启动的 cli 进程树；下次运行自动重新 `cli auto`。
4. **元素查询要求目标页在页面栈顶**：`switchTab` 后对旧页面 `$$()` 会报
   `page is not on top of page stack`；先切回目标页再查。
5. L2 构造「已确认课时重复发起」的可靠路径：
   `api.createSession` → `loginAs('teacher', mockData.teacher)` → `api.confirmSession(id, { code })`
   → `loginAs('cadre', …)` → 再 `presentCode` → 40901 + 42201 → 弹窗分支。
6. **真机测试不需要备案域名**：调试模式跳过域名/协议校验，可直连 `http://8.138.41.74`；
   只有体验版/正式版才需要「域名 + ICP 备案 + HTTPS + 公众平台配置服务器域名」。

## Environment side effects（需知悉）

- **本地后端运行中**：`http://127.0.0.1:8081`（本轮重启；数据 = 复位后的种子 + 2 条探针绑定）。
- **探针绑定 2 条**（为跑 L3 写入）：`probe-fixed-cadre-02` → `2025030117` 张一鸣（班干部）；
  `probe-fixed-teacher-01` → `2010032` 唐瑞明（教师）。
  若 reset 后需重跑 L3，用 DEV_MODE 的 `POST /auth/login`（code）→ `POST /auth/bind`（role/no/realName/openid/bindTicket）重建。
- **线上后端 `http://8.138.41.74` 也已绑定同 2 条探针**（经用户授权，2026-10-14）：
  L3 打线上 **27/0**。如需回退：登录态调 `POST /auth/unbind`，或在服务器上跑 `node tools/clear-dev-bindings.js`。
  线上数据画像（当时）：users=10、classes=2、classCourses=**1**、periodRecords=19、审计链 ok。
- **微信开发者工具**已扫码登录且服务端口已开（一次性 GUI 操作，2026-10-14 完成）。
- **真机预览二维码**：`tools/screenshots/preview-qr.png`（约 25 分钟有效；重新生成见下方命令）。
- **上一轮事故仍在**：`backend/tools/_rc-probe.js` / `_rc-probe2.js` / `_rc-probe3.js`
  内容被上一轮会话覆盖，未被 git 跟踪、原内容不可恢复。

## 常用命令

```powershell
# 全量回归（本地）
npm run test:miniapp          # L1（92/0）
npm run test:miniapp-auth     # L2（136/0）
npm run test:miniapp-session  # L2（138/0）
npm run test:miniapp-unbind   # L2（65/0）
$env:KCSQ_API_BASE='http://127.0.0.1:8081'; npm run test:miniapp-live   # L3（24/0）
npm run test:miniapp-ui       # L4（15/0，自动启停自动化会话）

# 线上只读联调（需线上已绑探针）
$env:KCSQ_API_BASE='http://8.138.41.74'; npm run test:miniapp-live     # L3（27/0）

# 真机预览二维码（约 25 分钟有效）
& "D:\Program Files (x86)\Tencent\微信web开发者工具\cli.bat" preview `
  --project ".\miniprogram" --qr-format image --qr-output ".\tools\screenshots\preview-qr.png"
```

## Next steps

- **L5 真机走查（就绪待执行）**：手机微信扫 `tools/screenshots/preview-qr.png`（微信号需在该小程序的开发者/体验成员名单内）
  → 右上角「…」→ 开发调试 → **打开调试** → 用白名单账号绑定 → 走查。
  注意：线上当天（周三）无课，首页会是空态；要完整走「出示二维码 → 确认」链路，需先在「我的课程」新增一门当天有课的课程。
- **L4 点击级交互**未覆盖（现为冒烟级：启动 / 路由 / 数据渲染 / 首屏语义）；如需扩展，需在模拟器用真实账号登录。
- **体验版/正式版**才需要备案域名（域名 + ICP 备案 1–3 周 + 免费证书 + nginx 443 + 公众平台配置服务器域名）。
- 若要留档：把全部测试工具链与文档一并 commit（工作区含 1 个 tracked 修改 + 若干未跟踪文件）。
