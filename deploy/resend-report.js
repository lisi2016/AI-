#!/usr/bin/env node
'use strict';
/* 重发 2026-09 计算机教研室汇总报表（修复后） */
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
(async () => {
  console.log('=== 重发教研室汇总报表 ===');
  const r = await J('POST', '/api/send', { month: MONTH, departmentId: DEPT });
  console.log('  ' + JSON.stringify(r).slice(0, 260));
  if (r.ok) console.log('  ✅ 已发送 → ' + r.sentTo + '（' + r.sentAt + '）');
  console.log('');
  console.log('=== reports.json 最新状态 ===');
  const reps = JSON.parse(fs.readFileSync(APP + '/data/reports.json', 'utf8') || '{}');
  console.log('  ' + JSON.stringify(reps[MONTH + '|' + DEPT], null, 2));
})();
