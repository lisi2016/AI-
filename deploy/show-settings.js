#!/usr/bin/env node
'use strict';
const fs = require('fs');
const crypto = require('crypto');
const f = '/opt/apps/monthly-report/data/settings.json';
const st = fs.statSync(f);
const s = JSON.parse(fs.readFileSync(f, 'utf8'));
const h = (p) => crypto.createHash('sha256').update(p).digest('hex');
console.log('文件修改时间 : ' + st.mtime.toISOString());
console.log('adminPassword: ' + s.adminPassword);
console.log('mailer       : ' + JSON.stringify(s.mailer));
console.log('collegeEmail : ' + s.auto.collegeEmail);
console.log('auto.enabled : ' + s.auto.enabled);
console.log('alsoSendToHead: ' + s.auto.alsoSendToHead);
console.log('smtp         : ' + s.smtp.host + ':' + s.smtp.port + ' user=' + s.smtp.user + ' passLen=' + String(s.smtp.pass || '').length);
console.log('--- 与常见密码比对 ---');
['admin123', 'admin', '123456', '12345678', 'admin1234', 'abc123456', 'zhangsan5421', 'mrgs2026'].forEach(function (p) {
  console.log('  ' + (h(p) === s.adminPassword ? '★ 匹配 → ' : '  ') + p);
});
