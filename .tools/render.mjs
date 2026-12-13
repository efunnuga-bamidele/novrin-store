import { Resvg } from '@resvg/resvg-js';
import { readFileSync, writeFileSync } from 'node:fs';
const [,, src, out, size] = process.argv;
const png = new Resvg(readFileSync(src), { fitTo: { mode: 'width', value: Number(size) }, background: 'rgba(0,0,0,0)' }).render().asPng();
writeFileSync(out, png);
console.log(out, png.length);
