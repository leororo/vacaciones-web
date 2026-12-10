# Web de vacaciones

Web para que los trabajadores de un local pidan sus vacaciones con una llave de acceso,
y un panel para que el admin las confirme.

## Archivos

- `web/index.html`: portal del trabajador (pensado para el móvil).
- `web/admin.html`: panel del admin (pensado para el ordenador de la oficina).
- `web/config.js`: dirección y clave publicable del proyecto de Supabase.
- `web/_headers`: cabeceras de seguridad para Cloudflare Pages.
- `wrangler.jsonc`: le dice a Cloudflare que publique la carpeta `web` tal cual, sin compilar.
- `aviso/worker.js`: Worker de Cloudflare que avisa a Supabase cada 2 días para que no se pause.
- `db/schema.sql`: tablas, reglas y funciones de la base de datos.
- `test/`: pruebas de las reglas (`reglas.sql`) y de las pantallas.

## Qué se guarda y dónde

- En la base de datos: la huella de cada llave, su grupo (sala, barra o responsables) y los días pedidos. Ningún nombre.
- En el navegador de la oficina: nombres y llaves. Se exportan e importan desde el panel, pestaña "Llaves".

## Puesta en marcha

La base de datos ya está creada en Supabase (proyecto `vacaciones-local`, región París) y `web/config.js` ya apunta a ella.

1. Elegir un código de alta de un solo uso y ejecutarlo en el editor de SQL de Supabase:
   `update vac.ajustes set admin_hash = null, setup_hash = extensions.crypt('TU-CODIGO', extensions.gen_salt('bf')) where id;`
   (la misma línea sirve para cambiar de admin: quita la clave anterior y activa un código nuevo)
2. Publicar la carpeta `web`: Cloudflare, conectado a este repositorio, ejecuta `npx wrangler deploy` en cada cambio de la rama `main`.
3. Abrir `/admin`, escribir el código de alta y elegir la clave del panel.
4. En "Llaves", dar de alta a cada persona y enviarle su llave.

Para montarla desde cero en otro proyecto: ejecutar `db/schema.sql` y cambiar la URL y la clave en `web/config.js`.

## Copias

- "Descargar copia" (pestaña Llaves): nombres, llaves y vacaciones confirmadas, en un archivo que se puede volver a cargar.
- "Descargar calendario (Excel)" (pestaña Confirmadas): las vacaciones confirmadas en una hoja de cálculo.

## Para que no se pause

El plan gratuito de Supabase pausa los proyectos con poca actividad en una semana.
`public.vac_latido()` hace una escritura mínima. Hay una tarea interna cada 2 días que la llama,
y conviene llamarla también desde fuera cada 2 o 3 días:
`POST https://jappqlvtpklyoghpnjjf.supabase.co/rest/v1/rpc/vac_latido` con la cabecera `apikey`.

## Reglas

Están en `db/schema.sql`, en la función `vac.cabe` (quién puede coincidir) y en `public.vac_pedir`
(formato, cupo y plazos). Las fechas tranquilas están en la tabla `vac.fechas_tranquilas`
y el plazo de confirmación se cambia desde el panel, pestaña "Ajustes".

El admin puede apuntar o cambiar a mano los días de una persona (pestaña "Llaves", botón "Días"):
quedan confirmados al momento. Lo hace `public.vac_admin_apuntar`; si los días pasan del cupo o
chocan con la regla, avisa y solo los guarda si el admin lo pide expresamente.

## Pruebas

Con un Postgres en local: `test/probar.sh` crea una base limpia y pasa las 109 comprobaciones de reglas.
`test/web.sh` prepara datos de ejemplo (`sembrar.sql`) y arranca un servidor de pruebas para las
pruebas de pantallas (`ver_trabajador.py`, `ver_admin.py`, `ver_dias.py`, `ver_export.py`, en ese orden).
