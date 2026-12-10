import asyncio, json
from playwright.async_api import async_playwright
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path='/usr/bin/google-chrome', args=['--no-sandbox'])
        ctx = await b.new_context(viewport={'width':1360,'height':900}, locale='es-ES', accept_downloads=True)
        pg = await ctx.new_page(); errs=[]
        pg.on('console', lambda m: errs.append(m.text) if m.type=='error' else None); pg.on('pageerror', lambda e: errs.append(str(e)))
        await pg.goto('http://localhost:8765/admin'); await pg.wait_for_selector('#p-entrar:not([hidden])')
        await pg.fill('#e-clave','clave-de-pruebas-1'); await pg.click('#b-entrar'); await pg.wait_for_selector('#p-panel:not([hidden])')
        await pg.click('[data-p="llaves"]')
        inp = pg.locator('td input[data-nombre]')
        await inp.nth(0).fill('Laura Pérez'); await inp.nth(0).press('Tab'); await pg.wait_for_timeout(150)
        await pg.locator('td input[data-nombre]').nth(1).fill('=Iván "el de barra"'); await pg.locator('td input[data-nombre]').nth(1).press('Tab'); await pg.wait_for_timeout(150)
        async with pg.expect_download() as dl: await pg.click('#b-descargar')
        d = await dl.value; await d.save_as('/tmp/copia2.json'); j=json.load(open('/tmp/copia2.json'))
        print(d.suggested_filename, '| claves:', list(j.keys())); print('confirmadas:', json.dumps(j['confirmadas'], ensure_ascii=False)[:420])
        await pg.click('[data-p="confirmadas"]')
        async with pg.expect_download() as dl: await pg.click('#b-calendario')
        d = await dl.value; await d.save_as('/tmp/cal.csv'); print(d.suggested_filename); print(open('/tmp/cal.csv','rb').read()[:3]); print(open('/tmp/cal.csv',encoding='utf-8-sig').read())
        # la copia nueva se puede volver a cargar
        await pg.evaluate("localStorage.removeItem('vac_personas')"); await pg.reload(); await pg.wait_for_selector('#p-panel:not([hidden])')
        await pg.click('[data-p="llaves"]'); await pg.set_input_files('#f-copia','/tmp/copia2.json'); await pg.wait_for_selector('.bien'); print(await pg.inner_text('.bien'))
        print('ERRORES:', errs); await b.close()
asyncio.run(main())
