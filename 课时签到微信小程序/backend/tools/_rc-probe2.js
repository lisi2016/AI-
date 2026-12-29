async (page) => {
  const lines = ['LINE1', 'LINE2'];
  let fsOk = 'no';
  try {
    const fs = require('fs');
    fs.writeFileSync('tools/_rc-out.txt', lines.join('\n'), 'utf8');
    fsOk = 'yes';
  } catch (e) {
    fsOk = 'err:' + e.message;
  }
  console.log('LOG_TEST_VISIBLE');
  return 'fs=' + fsOk + ' lines=' + lines.length;
}
