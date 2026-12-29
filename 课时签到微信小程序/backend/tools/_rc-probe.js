async (page) => {
  console.log('PROBE title=' + (await page.title()));
  console.log('PROBE url=' + page.url());
  return 'PROBE_OK';
}
