#!/usr/bin/env node
'use strict';
/**
 * 邮件通道诊断（在 /opt/apps/monthly-report 下运行）：
 *   1) 打印当前发信方式与收件人
 *   2) 实测 SMTP（用 settings.json 里保存的真实授权码）—— verify + 真发一封
 *   3) 实测 Agently CLI 授权状态
 */
const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const APP = '/opt/apps/monthly-report';
const s = JSON.parse(fs.readFileSync(path.join(APP, 'data', 'settings.json'), 'utf8'));
const nodemailer = require(path.join(APP, 'node_modules', 'nodemailer'));

console.log('=== 当前配置 ===');
console.log('  发信方式 : ' + s.mailer.method);
console.log('  收件人   : ' + (s.auto.collegeEmail || '(空)'));
console.log('  SMTP     : ' + s.smtp.host + ':' + s.smtp.port + ' secure=' + (s.smtp.secure !== false));
console.log('  SMTP账号 : ' + s.smtp.user + ' | 授权码长度=' + String(s.smtp.pass || '').length);
console.log('');

(async () => {
  console.log('=== 1. SMTP 实测 ===');
  try {
    const t = nodemailer.createTransport({
      host: s.smtp.host, port: Number(s.smtp.port) || 465, secure: s.smtp.secure !== false,
      auth: { user: s.smtp.user, pass: s.smtp.pass || '' },
    });
    await t.verify();
    console.log('  ✅ verify 通过（账号+授权码有效）');
    const info = await t.sendMail({
      from: '"' + (s.smtp.fromName || s.smtp.user) + '" <' + s.smtp.user + '>',
      to: s.auto.collegeEmail,
      subject: '【测试】月度总结系统 SMTP 发送测试',
      text: '这是一封 SMTP 测试邮件：收到即说明 SMTP 通道正常，可切换发信方式为 SMTP。',
    });
    console.log('  ✅ 邮件已发出 messageId=' + info.messageId + ' → ' + s.auto.collegeEmail);
  } catch (e) {
    console.log('  ❌ SMTP 失败：' + e.message);
    if (e.response) console.log('     服务器响应: ' + String(e.response).slice(0, 300));
  }

  console.log('');
  console.log('=== 2. Agently CLI 授权状态 ===');
  const cli = '/usr/local/lib/node_modules/@tencent-qqmail/agently-cli/scripts/run.js';
  if (!fs.existsSync(cli)) { console.log('  ❌ 未安装 agently-cli'); return; }
  execFile('node', [cli, 'account', '+info'], { timeout: 30000, cwd: APP }, (err, stdout, stderr) => {
    const out = String(stdout || '').trim();
    const eout = String(stderr || '').trim();
    console.log('  exit=' + (err ? err.code : 0));
    if (out) console.log('  stdout: ' + out.slice(0, 400));
    if (eout) console.log('  stderr: ' + eout.slice(0, 400));
    if (/Authorization required|OAuth/i.test(out + eout)) console.log('  ➜ 确认：Agently 授权已失效，需重新 OAuth 授权');
  });
})();
