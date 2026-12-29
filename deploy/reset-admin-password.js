#!/usr/bin/env node
'use strict';
/**
 * 重置月度总结系统的管理员密码。
 * 用法：node reset-admin-password.js [新密码]     （默认 admin123）
 * 必须在停掉 mrgs 服务后执行，避免内存态覆盖文件。
 */
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const file = process.env.SETTINGS_FILE || '/opt/apps/monthly-report/data/settings.json';
const pwd = String(process.argv[2] || 'admin123').trim();
if (!pwd) { console.error('新密码不能为空'); process.exit(1); }

if (!fs.existsSync(file)) { console.error('未找到 ' + file); process.exit(1); }

const s = JSON.parse(fs.readFileSync(file, 'utf8'));
const old = s.adminPassword || '(空)';
s.adminPassword = crypto.createHash('sha256').update(pwd).digest('hex');
// 顺手确保会话密钥存在（缺失会导致登录后立刻"未登录或登录已过期"）
if (!s.sessionSecret) s.sessionSecret = crypto.randomBytes(32).toString('hex');

fs.writeFileSync(file, JSON.stringify(s, null, 2) + '\n', 'utf8');
console.log('原哈希: ' + String(old).slice(0, 16) + '…');
console.log('新哈希: ' + s.adminPassword.slice(0, 16) + '…（sha256("' + pwd + '")）');
console.log('sessionSecret: ' + (s.sessionSecret ? '已存在/已补齐（长度 ' + s.sessionSecret.length + '）' : '失败'));
console.log('管理员密码已重置为: ' + pwd);
