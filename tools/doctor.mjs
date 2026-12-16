// Doctor: cek versi node, opencode, dan endpoint 9router sebelum jalan.
import { execSync } from 'node:child_process';

const check = (label, fn) => {
  try { console.log(`OK   ${label}: ${fn()}`); }
  catch (e) { console.log(`FAIL ${label}: ${e.message.split('\n')[0]}`); }
};
check('node', () => process.version);
check('opencode', () => execSync('opencode --version', { encoding: 'utf8' }).trim());
check('git', () => execSync('git --version', { encoding: 'utf8' }).trim());

const base = process.argv[2] || 'http://localhost:20128/v1';
try {
  const res = await fetch(`${base}/models`);
  const data = await res.json();
  console.log(`OK   9router: ${data.data?.length || 0} models di ${base}`);
} catch (e) {
  console.log(`FAIL 9router: ${e.message} (${base})`);
}
