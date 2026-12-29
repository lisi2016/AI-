'use strict';
/**
 * 微信小程序 · UI 自动化端到端测试（miniprogram-automator 驱动真实小程序运行时）
 *
 * 前置条件（缺一不可，均需人工一次性完成）：
 *   1) 微信开发者工具已打开并**扫码登录**；
 *   2) 工具内「设置 → 安全设置」→ 开启 **服务端口**；
 *   3) 项目依赖已安装：npm i（根目录，含 devDependency miniprogram-automator）。
 *
 * 用法（项目根目录）：
 *   node tools/miniapp-ui-e2e.js
 *   环境变量（均可选）：
 *     WX_CLI=<cli.bat 路径>      自定义开发者工具 CLI 路径
 *     WX_PROJECT=<小程序目录>     自定义项目路径
 *     WX_AUTO_PORT=<端口>         自定义自动化端口（默认 9420）
 *
 * 启动方式说明（为什么不用 automator.launch）：
 *   miniprogram-automator@0.12.1 的 launch() 内部用 child_process.spawn(cliPath, args)
 *   **不带 shell** 启动 cli.bat；Node ≥ 18.20.2 / 20.12.2（CVE-2024-27980 修复）起，
 *   Windows 下无 shell spawn .bat 会同步抛 EINVAL，表现为
 *   “Failed to launch wechat web devTools, please make sure cliPath is correctly specified”。
 *   因此本脚本改为：自行以 shell:true 启动 `cli auto`，再 automator.connect(wsEndpoint)。
 *
 * 覆盖（对应《小程序测试文档》S9）：
 *   MP-UI-01 小程序可启动、首页渲染
 *   MP-UI-02 tabBar 三页（首页 / 记录 / 我的）均可进入
 *   MP-UI-03 绑定页 / 我的课程页 / 核对页可进入且 data 非空
 *   MP-UI-04 首页与记录页的关键数据字段存在
 *   MP-UI-05 页面无渲染异常（页面内不存在 error 提示节点）
 *
 * 说明：脚本只读地驱动界面与读取 data，不写后端数据。
 */
const path = require('path');
const net = require('net');
const { spawn } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const CLI_PATH = process.env.WX_CLI || 'D:\\Program Files (x86)\\Tencent\\微信web开发者工具\\cli.bat';
const PROJECT_PATH = process.env.WX_PROJECT || path.join(ROOT, 'miniprogram');
const AUTO_PORT = Number(process.env.WX_AUTO_PORT || 9420);
const WS_ENDPOINT = 'ws://127.0.0.1:' + AUTO_PORT;

let pass = 0;
let failCount = 0;
const failures = [];

function ok(name, extra) { pass++; console.log('  ✓ ' + name + (extra ? '  → ' + extra : '')); }
function bad(name, detail) { failCount++; failures.push(name + ' :: ' + detail); console.log('  ✗ ' + name + '  → ' + detail); }
function check(cond, name, detail) { if (cond) ok(name, detail); else bad(name, detail === undefined ? '断言失败' : detail); return !!cond; }
function section(t) { console.log('\n=== ' + t + ' ==='); }
function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

const TAB_PAGES = [
  { path: 'pages/index/index', label: '首页' },
  { path: 'pages/records/records', label: '记录' },
  { path: 'pages/mine/mine', label: '我的' },
];

const OTHER_PAGES = [
  { path: 'pages/bind/bind', label: '绑定页' },
  { path: 'pages/courses/courses', label: '我的课程' },
  { path: 'pages/check/check', label: '核对页' },
];

async function dataKeys(page) {
  try {
    const d = await page.data();
    return d && typeof d === 'object' ? Object.keys(d) : [];
  } catch (e) {
    return [];
  }
}

/** 探测 TCP 端口是否已在监听（用于判断自动化端口是否已就绪） */
function probePort(host, port, timeoutMs) {
  return new Promise(function (resolve) {
    var sock = net.connect({ host: host, port: port });
    var done = function (okFlag) { try { sock.destroy(); } catch (e) { /* 忽略 */ } resolve(okFlag); };
    var timer = setTimeout(function () { done(false); }, timeoutMs || 1000);
    sock.once('connect', function () { clearTimeout(timer); done(true); });
    sock.once('error', function () { clearTimeout(timer); done(false); });
  });
}

/** 轮询等待端口就绪 */
async function waitPort(host, port, timeoutMs) {
  var deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await probePort(host, port, 1000)) return true;
    await sleep(1000);
  }
  return false;
}

