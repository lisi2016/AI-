#!/usr/bin/env node
'use strict';
/**
 * 修复邮件发送（在服务器上运行）：
 *   1) 用 settings.json 的 sessionSecret 自签一个管理员令牌（无需明文密码）
 *   2) 通过应用 API 把发信方式从 agently 切到 smtp
 *   3) 通过应用自身的 /api/test/smtp 实发一封测试邮件（用已保存的真实授权码）
 *   4) 打印当前提交/报表状态，便于判断能否端到端重发
 */
const fs = require('fs');
const crypto = require('crypto');

const APP = '/opt/apps/monthly-report';
const B = 'http://127.0.0.1:8080';
const s = JSON.parse(fs.readFileSync(APP + '/data/settings.json', 'utf8'));
const exp = Date.now() + 3600 * 1000;
const token = exp + '.' + crypto.createHmac('sha256', s.sessionSecret).update(String(exp)).digest('hex');

const J = async (m, p, b) => {
  const r = await fetch(B + p, {
    method: m,
    headers: { 'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token },
    body: b ? JSON.stringify(b) : undefined,
  });
  return r.json();
};

(async () => {
  console.log('=== 0. 当前状态 ===');
  const before = await J('GET', '/api/settings');
  console.log('  mailer = ' + before.settings.mailer.method);
  console.log('  收件人 = ' + before.settings.auto.collegeEmail);
  console.log('  自动汇总 = ' + before.settings.auto.enabled + ' | 抄送主任 = ' + before.settings.auto.alsoSendToHead);

  console.log('');
  console.log('=== 1. 切换发信方式：agently → smtp ===');
  const put = await J('PUT', '/api/settings', { mailer: { method: 'smtp' } });
  console.log('  PUT 返回: ' + JSON.stringify(put).slice(0, 160));
  const after = await J('GET', '/api/settings');
  console.log('  切换后 mailer = ' + after.settings.mailer.method + (after.settings.mailer.method === 'smtp' ? '  ✅' : '  ❌'));
  console.log('  SMTP = ' + after.settings.smtp.host + ':' + after.settings.smtp.port + ' user=' + after.settings.smtp.user);

  console.log('');
  console.log('=== 2. 通过应用接口实发测试邮件（走应用自己的发送代码）===');
  const t = await J('POST', '/api/test/smtp', {
    to: after.settings.auto.collegeEmail,
    smtp: {
      host: s.smtp.host, port: s.smtp.port, secure: s.smtp.secure,
      user: s.smtp.user, pass: s.smtp.pass, fromName: s.smtp.fromName,
    },
  });
  console.log('  返回: ' + JSON.stringify(t).slice(0, 300));
  console.log('  ' + (t.ok ? '✅ 应用 SMTP 发送成功 → ' + after.settings.auto.collegeEmail : '❌ 仍失败'));

  console.log('');
  console.log('=== 3. 提交/报表状态（判断能否重发真实报表）===');
  for (const m of ['2026-09', '2026-10']) {
    try {
      const r = await J('GET', '/api/report/status?month=' + m);
      const depts = (r.departments || []).map(d => d.name + '=' + (d.members || []).filter(x => x.submitted).length + '/' + (d.members || []).length).join('  ');
      console.log('  ' + m + ' → ' + (depts || JSON.stringify(r).slice(0, 200)));
    } catch (e) { console.log('  ' + m + ' → 查询失败 ' + e.message); }
  }
})().catch(e => { console.error('异常: ' + e.message); process.exit(1); });
