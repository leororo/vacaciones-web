// Aviso automático: cada 2 días hace una escritura mínima en Supabase
// para que el plan gratuito no pause el proyecto.
// Si abres la dirección de este Worker en el navegador, hace el aviso
// en ese momento y enseña la respuesta: {"ok":true,...} es que funciona.
const URL_AVISO = 'https://jappqlvtpklyoghpnjjf.supabase.co/rest/v1/rpc/vac_latido';
const CLAVE = 'sb_publishable_b-DdFcUwsk-B54SO91_vDA_mv09t9vT';

async function avisar() {
  const r = await fetch(URL_AVISO, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', apikey: CLAVE },
    body: '{}',
  });
  return { estado: r.status, respuesta: await r.text() };
}

export default {
  async scheduled(controller, env, ctx) {
    ctx.waitUntil(avisar());
  },
  async fetch() {
    const r = await avisar();
    return new Response(JSON.stringify(r), { headers: { 'Content-Type': 'application/json' } });
  },
};
