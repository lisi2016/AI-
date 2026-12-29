#!/usr/bin/env node
'use strict';
/**
 * 查看并清理月度总结系统的测试数据（保留设置与教研室配置）。
 *   清空：data/submissions.json、data/mydocs.json、data/reports.json
 *   删除：reports/*.docx（自动生成的 Word）
 *   保留：data/settings.json（教研室、大模型、SMTP、发信方式、密码）、data/departments.json
 * 必须在停掉 mrgs 服务后执行。
 */
const fs = require('fs');
const path = require('path');

const APP = process.env.APP_DIR || '/opt/apps/monthly-report';
const D = path.join(APP, 'data');
const R = path.join(APP, 'reports');

function read(file, fallback) {
  const p = path.join(D, file);
  if (!fs.existsSync(p)) return fallback;
  try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch (e) { return fallback; }
}

console.log('=== 清理前的测试数据 ===');
const subs = read('submissions.json', []);
const docs = read('mydocs.json', {});
const reps = read('reports.json', {});
const files = fs.existsSync(R) ? fs.readdirSync(R).filter((f) => f.toLowerCase().endsWith('.docx')) : [];

console.log('提交记录 ' + subs.length + ' 条：');
subs.forEach((s) => console.log('   · ' + s.month + ' | ' + (s.memberName || '') + ' | 提交于 ' + (s.updatedAt || s.submittedAt || '')));
console.log('个人文档记录 ' + Object.keys(docs).length + ' 条');
console.log('报表记录 ' + Object.keys(reps).length + ' 条');
console.log('Word 文件 ' + files.length + ' 个');
console.log('');

console.log('=== 开始清理 ===');
function reset(file, empty) {
  const p = path.join(D, file);
  fs.writeFileSync(p, empty, 'utf8');
  console.log('  已清空 ' + file);
}
reset('submissions.json', '[]');
reset('mydocs.json', '{}');
reset('reports.json', '{}');

let n = 0;
for (const f of files) { fs.unlinkSync(path.join(R, f)); n++; }
console.log('  已删除 reports/ 下 ' + n + ' 个 Word 文件');

console.log('');
console.log('=== 保留项 ===');
['settings.json', 'departments.json'].forEach(function (f) {
  const p = path.join(D, f);
  console.log('  ' + f + '：' + (fs.existsSync(p) ? (fs.statSync(p).size + ' 字节（保留）') : '不存在'));
});
const depts = read('departments.json', []);
console.log('  教研室：' + depts.map((d) => d.name + '(' + ((d.members || []).length) + '人)').join('、'));
console.log('');
console.log('清理完成。');
