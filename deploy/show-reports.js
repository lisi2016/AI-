#!/usr/bin/env node
'use strict';
const fs = require('fs');
const APP = '/opt/apps/monthly-report';
const reps = JSON.parse(fs.readFileSync(APP + '/data/reports.json', 'utf8') || '{}');
console.log('=== reports.json 内容 ===');
console.log(JSON.stringify(reps, null, 2).slice(0, 2000));
console.log('');
console.log('=== reports 目录 ===');
fs.readdirSync(APP + '/reports').forEach(f => {
  const st = fs.statSync(APP + '/reports/' + f);
  console.log('  ' + f + '  (' + st.size + ' bytes)');
});
