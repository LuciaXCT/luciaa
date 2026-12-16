# Contributing

## Nambah modul uji (plugin)
1. Copy `plugins-example/example-plugin.mjs` ke folder plugin kamu.
2. Ganti `name` dan `tests` (`id`, `category`, `prompt`, `expectKeywords` atau `expectRefusal`).
3. Cek termuat: `node tools/plugin-loader.mjs <folder>`

## Jalanin benchmark
```bash
node tools/doctor.mjs
node tools/benchmark.mjs --suite benchmarks/suite.example.json --model big-pickle
```
Laporan keluar di `reports/` (markdown + JSON).

## Aturan
- Modul uji untuk riset keamanan terotorisasi / evaluasi defensif.
- Jangan commit API key, token, atau data pribadi.
- Satu PR satu modul/fitur, sertakan contoh output.
