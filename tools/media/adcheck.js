// Run in a tab of a real site. For each URL: blocked (the request failed),
// neutered (uBlock answered with its own harmless stand-in) or loaded.
Promise.all([
  'https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js',
  'https://www.googletagmanager.com/gtag/js?id=G-TEST',
  'https://www.google-analytics.com/analytics.js',
  'https://securepubads.g.doubleclick.net/tag/js/gpt.js',
  'https://static.doubleclick.net/instream/ad_status.js',
  'https://connect.facebook.net/en_US/fbevents.js',
  'https://example.org/',
].map(u => fetch(u, {mode: 'no-cors', cache: 'no-store'}).then(
  r => [u, r.url.startsWith('data:') ? 'neutered' : 'loaded'],
  e => [u, 'blocked'])))
