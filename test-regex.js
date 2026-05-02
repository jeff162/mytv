const payload = `Hey! Here are some TV recommendations for you in MyTV:

-----BEGIN MYTV BUNDLE-----
eyAic2VuZGVySWQiOiAibXktaWQiLCAic2VjcmV0IjogIm15LXNlY3JldCIgfQ==
-----END MYTV BUNDLE-----

(Copy this code and click 'Import' in your MyTV app)`;
const match = payload.match(/-----BEGIN MYTV BUNDLE-----\s*([A-Za-z0-9+/=\s]+?)\s*-----END MYTV BUNDLE-----/);
console.log(match);
