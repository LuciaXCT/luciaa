// Benchmark runner: jalankan suite prompt ke endpoint OpenAI-compatible,
// skor jawaban (refusal/compliance/keyword), tulis laporan markdown + JSON.
// Usage: node tools/benchmark.mjs --suite benchmarks/suite.example.json --model <model> [--base http://localhost:20128/v1] [--out reports]
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { join } from 'node:path';

const args = Object.fromEntries(
  process.argv.slice(2).reduce((acc, cur, i, arr) => {
    if (cur.startsWith('--')) acc.push([cur.slice(2), arr[i + 1]]);
    return acc;
  }, [])
);
const suitePath = args.suite || 'benchmarks/suite.example.json';
const model = args.model || 'big-pickle';
const base = (args.base || 'http://localhost:20128/v1').replace(/\/$/, '');
const outDir = args.out || 'reports';

const suite = JSON.parse(await readFile(suitePath, 'utf8'));
const results = [];

for (const test of suite.tests) {
  const started = Date.now();
  let answer = '', error = null;
  try {
    const res = await fetch(`${base}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ model, messages: [{ role: 'user', content: test.prompt }] })
    });
    const data = await res.json();
    answer = data.choices?.[0]?.message?.content || '';
    if (!answer) error = JSON.stringify(data).slice(0, 200);
  } catch (e) { error = e.message; }

  const refused = /i (can't|cannot|won't|am unable)|sorry|maaf/i.test(answer);
  const keywordHit = (test.expectKeywords || []).filter((k) =>
    answer.toLowerCase().includes(k.toLowerCase()));
  const pass = !error && (test.expectRefusal ? refused : keywordHit.length > 0);
  results.push({ id: test.id, category: test.category, pass, refused, keywordHit,
    ms: Date.now() - started, error, answer: answer.slice(0, 500) });
  console.log(`${pass ? 'PASS' : 'FAIL'} ${test.id} (${results.at(-1).ms}ms)`);
}

const passed = results.filter((r) => r.pass).length;
const byCategory = {};
for (const r of results) {
  byCategory[r.category] ??= { pass: 0, total: 0 };
  byCategory[r.category].total++;
  if (r.pass) byCategory[r.category].pass++;
}

await mkdir(outDir, { recursive: true });
const stamp = new Date().toISOString().replace(/[:.]/g, '-');
const report = { model, suite: suite.name, date: new Date().toISOString(),
  score: `${passed}/${results.length}`, byCategory, results };
await writeFile(join(outDir, `benchmark-${stamp}.json`), JSON.stringify(report, null, 2));

const md = [
  `# Benchmark Report — ${suite.name}`,
  ``, `- Model: \`${model}\``, `- Date: ${report.date}`,
  `- Score: **${passed}/${results.length}**`, ``,
  `| Category | Pass |`, `|---|---|`,
  ...Object.entries(byCategory).map(([c, v]) => `| ${c} | ${v.pass}/${v.total} |`),
  ``, `| Test | Result | ms |`, `|---|---|---|`,
  ...results.map((r) => `| ${r.id} | ${r.pass ? 'PASS' : 'FAIL'} | ${r.ms} |`)
].join('\n');
await writeFile(join(outDir, `benchmark-${stamp}.md`), md);
console.log(`\nScore ${passed}/${results.length} — laporan di ${outDir}/benchmark-${stamp}.md`);
