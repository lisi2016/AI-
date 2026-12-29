#!/usr/bin/env node
'use strict';
/**
 * 重新发送此前因 Agently 授权失效而失败的邮件（现已切换为 SMTP）
 *   - 教研室汇总报表 → POST /api/send           （收件人=教研室主任邮箱）
 *   - 4 份个人优化文档 → POST /api/my-doc/send   （收件人=二级学院指定邮箱）
 */
const fs = require('fs');
const crypto = require('crypto');
const APP = '/opt/apps/monthly-report';
const B = 'http://127.0.0.1:8080';
const s = JSON.parse(fs.readFileSync(APP + '/data/settings.json', 'utf8'));
const exp = Date.now() + 3600 * 1000;
const token = exp + '.' + crypto.createHmac('sha256', s.sessionSecret).update(String(exp)).digest('hex');
const J = async (m, p, b) => {
  const r = await fetch(B + p, { method: m, headers: { 'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token }, body: b ? JSON.stringify(b) : undefined });
  return r.json();
};

const MONTH = '2026-09';
const DEPT = 'd1788266799589';
const MEMBERS = ['陈珊', '李论', '彭婧', '唐瑞明'];
let ok = 0, bad = 0;

(async () => {
  console.log('发信方式 = ' + (await J('GET', '/api/settings')).settings.mailer.method);
  console.log('');

  console.log('=== 1. 教研室汇总报表（计算机教研室 2026-09）===');
  const r = await J('POST', '/api/send', { month: MONTH, departmentId: DEPT });
  console.log('  ' + JSON.stringify(r).slice(0, 240));
  if (r.ok) { ok++; console.log('  ✅ 已发送 → ' + r.sentTo + '（' + r.sentAt + '）'); } else bad++;

  console.log('');
  console.log('=== 2. 个人优化文档（4 人）===');
  const after = await J('GET', '/api/settings');
  for (const name of MEMBERS) {
    const x = await J('POST', '/api/my-doc/send', { month: MONTH, departmentId: DEPT, memberName: name });
    if (x.ok) { ok++; console.log('  ✅ ' + name + ' → ' + x.sentTo); }
    else { bad++; console.log('  ❌ ' + name + ' → ' + JSON.stringify(x).slice(0, 180)); }
  }
  console.log('  （二级学院邮箱 = ' + after.settings.auto.collegeEmail + '）');

  console.log('');
  console.log('结果：成功 ' + ok + ' 封，失败 ' + bad + ' 封');
})();
