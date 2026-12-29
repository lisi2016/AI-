#!/usr/bin/env node
'use strict';
/* 查看提交与报表状态（只读），判断能否重发此前失败的报表 */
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

(async () => {
  const boot = await J('GET', '/api/bootstrap');
  const depts = boot.departments || [];
  console.log('=== 教研室 ===');
  depts.forEach(d => console.log('  ' + d.id + ' | ' + d.name + ' | 成员 ' + (d.members || []).length + ' 人 | 主任邮箱=' + (d.headEmail || '(未设)')));

  console.log('');
  console.log('=== 提交情况（按月份）===');
  const subs = JSON.parse(fs.readFileSync(APP + '/data/submissions.json', 'utf8') || '[]');
  const byMonth = {};
  subs.forEach(x => { const k = x.month + ' / ' + x.departmentId; byMonth[k] = (byMonth[k] || 0) + 1; });
  if (!Object.keys(byMonth).length) console.log('  （没有任何提交）');
  Object.keys(byMonth).sort().forEach(k => console.log('  ' + k + ' → ' + byMonth[k] + ' 条'));

  console.log('');
  console.log('=== 已生成报表 ===');
  const reps = JSON.parse(fs.readFileSync(APP + '/data/reports.json', 'utf8') || '{}');
  const keys = Object.keys(reps);
  if (!keys.length) console.log('  （无）');
  keys.forEach(k => {
    const r = reps[k];
    console.log('  ' + k + ' | 生成于 ' + (r.generatedAt || '') + ' | 已发送=' + (r.sentAt || '未发送') + ' → ' + (r.sentTo || '—'));
  });

  console.log('');
  console.log('=== reports 目录文件 ===');
  const dir = APP + '/reports';
  if (fs.existsSync(dir)) fs.readdirSync(dir).forEach(f => console.log('  ' + f));
  else console.log('  （目录不存在）');

  console.log('');
  console.log('=== 个人文档（mydocs）===');
  const md = JSON.parse(fs.readFileSync(APP + '/data/mydocs.json', 'utf8') || '{}');
  const mk = Object.keys(md);
  if (!mk.length) console.log('  （无）');
  mk.forEach(k => console.log('  ' + k + ' | 文件=' + md[k].file + ' | 已发送=' + (md[k].sentAt || '未发送')));
})();
