// Genera config.js a partir de variables de entorno y arma la carpeta dist/ que se publica.
//   En tu equipo: lee el archivo .env        ->  node build.mjs
//   En Vercel:    lee las Environment Variables del proyecto (se ejecuta solo, ver vercel.json)
import { cpSync, existsSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';

if (existsSync('.env')) process.loadEnvFile('.env');

const url = (process.env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
const key = (process.env.SUPABASE_KEY || '').trim();

function fallo(mensaje) {
  console.error('\n✖ ' + mensaje + '\n');
  process.exit(1);
}

function esClaveSecreta(k) {
  if (k.startsWith('sb_secret_')) return true;
  try {
    return JSON.parse(Buffer.from(k.split('.')[1], 'base64url').toString()).role === 'service_role';
  } catch {
    return false;
  }
}

if (!url || !key) {
  fallo('Faltan SUPABASE_URL y/o SUPABASE_KEY. Complétalas en .env (en tu equipo) o en Settings > Environment Variables (en Vercel).');
}
if (!/^https:\/\/[^\s/]+$/.test(url)) {
  fallo('SUPABASE_URL no parece una URL de proyecto (ejemplo: https://abcdefghijkl.supabase.co).');
}
if (esClaveSecreta(key)) {
  fallo('SUPABASE_KEY es una clave secreta (secret / service_role). Esta web es pública: usa la publishable key o la anon key.');
}

function entero(nombre, porDefecto) {
  const crudo = (process.env[nombre] || '').trim();
  if (!crudo) return porDefecto;
  const n = Number(crudo);
  if (!Number.isInteger(n) || n < 0) fallo(nombre + ' debe ser un número entero (ejemplo: ' + porDefecto + ').');
  return n;
}

const config = {
  supabaseUrl: url,
  supabaseKey: key,
  presupuestoMin: entero('PRESUPUESTO_MIN', 15000),
  presupuestoMax: entero('PRESUPUESTO_MAX', 20000),
};

const contenido =
  '// Archivo generado por build.mjs a partir de las variables de entorno. No lo edites a mano.\n' +
  'window.AMIGO_CONFIG = ' + JSON.stringify(config, null, 2) + ';\n';

writeFileSync('config.js', contenido);

rmSync('dist', { recursive: true, force: true });
mkdirSync('dist');
cpSync('index.html', 'dist/index.html');
cpSync('config.js', 'dist/config.js');
cpSync('assets', 'dist/assets', { recursive: true });

console.log('✔ config.js generado y dist/ listo (' + new URL(url).host + ').');
