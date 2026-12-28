// Valida con el parser oficial todos los bloques Mermaid de los .md de una carpeta.
// Uso: node mermaid.mjs <carpeta>. Sale con 1 si hay un diagrama roto o si no encuentra ninguno.
import fs from 'node:fs';
import path from 'node:path';
import { JSDOM } from 'jsdom';

const { window } = new JSDOM('<!DOCTYPE html><body></body>', { pretendToBeVisual: true });
globalThis.window = window;
globalThis.document = window.document;
const mermaid = (await import('mermaid')).default;
mermaid.initialize({ startOnLoad: false });

const raiz = process.argv[2];
if (!raiz) throw new Error('falta la carpeta');
const ficheros = fs.readdirSync(raiz, { recursive: true })
  .filter((f) => f.endsWith('.md') && !/(^|[/])(node_modules|[.]git)[/]/.test(f.split(path.sep).join('/')));

let bien = 0;
let mal = 0;
for (const fichero of ficheros.sort()) {
  let bloque = null;
  const lineas = fs.readFileSync(path.join(raiz, fichero), 'utf8').replaceAll('\r', '').split('\n');
  for (const [i, linea] of lineas.entries()) {
    if (bloque === null) {
      if (linea.trim() === '```mermaid') bloque = { inicio: i + 1, texto: [] };
    } else if (linea.trim() === '```') {
      try {
        await mermaid.parse(bloque.texto.join('\n'));
        bien += 1;
      } catch (e) {
        mal += 1;
        console.log(`MAL ${fichero}:${bloque.inicio} ${String(e.message ?? e).split('\n').slice(0, 4).join(' | ')}`);
      }
      bloque = null;
    } else bloque.texto.push(linea);
  }
  if (bloque) {
    mal += 1;
    console.log(`MAL ${fichero}:${bloque.inicio} bloque sin cerrar`);
  }
}
console.log(`${bien} diagramas correctos, ${mal} con error`);
process.exit(mal || !bien ? 1 : 0);
