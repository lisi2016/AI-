#!/usr/bin/env node
'use strict';
/**
 * 把 2026-09 计算机教研室汇总报表按「自动汇总」的原始口径补发到二级学院指定邮箱
 * （与 autoGenerateAndSend 一致：to = auto.collegeEmail，cc = 教研室主任邮箱）
 */
const fs = require('fs');
const path = require('path');
const APP = '/opt/apps/monthly-report';
const s = JSON.parse(fs.readFileSync(APP + '/data/settings.json', 'utf8'));
const nodemailer = require(path.join(APP, 'node_modules', 'nodemailer'));

const MONTH = '2026-09';
const DEPT_NAME = '计算机教研室';
const COUNT = 4;
const FILE = path.join(APP, 'reports', '2026-09_d1788266799589_report.docx');
const HEAD_EMAIL = 'zhangsan5421@vip.qq.com';

const [y, m] = MONTH.split('-').map(Number);
const nm = m === 12 ? { y: y + 1, m: 1 } : { y: y, m: m + 1 };
const vars = {
  department: DEPT_NAME, month: MONTH, year: y, monthNum: m,
  count: COUNT, nextMonth: nm.y + '-' + String(nm.m).padStart(2, '0'),
  nextMonthNum: nm.m, nextMonthYear: nm.y,
};
const fill = (t) => String(t || '').replace(/\{(\w+)\}/g, (_, k) => (vars[k] === undefined ? '' : String(vars[k])));

(async () => {
  const to = s.auto.collegeEmail;
  const cc = s.auto.alsoSendToHead ? HEAD_EMAIL : undefined;
  console.log('发送对象: to=' + to + ' cc=' + (cc || '—'));
  console.log('附件: ' + path.basename(FILE) + ' (' + fs.statSync(FILE).size + ' bytes)');

  const t = nodemailer.createTransport({
    host: s.smtp.host, port: Number(s.smtp.port) || 465, secure: s.smtp.secure !== false,
    auth: { user: s.smtp.user, pass: s.smtp.pass },
  });
  const info = await t.sendMail({
    from: '"' + (s.smtp.fromName || s.smtp.user) + '" <' + s.smtp.user + '>',
    to, cc,
    subject: fill(s.mail.subjectTemplate),
    text: fill(s.mail.bodyTemplate),
    attachments: [{ filename: path.basename(FILE), path: FILE }],
  });
  console.log('✅ 已发送 messageId=' + info.messageId);
  console.log('   主题: ' + fill(s.mail.subjectTemplate));
})().catch(e => { console.error('❌ 发送失败: ' + e.message); if (e.response) console.error('   ' + String(e.response).slice(0, 200)); process.exit(1); });
