// Plugin loader: muat modul uji dari folder plugins-example/ (atau --dir).
// Tiap plugin: export default { name, tests: [...] } atau { name, run(ctx) }.
import { readdir } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export async function loadPlugins(dir = 'plugins-example') {
  const files = (await readdir(dir)).filter((f) => f.endsWith('.mjs') || f.endsWith('.js'));
  const plugins = [];
  for (const file of files) {
    const mod = await import(pathToFileURL(resolve(join(dir, file))).href);
    const plugin = mod.default;
    if (!plugin?.name) { console.warn(`skip ${file}: tidak ada export default { name }`); continue; }
    plugins.push(plugin);
  }
  return plugins;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const plugins = await loadPlugins(process.argv[2]);
  for (const p of plugins) console.log(`plugin: ${p.name} (${p.tests?.length || 0} tests)`);
}
