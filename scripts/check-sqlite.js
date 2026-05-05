import { createRequire } from 'module';
import { execSync } from 'child_process';

const require = createRequire(import.meta.url);

try {
  // Attempt to require the better-sqlite3 native module
  require('better-sqlite3');
} catch (err) {
  // If we get an ERR_DLOPEN_FAILED because it was compiled against a different Node.js
  // ABI (e.g. from an electron build), we automatically rebuild it for the local node.
  if (err.code === 'ERR_DLOPEN_FAILED' && err.message.includes('NODE_MODULE_VERSION')) {
    console.log('🔄 Native module mismatch detected. Rebuilding better-sqlite3 for your local Node.js version...');
    execSync('npm rebuild better-sqlite3', { stdio: 'inherit' });
    console.log('✅ Rebuild complete.');
  } else {
    // Some other error occurred
    throw err;
  }
}
