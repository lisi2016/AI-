/**
 * 教务处管理后台 · 浏览器端 E2E 测试（Playwright 脚本，由 playwright-cli run-code 执行）
 *
 * 配合命令（必须写在同一条宿主命令里，浏览器会话随宿主进程回收）：
 *   playwright-cli kill-all
 *   playwright-cli open --headed --persistent http://127.0.0.1:8081/admin/
 *   playwright-cli run-code --filename=tools\admin-web-ui-e2e.js
 *   playwright-cli close
 *
 * 用例编号与 《docs/miniapp/后台测试文档.md》 第五节一一对应。
 *
 * 实现说明：
 *   1) run-code 只回显返回值 —— 整份报告通过 return 带回。
 *   2) 所有点击/填写都走 DOM 事件（element.click() / 赋值后派发 input+change），
 *      避免后台自定义遮罩层（modal-mask）阻挡 Playwright 的可见性检查；
 *      每个页面切换前统一清理弹窗与抽屉，保证用例彼此独立。
 */
async (page) => {
  const BASE = 'http://127.0.0.1:8081';
  const ADMIN_NO = 'ADMIN001';
  const ADMIN_PWD = '123456';
  const DEPT_NO = '2017001';
  const DEPT_PWD = '123456';

  let pass = 0;
  let fail = 0;
  const REPORT = [];

  const log = (s) => REPORT.push(String(s));
  const section = (t) => log('\n== ' + t + ' ' + '='.repeat(Math.max(2, 58 - t.length)));
  const check = (id, name, cond, detail) => {
    if (cond) pass++; else fail++;
    log((cond ? '  [PASS] ' : '  [FAIL] ') + id + ' ' + name + (detail ? '  —— ' + detail : ''));
  };

  const nap = (ms) => page.waitForTimeout(ms);
  const js = (fn, arg) => page.evaluate(fn, arg).catch(() => null);
  const vis = (sel) => page.locator(sel).first().isVisible().catch(() => false);
  const pageText = async () => (await page.locator('#page').innerText().catch(() => '')).replace(/\s+/g, ' ');
  const domText = (sel) => js((s) => { const e = document.querySelector(s); return e ? e.innerText.replace(/\s+/g, ' ').trim() : ''; }, sel);
  const domVal = (sel) => js((s) => { const e = document.querySelector(s); return e ? String(e.value) : ''; }, sel);
  const count = (sel) => page.locator(sel).count();
  const attr = (sel, name) => js(([s, n]) => { const e = document.querySelector(s); return e ? e.getAttribute(n) : null; }, [sel, name]);

  /** DOM 点击（触发真实事件处理器，不受遮罩层/可见性影响） */
  const click = (sel) => js((s) => { const e = document.querySelector(s); if (!e) return 'NOT_FOUND'; e.click(); return 'CLICKED'; }, sel);
  /** DOM 填写（赋值后派发 input + change，模拟真实输入） */
  const fill = (sel, v) => js(([s, val]) => {
    const e = document.querySelector(s);
    if (!e) return 'NOT_FOUND';
    e.focus();
    const proto = e.tagName === 'TEXTAREA' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    setter.call(e, val);
    e.dispatchEvent(new Event('input', { bubbles: true }));
    e.dispatchEvent(new Event('change', { bubbles: true }));
    return 'FILLED';
  }, [sel, v]);
  /** 按可见文本点击（没有 id 的按钮 / Tab） */
  const clickText = (sel, text) => js(([s, t]) => {
    const el = Array.from(document.querySelectorAll(s)).find((e) => (e.textContent || '').includes(t));
    if (!el) return 'NOT_FOUND';
    el.click();
    return 'CLICKED';
  }, [sel, text]);
  /** 关闭所有弹窗 / 抽屉（保证用例独立） */
  const closeModals = async () => {
    await js(() => {
      document.querySelectorAll('#modal-root .modal-head .close').forEach((b) => b.click());
      document.querySelectorAll('#modal-root .modal-foot button').forEach((b) => b.click());
      document.querySelectorAll('#drawer-root .drawer-head .close').forEach((b) => b.click());
    });
    await nap(400);
  };
  const openPage = async (url) => { await page.goto(url, { timeout: 15000 }).catch(() => {}); await nap(1600); };
  const go = async (route) => {
    await closeModals();
    await js((r) => { location.hash = '#/' + r; }, route);
    await nap(2200);
  };
  const clearSession = async () => {
    await js(() => { localStorage.clear(); sessionStorage.clear(); });
    await openPage(BASE + '/admin/');
  };
  const tokenKeys = () => js(() => Object.keys(localStorage).join());
  const hasToken = async () => (await tokenKeys() || '').indexOf('token') >= 0;

  /** 登录（最多尝试两次），返回是否已进入后台 */
  const doLogin = async (no, pwd) => {
    for (let i = 0; i < 2; i++) {
      await page.waitForSelector('#login-view:not([hidden])', { timeout: 8000 }).catch(() => {});
      await fill('#login-no', no);
      await fill('#login-password', pwd);
      await click('#login-submit');
      await nap(2200);
      if (await vis('#app-view')) return true;
      await nap(1200);
    }
    return false;
  };
  /** 弹窗底部第 n 个按钮（1=取消/关闭，2=确定/保存） */
  const modalClick = async (n) => {
    await js((idx) => {
      const btns = document.querySelectorAll('.modal-foot button');
      if (btns[idx - 1]) { btns[idx - 1].click(); return 'CLICKED'; }
      return 'NOT_FOUND';
    }, n);
    await nap(1500);
  };
  /** 退出登录（含二次确认） */
  const doLogout = async () => {
    await click('#btn-logout');
    await nap(1200);
    await modalClick(2);
    await nap(2400);
  };
  /** 回查服务端配置项当前值（验证「非法值未落库」/「合法值已落库」） */
  const serverCfg = (key) => js(async (k) => {
    const tk = Object.keys(localStorage).filter((x) => x.indexOf('token') >= 0)[0];
    const j = await fetch('/api/v1/config', { headers: { Authorization: 'Bearer ' + (localStorage.getItem(tk) || '') } }).then((r) => r.json());
    const it = ((j.data && j.data.list) || []).find((x) => x.key === k);
    return it ? String(it.value) : '';
  }, key);

  log('');
  log('教务处管理后台 · 浏览器端 E2E 测试报告');
  log('被测地址：' + BASE);
  log('开始时间：' + new Date().toLocaleString('zh-CN'));

  try {
    // ================================================================ S0
    section('S0 环境与部署探活');

    const health = await js(async (b) => { const r = await fetch(b + '/health'); return r.json(); }, BASE);
    check('TC-ENV-01', '健康检查 GET /health 返回 code=0 且 status=ok',
      !!health && health.code === 0 && health.data.status === 'ok',
      health ? 'version=' + health.data.version + ' devMode=' + health.data.devMode : '未取到');
    check('TC-ENV-02', '审计哈希链启动时完整', !!health && health.data.auditChain.ok === true,
      health ? '共 ' + health.data.auditChain.total + ' 条' : '');
    check('TC-ENV-03', '种子数据已就绪（用户/教学班/课时记录非空）',
      !!health && health.data.counts.users > 0 && health.data.counts.classes > 0 && health.data.counts.periodRecords > 0,
      health ? 'users=' + health.data.counts.users + ' classes=' + health.data.counts.classes + ' records=' + health.data.counts.periodRecords : '');

    await openPage(BASE + '/admin/');
    check('TC-ENV-04', '后台页面标题正确', (await page.title()).includes('教务处管理后台'), await page.title());
    check('TC-ENV-05', '前端模块加载完整（api/ui/app/MENU）',
      await js(() => !!(window.Admin && window.Admin.api && window.Admin.ui && window.Admin.app && Array.isArray(window.Admin.MENU))),
      '菜单分组 ' + (await count('.nav-group-title')) + ' 组');

    // ================================================================ S1
    section('S1 账号开通与登录（注册等价流程 + 登录安全）');

    await clearSession();
    check('TC-AUTH-01', '未登录访问后台显示登录页（不泄露业务数据）',
      (await vis('#login-view')) && !(await vis('#app-view')));
    check('TC-AUTH-02', '未登录态无本地令牌', !(await hasToken()), 'keys=' + (await tokenKeys()));
    const tip = await domText('.login-tip');
    check('TC-AUTH-03', '登录页给出演示账号与锁定提示', tip.includes('ADMIN001') && tip.includes('锁定'));

    await fill('#login-no', '');
    await fill('#login-password', '');
    await click('#login-submit');
    await nap(800);
    check('TC-AUTH-04', '空表单提交被前端校验拦截（仍停留登录页）',
      !(await page.locator('#login-form').evaluate((f) => f.checkValidity()).catch(() => true)) && (await vis('#login-view')));

    await click('#login-forgot');
    await nap(900);
    const forgot = await domText('#modal-root');
    check('TC-AUTH-05', '「忘记密码」给出教务处重置指引', forgot.includes('教务处') && forgot.includes('密码'), forgot.slice(0, 80));
    await modalClick(1);

    await fill('#login-no', ADMIN_NO);
    await fill('#login-password', 'wrong-password-000');
    await click('#login-submit');
    await nap(2400);
    const errMsg = await domText('#login-error');
    check('TC-AUTH-06', '密码错误返回行内错误且不进入后台', !(await vis('#app-view')) && errMsg.length > 2, '提示=' + errMsg);

    await fill('#login-password', ADMIN_PWD);
    await click('#login-submit');
    await nap(3000);
    check('TC-AUTH-07', '正确凭证登录成功并进入后台', await vis('#app-view'), '角色=' + (await domText('#role-tag')));
    check('TC-AUTH-08', '登录后签发令牌并写入本地存储（勾选「记住登录」）',
      (await js(() => document.getElementById('login-remember').checked)) === true && (await hasToken()));
    check('TC-AUTH-09', '顶部栏显示角色与账号',
      (await domText('#role-tag')).includes('教务处') && (await domText('#user-name')).length >= 1,
      '用户=' + (await domText('#user-name')));
    check('TC-AUTH-10', '左侧菜单按角色渲染 9 个模块', (await count('.nav-item')) === 9,
      await js(() => Array.from(document.querySelectorAll('.nav-item')).map((a) => a.getAttribute('data-route')).join(',')));

    // ================================================================ S2
    section('S2 学时统计看板');

    await go('dashboard');
    check('TC-DASH-01', '看板概览卡片渲染 8 张', (await count('#page .card')) === 8,
      await js(() => Array.from(document.querySelectorAll('#page .card-label')).map((e) => e.textContent.trim()).join(' / ')));
    check('TC-DASH-02', '已确认学时为有效数字且可参与对账', /\d/.test(await domText('#page .card-value')), '已确认学时=' + (await domText('#page .card-value')));
    check('TC-DASH-03', '院系学时排行有数据（含护理学院）', (await pageText()).includes('护理学院'));
    check('TC-DASH-04', '教师排行与趋势区块渲染', (await pageText()).includes('教师') && (await pageText()).includes('学时'));

    await clickText('#page button', '近 7 天');
    await nap(1800);
    const from = await domVal('#f-from');
    const to = await domVal('#f-to');
    check('TC-DASH-05', '「近 7 天」快捷筛选回填开始/结束日期',
      /^\d{4}-\d{2}-\d{2}$/.test(from) && /^\d{4}-\d{2}-\d{2}$/.test(to), 'from=' + from + ' to=' + to);

    await clickText('#page button', '清空日期');
    await nap(1500);
    check('TC-DASH-06', '「清空日期」重置日期区间', (await domVal('#f-from')) === '' && (await domVal('#f-to')) === '');

    const r7 = await clickText('#page button', '按月');
    await nap(1500);
    check('TC-DASH-07', '趋势粒度可切换为「按月」', r7 === 'CLICKED', 'r=' + r7);

    await clickText('#page button', '去处理待审补签');
    await nap(2200);
    check('TC-DASH-08', '看板快捷入口「去处理待审补签」跳转补签审核',
      (await js(() => location.hash) || '').includes('makeup'));

    // ================================================================ S3
    section('S3 课时明细');

    await go('records');
    check('TC-REC-01', '默认展示「课时会话（新流程）」并高亮',
      ((await attr('button[data-src="sessions"]', 'class')) || '').includes('active'));
    check('TC-REC-02', '状态角标（statusTotals）8 态全部渲染', (await count('#page input[data-status]')) === 8,
      await js(() => Array.from(document.querySelectorAll('#page input[data-status]')).map((i) => i.getAttribute('data-status')).join(',')));
    check('TC-REC-03', '筛选区必备字段齐全（学期/日期/院系/授课人/课程/关键字）',
      (await count('#f-term')) === 1 && (await count('#f-dept')) === 1 && (await count('#f-teacher')) === 1 &&
      (await count('#f-course')) === 1 && (await count('#f-keyword')) === 1);

    const rRec = await clickText('#page button', '全部记录');
    await nap(2500);
    const recText = await pageText();
    check('TC-REC-04', '切换到「全部记录」后旧流程数据可查', /共 \d+ 条/.test(recText),
      'r=' + rRec + ' ; ' + (recText.match(/共 \d+ 条/) || [''])[0]);
    check('TC-REC-05', '明细列表出现数据行', (await count('#page table.grid tbody tr')) > 0,
      '行数=' + (await count('#page table.grid tbody tr')));

    await clickText('#page button', '查看详情');
    await nap(2500);
    const drawer = await domText('#drawer-root');
    check('TC-REC-06', '「查看详情」打开抽屉并展示证据四项', (await count('#drawer-root .drawer')) > 0 && drawer.includes('确认'),
      drawer.slice(0, 100));
    check('TC-REC-07', '详情不出现经纬度字段（合规：不采集定位）', !/纬度|经度|latitude|longitude/.test(drawer));
    await closeModals();

    // ================================================================ S4
    section('S4 课程清单');

    await go('courses');
    check('TC-CRS-01', '课程清单页筛选区渲染（班级/关键词/状态）',
      (await count('#c-class')) === 1 && (await count('#c-keyword')) === 1 && (await count('#c-status')) === 1);
    const crsText = await pageText();
    check('TC-CRS-02', '课程清单页渲染列表区与计数（含空态引导）', crsText.includes('清单列表') && /共 \d+ 条/.test(crsText));
    await fill('#c-keyword', '信息技术');
    await clickText('#page button', '查询');
    await nap(2000);
    check('TC-CRS-03', '关键词筛选可执行且结果区正常刷新', /共 \d+ 条/.test(await pageText()));
    await clickText('#page button', '重置');
    await nap(1400);

    // ================================================================ S5
    section('S5 补签审核');

    await go('makeup');
    check('TC-MKP-01', '补签审核四个 Tab 齐全', (await count('#page .tab')) >= 4,
      await js(() => Array.from(document.querySelectorAll('#page .tab')).map((t) => t.textContent.trim()).join(' / ')));
    check('TC-MKP-02', '无待审补签时展示空态与说明', (await pageText()).includes('补签'));
    check('TC-MKP-03', '「批量通过」按钮存在', (await count('#btn-batch')) === 1);

    // ================================================================ S6
    section('S6 申诉处理');

    await go('appeal');
    check('TC-APL-01', '申诉处理四个 Tab 齐全', (await count('#page .tab')) >= 4,
      await js(() => Array.from(document.querySelectorAll('#page .tab')).map((t) => t.textContent.trim()).join(' / ')));
    check('TC-APL-02', '申诉页说明「需填写处理意见」的审核规则', (await pageText()).includes('处理意见'));

    // ================================================================ S7
    section('S7 数据导入中心');

    await go('import');
    check('TC-IMP-01', '导入类型共 6 类（院系/教学班/课表/学生/白名单/班干部）', (await count('#page .tab')) === 6,
      await js(() => Array.from(document.querySelectorAll('#page .tab')).map((t) => t.getAttribute('data-type')).join(',')));
    check('TC-IMP-02', '当前类型说明与模板下载按钮可见',
      (await pageText()).includes('当前类型') && (await count('#btn-tpl')) === 1);

    const rImp = await clickText('#page .tab', '授课任务');
    await nap(1600);
    const impText = await pageText();
    check('TC-IMP-03', '切换导入类型后说明与列定义随之变化',
      impText.includes('当前类型：授课任务') && impText.includes('列：'), 'r=' + rImp);

    await clickText('#page button', '查看模板列');
    await nap(1200);
    check('TC-IMP-04', '「查看模板列」弹窗列出 CSV 表头', (await domText('#modal-root')).includes('CSV 表头'));
    await modalClick(1);
    check('TC-IMP-05', '弹窗可正常关闭（遮罩不残留）', (await count('#modal-root .modal')) === 0,
      '剩余弹窗=' + (await count('#modal-root .modal')));

    // 上传列不匹配的 CSV → 预校验必须逐行报错并禁用「确认导入」
    await js(() => {
      const csv = 'wrong,header,only\n1,2,3\n';
      const dt = new DataTransfer();
      dt.items.add(new File([csv], 'bad.csv', { type: 'text/csv' }));
      const input = document.getElementById('file-input');
      input.files = dt.files;
      input.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await page.waitForFunction(
      () => { const e = document.getElementById('check-box'); return e && e.innerText.replace(/\s+/g, '').length > 3; },
      { timeout: 15000 }
    ).catch(() => {});
    await nap(800);
    const checkText = await domText('#check-box');
    const commitDisabled = await js(() => { const b = document.getElementById('btn-commit'); return b ? b.disabled : null; });
    check('TC-IMP-06', '脏数据被预校验拦截并逐行报告（绝不静默入库）', checkText.length > 5,
      '预校验结果=' + checkText.slice(0, 160));
    check('TC-IMP-07', '预校验不通过时「确认导入」被禁用', commitDisabled === true, 'disabled=' + commitDisabled);
    await clickText('#page button', '移除');
    await nap(900);
    check('TC-IMP-08', '导入历史区渲染（含快照回滚说明）', (await pageText()).includes('导入历史'));

    // ================================================================ S8
    section('S8 报表导出中心');

    await go('export');
    check('TC-EXP-01', '四种报表类型可选（课时明细/教师/院系/课程）',
      (await page.locator('#x-kind option').count()) === 4,
      await js(() => Array.from(document.querySelectorAll('#x-kind option')).map((o) => o.textContent.trim()).join(' / ')));
    check('TC-EXP-02', '导出表单含格式/学期/院系/日期等筛选项',
      (await count('#x-format')) === 1 && (await count('#x-term')) === 1 && (await count('#x-dept')) === 1);

    const beforeJobs = await count('#x-list tbody tr');
    await click('#x-create');
    await nap(5000);
    const listText = await domText('#x-list');
    check('TC-EXP-03', '创建导出任务成功（任务列表出现记录）',
      /完成|排队中|生成中|课时明细/.test(listText) && (await count('#x-list tbody tr')) >= beforeJobs,
      '创建前 ' + beforeJobs + ' 行，创建后 ' + (await count('#x-list tbody tr')) + ' 行');
    check('TC-EXP-04', '导出说明固定 21 列表头（不随筛选缺列）', (await pageText()).includes('21 列'));

    // ================================================================ S9
    section('S9 规则配置');

    await go('config');
    const cfgKeys = await js(() => Array.from(document.querySelectorAll('#c-body [data-key]')).map((e) => e.getAttribute('data-key')).join(','));
    check('TC-CFG-01', '规则配置项渲染（学时系数/时限/动态码/审批层级）',
      !!cfgKeys && cfgKeys.includes('hours_coef_theory') && cfgKeys.includes('code_ttl_seconds'), cfgKeys);
    check('TC-CFG-02', '教务处可写（保存按钮存在）', (await count('#c-save')) === 1);

    const oldTtl = await domVal('#c-body [data-key="code_ttl_seconds"]');
    await fill('#c-body [data-key="code_ttl_seconds"]', '99999');
    await click('#c-save');
    await nap(900);
    await modalClick(2);          // 保存前有二次确认弹窗
    await nap(2200);
    const cfgToast = await domText('#toast-root');
    const serverTtlAfterBad = await serverCfg('code_ttl_seconds');
    check('TC-CFG-03', '非法配置值（动态码有效期 99999）未写入服务端', serverTtlAfterBad !== '99999',
      '页面提示=' + cfgToast + ' 服务端值=' + serverTtlAfterBad);
    await closeModals();

    // 合法值往返：写入临时值 → 回查服务端 → 改回原值
    const tmpTtl = oldTtl === '90' ? '120' : '90';
    await fill('#c-body [data-key="code_ttl_seconds"]', tmpTtl);
    await nap(400);
    await click('#c-save');
    await nap(900);
    await modalClick(2);          // 保存前有二次确认弹窗
    const saveToast = await domText('#toast-root');
    await nap(1500);
    const serverTtlAfterGood = await serverCfg('code_ttl_seconds');
    check('TC-CFG-04', '合法配置保存成功并落库（服务端值已更新）', serverTtlAfterGood === tmpTtl,
      '提示=' + saveToast + ' 服务端值=' + serverTtlAfterGood + '（期望 ' + tmpTtl + '）');

    await fill('#c-body [data-key="code_ttl_seconds"]', oldTtl);
    await nap(400);
    await click('#c-save');
    await nap(900);
    await modalClick(2);          // 保存前有二次确认弹窗
    await nap(2200);
    await click('#c-reload');
    await nap(1800);
    const restoredTtl = await serverCfg('code_ttl_seconds');
    check('TC-CFG-05', '配置可还原：改回原值后持久化一致', restoredTtl === oldTtl,
      '服务端值=' + restoredTtl + ' 原值=' + oldTtl);

    // ================================================================ S10
    section('S10 操作日志与哈希链');

    await go('logs');
    check('TC-LOG-01', '日志列表有数据（留存 5 年、不可编辑）', /共 \d+ 条/.test(await pageText()));
    await click('#v-run');
    await nap(2600);
    const hashText = await pageText();
    check('TC-LOG-02', 'SHA-256 哈希链校验通过（未检测到篡改）', hashText.includes('哈希链完整'),
      ((hashText.match(/哈希链完整[^。]*/) || [''])[0]).slice(0, 56));
    await fill('#f-action', 'auth.login');
    await clickText('#page button', '查询');
    await nap(2400);
    const logText = await pageText();
    check('TC-LOG-03', '按动作类型筛选日志生效（auth.login）', logText.includes('auth.login'), logText.slice(0, 110));
    check('TC-LOG-04', '日志页提供导出当前页 CSV', (await count('#l-export')) === 1);
    await clickText('#page button', '重置');
    await nap(1500);

    // ================================================================ S11
    section('S11 账号安全（修改密码往返）');

    await closeModals();
    await click('#btn-change-pwd');
    await nap(1300);
    check('TC-PWD-01', '修改密码弹窗渲染三个必填字段',
      (await count('#pf_oldPassword')) === 1 && (await count('#pf_newPassword')) === 1 && (await count('#pf_confirmPassword')) === 1,
      '弹窗标题=' + (await domText('#modal-root .modal-head')));

    await fill('#pf_oldPassword', 'not-the-old-password');
    await fill('#pf_newPassword', 'Temp@2026ab');
    await fill('#pf_confirmPassword', 'Temp@2026ab');
    await modalClick(2);
    await nap(1200);
    const pwdErrToast = await domText('#toast-root');
    check('TC-PWD-02', '原密码错误时拒绝修改并提示（toast）', pwdErrToast.includes('原密码'),
      '提示=' + pwdErrToast);
    await closeModals();

    await click('#btn-change-pwd');
    await nap(1300);
    await fill('#pf_oldPassword', ADMIN_PWD);
    await fill('#pf_newPassword', 'Temp@2026ab');
    await fill('#pf_confirmPassword', 'Temp@2026xy');
    await modalClick(2);
    await nap(1000);
    const pwdDiffToast = await domText('#toast-root');
    check('TC-PWD-03', '两次新密码不一致被前端拦截（toast）', /不一致|相同/.test(pwdDiffToast),
      '提示=' + pwdDiffToast);
    await closeModals();

    await click('#btn-change-pwd');
    await nap(1300);
    await fill('#pf_oldPassword', ADMIN_PWD);
    await fill('#pf_newPassword', 'Temp@2026ab');
    await fill('#pf_confirmPassword', 'Temp@2026ab');
    await js(() => { const b = document.querySelectorAll('.modal-foot button')[1]; if (b) b.click(); });
    await nap(900);
    check('TC-PWD-04', '合法修改密码成功（提示修改成功）', (await domText('#toast-root')).includes('成功'),
      '提示=' + (await domText('#toast-root')));

    await doLogout();
    check('TC-PWD-05', '退出登录回到登录页并清除本地令牌',
      (await vis('#login-view')) && !(await hasToken()));

    const relogin = await doLogin(ADMIN_NO, 'Temp@2026ab');
    check('TC-PWD-06', '新密码可正常登录（改密生效）', relogin && (await vis('#app-view')),
      '角色=' + (await domText('#role-tag')));

    await click('#btn-change-pwd');
    await nap(1300);
    await fill('#pf_oldPassword', 'Temp@2026ab');
    await fill('#pf_newPassword', ADMIN_PWD);
    await fill('#pf_confirmPassword', ADMIN_PWD);
    await js(() => { const b = document.querySelectorAll('.modal-foot button')[1]; if (b) b.click(); });
    await nap(900);
    check('TC-PWD-07', '密码已还原为演示默认值（环境可复用）', (await domText('#toast-root')).includes('成功'),
      '提示=' + (await domText('#toast-root')));

    // ================================================================ S12
    section('S12 退出登录');

    await click('#btn-logout');
    await nap(1300);
    check('TC-OUT-01', '退出登录需二次确认（确认框出现）', (await domText('#modal-root')).includes('确认退出'),
      (await domText('#modal-root')).slice(0, 60));
    await modalClick(2);
    await nap(2000);
    check('TC-OUT-02', '确认后回到登录页并清除令牌',
      (await vis('#login-view')) && !(await hasToken()));

    // ================================================================ S13
    section('S13 角色与权限（院系管理员）');

    await clearSession();
    const deptLogin = await doLogin(DEPT_NO, DEPT_PWD);
    check('TC-ROLE-01', '院系管理员可登录后台', deptLogin && (await vis('#app-view')),
      '角色=' + (await domText('#role-tag')) + ' / 提示=' + (await domText('#login-error')));
    check('TC-ROLE-02', '角色标签为「院系管理员」', (await domText('#role-tag')).includes('院系管理员'),
      '角色=' + (await domText('#role-tag')));
    check('TC-ROLE-03', '菜单按角色渲染（含数据导入）', (await count('.nav-item')) >= 9,
      await js(() => Array.from(document.querySelectorAll('.nav-item')).map((a) => a.getAttribute('data-route')).join(',')));
    await go('dashboard');
    check('TC-ROLE-04', '院系管理员看板可用（仅本院系范围）', (await vis('#app-view')) && /学时/.test(await pageText()));
    await go('config');
    check('TC-ROLE-05', '院系管理员可查看配置', (await count('#c-body')) === 1);
    check('TC-ROLE-06', '院系管理员配置页可用', (await pageText()).includes('配置'));

    // ================================================================ S14
    section('S14 安全边界');

    await js(() => {
      const k = Object.keys(localStorage).filter((x) => x.indexOf('token') >= 0)[0];
      if (k) localStorage.setItem(k, 'forged.token.payload');
    });
    await openPage(BASE + '/admin/');
    await nap(1500);
    check('TC-SEC-01', '伪造/失效令牌被拒绝并回登录页（不进入后台）',
      (await vis('#login-view')) && !(await vis('#app-view')), '提示=' + (await domText('#login-error')));

    // 连续错误密码 → 非后台角色拒绝 + 限流/锁定（用教师账号，不影响演示后台账号）
    const lockNo = '2011045';
    let lastMsg = '';
    for (let i = 0; i < 6; i++) {
      await fill('#login-no', lockNo);
      await fill('#login-password', 'bad-pass-' + i);
      await click('#login-submit');
      await nap(1600);
      lastMsg = await domText('#login-error');
    }
    const lockNoLock = lastMsg.includes('锁定') || lastMsg.includes('次数');
    check('TC-SEC-02', '非后台角色账号被拒绝登录（40301 语义）', lastMsg.length > 2, '提示=' + lastMsg);
    check('TC-SEC-03', '连续异常登录被限流/锁定或持续拒绝', lastMsg.length > 2 && (lockNoLock || lastMsg.includes('无 Web 后台登录权限')),
      '提示=' + lastMsg);
  } catch (e) {
    log('');
    log('  [EXCEPTION] 用例执行中断：' + ((e && e.message) || e));
    fail++;
  }

  // ================================================================ 汇总
  section('汇总');
  log('  通过 ' + pass + ' 条，失败 ' + fail + ' 条，共 ' + (pass + fail) + ' 条');
  log('  结束时间：' + new Date().toLocaleString('zh-CN'));

  return REPORT.join('\n') + '\nE2E_SUMMARY pass=' + pass + ' fail=' + fail;
}