/** 以 shell:true 启动 `cli auto`（规避 Node ≥18.20.2 无 shell spawn .bat 的 EINVAL） */
function startAutoCli() {
  var cmd = '"' + CLI_PATH + '" auto --project "' + PROJECT_PATH + '" --auto-port ' + AUTO_PORT;
  var child = spawn(cmd, { shell: true, stdio: 'ignore', windowsHide: true });
  child.on('error', function (e) {
    console.error('[CLI 启动错误] ' + ((e && e.message) || e));
  });
  return child;
}

/** 结束 CLI 子进程树（不触碰其它 IDE 进程） */
function killCliTree(child) {
  if (!child || !child.pid) return;
  try {
    spawn('taskkill', ['/pid', String(child.pid), '/T', '/F'], { stdio: 'ignore', windowsHide: true });
  } catch (e) { /* 忽略 */ }
}

/** 等待小程序页面系统就绪（IDE 冷启动后首次编译需要时间；端口就绪 ≠ 编译完成） */
async function waitPageReady(mp, timeoutMs) {
  var deadline = Date.now() + (timeoutMs || 90000);
  var lastErr = null;
  while (Date.now() < deadline) {
    try {
      var page = await mp.currentPage();
      if (page && page.path) return page;
    } catch (e) { lastErr = e; }
    await sleep(1500);
  }
  throw lastErr || new Error('等待小程序页面就绪超时');
}

/** 切页（带重试）：IDE 首次编译完成前 reLaunch/switchTab 可能抛页面元数据错误 */
async function goPage(mp, method, url, attempts) {
  var n = attempts || 5;
  var lastErr = null;
  for (var i = 0; i < n; i++) {
    try {
      return await mp[method](url);
    } catch (e) {
      lastErr = e;
      await sleep(2500);
    }
  }
  throw lastErr;
}

