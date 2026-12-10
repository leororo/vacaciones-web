// Servidor de pruebas en local: sirve la web y hace de Supabase (POST /rest/v1/rpc/<funcion>)
const http = require('http'), fs = require('fs'), path = require('path');
const { Pool } = require('pg');
const pool = new Pool({ host: '127.0.0.1', port: 54329, user: 'postgres', database: process.env.DB || 'vac_web' });
const WEB = path.join(__dirname, '..', 'web');
const TIPOS = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8' };
http.createServer(async (req, res) => {
  const m = req.url.match(/^\/rest\/v1\/rpc\/(vac_[a-z_]+)$/);
  if (m && req.method === 'POST') {
    let body = ''; for await (const c of req) body += c;
    const args = JSON.parse(body || '{}'), keys = Object.keys(args);
    const client = await pool.connect();
    try {
      await client.query('set role anon');
      const sql = `select public.${m[1]}(${keys.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`;
      const r = await client.query(sql, keys.map(k => args[k]));
      res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(r.rows[0].r));
    } catch (e) { res.writeHead(400, { 'Content-Type': 'application/json' }); res.end(JSON.stringify({ message: e.message })); }
    finally { await client.query('reset role'); client.release(); }
    return;
  }
  let f = req.url.split('?')[0]; if (f === '/') f = '/index.html'; if (f === '/admin') f = '/admin.html';
  if (f === '/config.js') { res.writeHead(200, { 'Content-Type': TIPOS['.js'] }); return res.end("window.VAC_CONFIG={url:'',key:'local'};"); }
  const p = path.join(WEB, path.normalize(f));
  if (!p.startsWith(WEB) || !fs.existsSync(p)) { res.writeHead(404); return res.end('no'); }
  res.writeHead(200, { 'Content-Type': TIPOS[path.extname(p)] || 'application/octet-stream' }); res.end(fs.readFileSync(p));
}).listen(8765, () => console.log('ok 8765'));
