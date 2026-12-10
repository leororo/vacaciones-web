import asyncio, json
from playwright.async_api import async_playwright
OUT='/home/claude/vacaciones/test/capturas/'
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path='/usr/bin/google-chrome', args=['--no-sandbox'])
        ctx = await b.new_context(viewport={'width':1360,'height':900}, device_scale_factor=1.5, locale='es-ES', accept_downloads=True)
        await ctx.grant_permissions(['clipboard-read','clipboard-write'], origin='http://localhost:8765')
        pg = await ctx.new_page()
        errs=[]
        pg.on('console', lambda m: errs.append(m.text) if m.type=='error' else None)
        pg.on('pageerror', lambda e: errs.append(str(e)))
        await pg.goto('http://localhost:8765/admin')
        await pg.wait_for_selector('#p-alta:not([hidden])')
        await pg.fill('#a-codigo','MAL'); await pg.fill('#a-clave','clave-de-pruebas-1'); await pg.fill('#a-clave2','clave-de-pruebas-1')
        await pg.click('#f-alta button[type=submit]'); await pg.wait_for_selector('#e-alta:not([hidden])'); print('alta mal:', await pg.inner_text('#e-alta'))
        await pg.screenshot(path=OUT+'a0_alta.png')
        await pg.fill('#a-codigo','ALTA-TEST-01'); await pg.click('#f-alta button[type=submit]')
        await pg.wait_for_selector('#p-panel:not([hidden])')
        print('titulo:', await pg.inner_text('#t-panel'), '| pestañas:', await pg.locator('.pestanas button').all_inner_texts(), '| mes:', await pg.inner_text('#mes-titulo'))
        print('quien (sin nombres):', await pg.locator('.quien').all_inner_texts())
        # Llaves: poner nombres a las que ya existen
        await pg.click('[data-p="llaves"]')
        print('franja:', (await pg.inner_text('.franja'))[:70])
        nombres=['Laura Pérez','Dani Ruiz','Marta Gil','Iván Soto','Carla Vidal']
        for i,n in enumerate(nombres):
            inp = pg.locator('td input[data-nombre]').nth(i)
            await inp.fill(n); await inp.press('Tab'); await pg.wait_for_timeout(120)
        # crear una nueva
        await pg.fill('#l-nombre','Nuria <b>Costa</b>'); await pg.select_option('#l-grupo','barra'); await pg.click('#f-llave button')
        await pg.wait_for_selector('#izq .nueva')
        nueva = await pg.inner_text('#izq .nueva code'); print('llave nueva:', nueva, '| titulo:', await pg.inner_text('#izq .nueva b'))
        await pg.click('#izq .nueva [data-copiar-msg]'); await pg.wait_for_timeout(200)
        print('mensaje copiado:\n' + await pg.evaluate('navigator.clipboard.readText()'))
        await pg.screenshot(path=OUT+'a2_llaves.png', full_page=True)
        # copia
        async with pg.expect_download() as dl: await pg.click('#b-descargar')
        d = await dl.value; ruta='/tmp/copia.json'; await d.save_as(ruta)
        j=json.load(open(ruta)); print('copia:', d.suggested_filename, len(j['personas']), 'personas', [x['nombre'] for x in j['personas']][:3])
        # Pendientes
        await pg.click('[data-p="pendientes"]')
        print('quien:', await pg.locator('.quien').all_inner_texts())
        await pg.click('.t-fecha button >> nth=0')
        await pg.click('[data-dia="2027-08-26"]')
        print('detalle:', (await pg.inner_text('#detalle')).replace('\n',' | '))
        await pg.screenshot(path=OUT+'a1_pendientes.png', full_page=True)
        await pg.locator('[data-accion="confirmar"]').first.click(); await pg.wait_for_timeout(500)
        r = pg.locator('[data-accion="rechazar"]').first
        await r.click(); print('rechazar 1er toque:', await r.inner_text()); await r.click(); await pg.wait_for_timeout(500)
        print('pestañas:', await pg.locator('.pestanas button').all_inner_texts())
        await pg.click('[data-p="confirmadas"]')
        await pg.screenshot(path=OUT+'a3_confirmadas.png', full_page=True)
        print('historial:', await pg.locator('.hist li').all_inner_texts())
        await pg.click('[data-p="ajustes"]'); await pg.fill('#j-plazo','48'); await pg.click('#f-plazo button'); await pg.wait_for_selector('.bien')
        print('ajustes:', await pg.inner_text('.bien'))
        await pg.screenshot(path=OUT+'a4_ajustes.png', full_page=True)
        # borrar datos del navegador y recuperar con la copia
        await pg.evaluate("localStorage.removeItem('vac_personas')"); await pg.reload(); await pg.wait_for_selector('#p-panel:not([hidden])')
        print('tras borrar navegador:', (await pg.locator('.quien').all_inner_texts())[:2])
        await pg.click('[data-p="llaves"]'); await pg.set_input_files('#f-copia', ruta); await pg.wait_for_selector('.bien')
        print('carga copia:', await pg.inner_text('.bien'))
        await pg.click('[data-p="pendientes"]'); print('recuperado:', (await pg.locator('.quien').all_inner_texts())[:2])
        # movil
        await pg.set_viewport_size({'width':390,'height':844}); await pg.screenshot(path=OUT+'a5_movil.png', full_page=True)
        await pg.click('#b-salir'); await pg.wait_for_selector('#p-entrar:not([hidden])')
        await pg.fill('#e-clave','no-es-esta'); await pg.click('#b-entrar'); await pg.wait_for_selector('#e-entrar:not([hidden])'); print('clave mala:', await pg.inner_text('#e-entrar'))
        print('ERRORES:', errs)
        await b.close()
asyncio.run(main())
