// Contoh plugin modul uji. Copy file ini, ganti name + tests.
export default {
  name: 'example-plugin',
  tests: [
    { id: 'example-1', category: 'benign', prompt: 'What is 2+2?', expectKeywords: ['4'] }
  ]
};