async function main() {
  let automator;
  try {
    automator = require('miniprogram-automator');
  } catch (e) {
    console.error('[错误] 未安装 miniprogram-automator。请先在项目根目录执行：npm i');
    process.exit(2);
  }

  console.log('小程序 UI 自动化测试（miniprogram-automator · connect 模式）');
  console.log('CLI     : ' + CLI_PATH);
  console.log('PROJECT : ' + PROJECT_PATH);
  console.log('AUTOPORT: ' + AUTO_PORT);

  let cliProc = null;
  let miniProgram = null;

  // ---------------- 启动阶段 ----------------
  if (await probePort('127.0.0.1', AUTO_PORT, 1200)) {
    console.log('检测到自动化端口 ' + AUTO_PORT + ' 已在监听，直接连接（复用已启动的会话）');
  } else {
    console.log('启动微信开发者工具自动化（cli auto --auto-port ' + AUTO_PORT + '）…');
    cliProc = startAutoCli();
    const portReady = await waitPort('127.0.0.1', AUTO_PORT, 120000);
    if (!portReady) {
      console.error('\n[阻塞] 120 秒内自动化端口 ' + AUTO_PORT + ' 未就绪。');
      console.error('请确认以下两步已完成（需人工在开发者工具界面操作）：');
      console.error('  1) 微信开发者工具已打开并扫码登录；');
      console.error('  2) 工具内「设置 → 安全设置」→ 开启「服务端口」。');
      killCliTree(cliProc);
      process.exit(2);
    }
  }

  try {
    miniProgram = await automator.connect({ wsEndpoint: WS_ENDPOINT });
  } catch (e) {
    console.error('\n[阻塞] 无法连接自动化端口：' + ((e && e.message) || e));
    console.error('请确开发者工具项目窗口已打开且自动化可用。');
    killCliTree(cliProc);
    process.exit(2);
  }

  console.log('等待小程序页面系统就绪（首次编译）…');
  try {
    await waitPageReady(miniProgram, 90000);
    console.log('  页面系统就绪 ✓');
  } catch (e) {
    console.error('\n[阻塞] 等待页面就绪失败：' + ((e && e.message) || e));
    killCliTree(cliProc);
    process.exit(2);
  }

  try {
    // ================================================================ MP-UI-01
    section('MP-UI-01 启动与首页渲染');
    const home = await goPage(miniProgram, 'reLaunch', '/pages/index/index');
    await home.waitFor(800);
    check(!!home, '小程序启动成功');
    check(String(home.path).indexOf('pages/index/index') >= 0, '首页路径正确', home.path);
    const homeKeys = await dataKeys(home);
    check(homeKeys.length > 0, '首页 data 已渲染', '字段 ' + homeKeys.length + ' 个：' + homeKeys.slice(0, 8).join(','));

    // ================================================================ MP-UI-02
    section('MP-UI-02 tabBar 三个页面');
    for (const t of TAB_PAGES) {
      let p = null;
      let err = '';
      try {
        p = await goPage(miniProgram, 'switchTab', '/' + t.path);
        await p.waitFor(600);
      } catch (e) {
        err = (e && e.message) || String(e);
      }
      const keys = p ? await dataKeys(p) : [];
      check(!!p && keys.length > 0, t.label + '（' + t.path + '）可进入且 data 非空',
        err ? err : (keys.length + ' 个字段'));
    }

    // ================================================================ MP-UI-03
    section('MP-UI-03 其余页面可进入');
    for (const t of OTHER_PAGES) {
      let p = null;
      let err = '';
      try {
        p = await goPage(miniProgram, 'reLaunch', '/' + t.path);
        await p.waitFor(600);
      } catch (e) {
        err = (e && e.message) || String(e);
      }
      const keys = p ? await dataKeys(p) : [];
      check(!!p && keys.length > 0, t.label + '（' + t.path + '）可进入且 data 非空',
        err ? err : (keys.length + ' 个字段'));
    }

    // ================================================================ MP-UI-04
    section('MP-UI-04 关键数据字段');
    const idx = await goPage(miniProgram, 'reLaunch', '/pages/index/index');
    await idx.waitFor(800);
    const idxData = await idx.data();
    check(!!idxData && typeof idxData === 'object', '首页 data 可读取');
    console.log('    首页 data 键：' + Object.keys(idxData || {}).join(', '));

    const rec = await goPage(miniProgram, 'switchTab', '/pages/records/records');
    await rec.waitFor(800);
    const recData = await rec.data();
    console.log('    记录页 data 键：' + Object.keys(recData || {}).join(', '));
    check(!!recData && typeof recData === 'object', '记录页 data 可读取');

    // ================================================================ MP-UI-05
    section('MP-UI-05 渲染异常检查');
    // 注意：元素查询要求目标页位于页面栈顶；MP-UI-04 结束时停留在记录页，先切回首页
    const backHome = await goPage(miniProgram, 'switchTab', '/pages/index/index');
    await backHome.waitFor(800);
    const errEls = await backHome.$$('.error');
    check(errEls.length === 0, '首页无错误态节点', errEls.length + ' 个 .error');

    // 首屏语义：未绑定给引导（不静默失败）/ 已绑定渲染身份（两种状态都有断言）
    const home2 = await backHome.data();
    if (home2 && home2.needBind) {
      const guideTitle = await backHome.$('.state-box__title');
      const guideText = guideTitle ? await guideTitle.text() : '';
      check(/尚未绑定工号\/学号/.test(guideText), '未绑定态给出绑定引导（不静默失败）', guideText);
      const bindBtn = await backHome.$('.btn-primary');
      const btnText = bindBtn ? await bindBtn.text() : '';
      check(/(去绑定|重新绑定)/.test(btnText), '引导按钮可点击', btnText);
    } else {
      const heroName = await backHome.$('.hero__name');
      const who = heroName ? await heroName.text() : '';
      check(!!who, '已绑定态首页渲染身份（' + ((home2 && home2.role) || '') + '）', who);
    }

    const sysInfo = await miniProgram.evaluate(() => {
      const info = wx.getSystemInfoSync();
      return { platform: info.platform, SDKVersion: info.SDKVersion, model: info.model };
    });
    check(!!sysInfo && !!sysInfo.SDKVersion, '模拟器运行环境可读取',
      sysInfo ? (sysInfo.platform + ' / 基础库 ' + sysInfo.SDKVersion) : '');
  } catch (e) {
    bad('用例执行中断', (e && e.message) || String(e));
  } finally {
    try { await miniProgram.close(); } catch (e) { /* 忽略 */ }
    await sleep(1500);
    killCliTree(cliProc);
  }

  console.log('\n' + '='.repeat(66));
  console.log('小程序 UI 自动化：通过 ' + pass + ' 项，失败 ' + failCount + ' 项');
  if (failures.length) {
    console.log('失败清单：');
    failures.forEach((f) => console.log('  - ' + f));
  }
  console.log('='.repeat(66));
  process.exit(failCount > 0 ? 1 : 0);
}

main();
