# Prueba de: días apuntados a mano por el admin, tarjetas que llevan al calendario,
# botón de calendario a la altura de la etiqueta y sin zoom por doble toque.
# Se ejecuta después de ver_trabajador.py y ver_admin.py (usa los datos que dejan).
import asyncio, json
from playwright.async_api import async_playwright
OUT='/tmp/capturas/'
async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch(executable_path='/usr/bin/google-chrome', args=['--no-sandbox'])
        errs=[]
        def oir(pg):
            pg.on('console', lambda m: errs.append(m.text) if m.type=='error' else None); pg.on('pageerror', lambda e: errs.append(str(e)))

        # ---------------- ADMIN ----------------
        ctx = await b.new_context(viewport={'width':1360,'height':950}, device_scale_factor=1.5, locale='es-ES')
        pg = await ctx.new_page(); oir(pg)
        await pg.goto('http://localhost:8765/admin'); await pg.wait_for_selector('#p-entrar:not([hidden])')
        await pg.fill('#e-clave','clave-de-pruebas-1'); await pg.click('#b-entrar'); await pg.wait_for_selector('#p-panel:not([hidden])')
        print('touch-action admin:', await pg.evaluate("[getComputedStyle(document.body).touchAction, getComputedStyle(document.querySelector('#mes-sig')).touchAction]"))
        await pg.click('[data-p="llaves"]')
        for i,n in enumerate(['Laura Pérez','Dani Ruiz','Marta Gil','Iván Soto','Carla Vidal']):
            inp = pg.locator('td input[data-nombre]').nth(i); await inp.fill(n); await inp.press('Tab'); await pg.wait_for_timeout(120)
        await pg.wait_for_timeout(350)
        print('botones Días en la tabla:', await pg.locator('td [data-persona]').count(), '| calendario oculto en Llaves:', await pg.is_hidden('.cal'))
        # crear a alguien que ya había mandado sus vacaciones por correo
        await pg.fill('#l-nombre','Pepa Ruiz'); await pg.select_option('#l-grupo','sala'); await pg.click('#f-llave button')
        await pg.wait_for_selector('#izq .nueva'); llave = await pg.inner_text('#izq .nueva code')
        await pg.click('#izq .nueva [data-persona]')
        await pg.wait_for_selector('.p-cab')
        print('ficha:', await pg.inner_text('.p-cab h2'), '|', await pg.inner_text('.p-cab .grupo'), '|', await pg.inner_text('.p-cab + .dato'), '| calendario visible:', await pg.is_visible('.cal'))
        print('vacío:', await pg.inner_text('#izq .vacio'), '| guardar desactivado:', await pg.is_disabled('[data-guardar="0"]'))
        async def ir_a(mes):
            for _ in range(12):
                t = await pg.inner_text('#mes-titulo')
                if t.startswith(mes): return
                await pg.click('#mes-sig' if ['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre'].index(mes) > ['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre'].index(t.split()[0]) else '#mes-ant')
        # dos semanas de marzo, de una vez
        await ir_a('Marzo')
        await pg.click('[data-dia="2027-03-03"]'); await pg.click('[data-dia="2027-03-19"]')
        print('marcadas:', await pg.locator('.cd.elegido').count(), '|', await pg.inner_text('.marcado'))
        await pg.click('[data-dia="2027-03-20"]'); print('tocar otra vez la quita:', await pg.locator('.cd.elegido').count()); await pg.click('[data-dia="2027-03-15"]')
        await pg.screenshot(path=OUT+'d1_marcando.png')
        await pg.click('[data-guardar="0"]'); await pg.wait_for_selector('#izq .bien')
        print('guardado:', await pg.inner_text('#izq .bien'))
        print('sus días:', [t.replace('\n',' | ') for t in await pg.locator('.suyos li > div:first-child').all_inner_texts()], '|', await pg.inner_text('.p-cab + .dato'))
        print('en el calendario salen como suyos:', await pg.locator('.cd.suyo').count(), '| marcas limpias:', await pg.locator('.cd.elegido').count())
        # semana que choca con Laura (sala, 5–11 julio, confirmada)
        await ir_a('Julio'); await pg.click('[data-dia="2027-07-07"]'); await pg.click('[data-guardar="0"]')
        await pg.wait_for_selector('#izq .franja[role=alert]')
        print('aviso:', (await pg.inner_text('#izq .franja[role=alert]')).replace('\n',' | '))
        print('no se ha guardado todavía:', await pg.locator('.suyos li').count() == 2, '| botón normal oculto:', await pg.locator('[data-guardar="0"]').count() == 0)
        await pg.screenshot(path=OUT+'d2_aviso.png')
        await pg.click('[data-guardar="1"]'); await pg.wait_for_selector('#izq .bien')
        print('forzado:', await pg.inner_text('#izq .bien'), '| filas:', await pg.locator('.suyos li').count(), '|', await pg.inner_text('.p-cab + .dato'))
        print('marca de choque:', await pg.locator('.cd.choque').count(), 'días | leyenda:', await pg.is_visible('#ley-choque'), '| fila:', (await pg.locator('.suyos li').nth(2).inner_text()).replace('\n',' | ')[:80])
        # días sueltos: 4 (pasa del cupo de 3)
        await pg.click('[data-tipo="dias"]'); await ir_a('Octubre')
        for d in ['2027-10-05','2027-10-06','2027-10-07','2027-10-14']: await pg.click(f'[data-dia="{d}"]')
        print('sueltos marcados:', await pg.inner_text('.marcado'))
        await pg.click('[data-guardar="0"]'); await pg.wait_for_selector('#izq .franja[role=alert]')
        print('aviso cupo:', (await pg.inner_text('#izq .franja[role=alert] li')))
        await pg.click('[data-dia="2027-10-14"]'); print('al cambiar las marcas se va el aviso:', await pg.locator('#izq .franja[role=alert]').count() == 0)
        await pg.click('[data-guardar="0"]'); await pg.wait_for_selector('#izq .bien'); print('sueltos:', await pg.inner_text('#izq .bien'), '|', await pg.inner_text('.p-cab + .dato'))
        # un día que ya tiene
        await pg.click('[data-dia="2027-10-06"]'); print('día repetido:', await pg.inner_text('#izq .error'))
        # cambiar la semana 1–7 marzo por la 22–28 marzo
        await pg.locator('[data-cambiar]').first.click()
        print('cambiando:', await pg.inner_text('#izq h3.subt >> nth=1'), '| mes:', await pg.inner_text('#mes-titulo'), '| precargada:', await pg.locator('.cd.elegido').count(), '| fila resaltada:', await pg.locator('.suyos li.en-cambio').count())
        await pg.click('[data-dia="2027-03-24"]'); print('marcado:', await pg.inner_text('.marcado'))
        await pg.screenshot(path=OUT+'d3_cambiando.png')
        await pg.click('[data-guardar="0"]'); await pg.wait_for_selector('#izq .bien')
        print('cambio:', await pg.inner_text('#izq .bien'), '|', await pg.locator('.suyos .s-fecha').all_inner_texts(), '|', await pg.inner_text('.p-cab + .dato'))
        # quitar (dos toques) la de julio
        q = pg.locator('.suyos li', has_text='julio').locator('[data-accion="anular"]')
        await q.click(); print('quitar 1er toque:', await q.inner_text()); await q.click(); await pg.wait_for_timeout(600)
        print('tras quitar:', await pg.locator('.suyos .s-fecha').all_inner_texts(), '| choques:', await pg.locator('.cd.choque').count(), '| leyenda choque:', await pg.is_visible('#ley-choque'))
        await pg.screenshot(path=OUT+'d4_ficha.png', full_page=True)
        # refresco automático no pierde las marcas
        await pg.click('[data-tipo="semana"]'); await ir_a('Abril'); await pg.click('[data-dia="2027-04-14"]')
        await pg.evaluate("document.dispatchEvent(new Event('visibilitychange'))"); await pg.wait_for_timeout(700)
        print('tras refrescar siguen las marcas:', await pg.locator('.cd.elegido').count(), '|', await pg.inner_text('.marcado'))
        await pg.click('[data-limpiar]'); print('quitar las marcas:', await pg.locator('.cd.elegido').count())
        # volver y tabla
        await pg.click('[data-volver]'); await pg.wait_for_selector('#f-llave')
        fila = pg.locator('tr', has=pg.locator('input[value="Pepa Ruiz"]'))
        print('tabla, Pepa:', await fila.locator('.pedido').inner_text(), '| calendario oculto:', await pg.is_hidden('.cal'))
        # escribir un nombre y pulsar "Días" sin salir antes del campo
        inp = pg.locator('td input[data-nombre]').nth(5); await inp.fill('Nuria Costa'); await pg.locator('td [data-persona]').nth(5).click()
        await pg.wait_for_selector('.p-cab'); print('nombre + Días seguidos:', await pg.inner_text('.p-cab h2'))
        # desde Confirmadas
        await pg.click('[data-p="confirmadas"]')
        tj = pg.locator('.tarjeta', has_text='Pepa Ruiz').first
        print('tarjeta confirmada de Pepa:', (await tj.locator('.t-fecha button').inner_text()), '| botones:', await tj.locator('.t-botones button').all_inner_texts())
        await tj.locator('[data-persona]').click(); await pg.wait_for_selector('.p-cab')
        print('abre la ficha cambiando:', await pg.inner_text('.p-cab h2'), '|', await pg.inner_text('#izq h3.subt >> nth=1'), '| marcadas:', await pg.locator('.cd.elegido').count())
        await pg.click('[data-no-cambiar]'); print('no cambiar:', await pg.locator('.cd.elegido').count(), '|', await pg.inner_text('#izq h3.subt >> nth=1'))
        # pendiente de otra persona: confirmar desde su ficha
        await pg.click('[data-volver]'); await pg.locator('tr', has=pg.locator('input[value="Carla Vidal"]')).locator('[data-persona]').click(); await pg.wait_for_selector('.p-cab')
        print('ficha de Carla:', [t.replace('\n',' | ') for t in await pg.locator('.suyos li').all_inner_texts()])
        await pg.set_viewport_size({'width':390,'height':844}); await pg.screenshot(path=OUT+'d5_ficha_movil.png', full_page=True)
        print('móvil: ancho de página', await pg.evaluate('document.documentElement.scrollWidth'))
        await ctx.close()

        # ---------------- TRABAJADOR (Pepa entra con su llave) ----------------
        ctx = await b.new_context(viewport={'width':390,'height':844}, device_scale_factor=2, locale='es-ES', has_touch=True, is_mobile=True, accept_downloads=True)
        pg = await ctx.new_page(); oir(pg)
        await pg.goto('http://localhost:8765/'); await pg.wait_for_selector('#p-acceso:not([hidden])')
        print('touch-action portal:', await pg.evaluate("[getComputedStyle(document.body).touchAction, getComputedStyle(document.querySelector('#mes-sig')).touchAction, document.querySelector('meta[name=viewport]').content]"))
        await pg.fill('#llave', llave); await pg.click('#b-entrar'); await pg.wait_for_selector('#p-app:not([hidden])')
        print('Pepa ve:', await pg.inner_text('#chip'))
        await pg.click('#n-peticiones')
        print('tarjetas:', await pg.locator('.tarjeta h3').all_inner_texts(), '| sellos:', await pg.locator('.sello').all_inner_texts())
        alt = await pg.evaluate("[...document.querySelectorAll('.tarjeta')].map(t => [t.querySelector('.sello').getBoundingClientRect().height, (t.querySelector('[data-calendario]')||t.querySelector('.sello')).getBoundingClientRect().height, t.querySelector('.sello').getBoundingClientRect().top === (t.querySelector('[data-calendario]')||t.querySelector('.sello')).getBoundingClientRect().top])")
        print('alturas [etiqueta, botón, misma línea]:', alt)
        await pg.screenshot(path=OUT+'d6_peticiones.png', full_page=True)
        # el botón de calendario descarga y NO cambia de pantalla
        async with pg.expect_download() as dl: await pg.locator('[data-calendario]').first.tap()
        print('descarga:', (await dl.value).suggested_filename, '| sigue en Mis peticiones:', await pg.is_visible('#v-peticiones'))
        # tocar la tarjeta lleva al calendario, en su mes
        await pg.locator('.tarjeta', has_text='octubre').tap(position={'x':150,'y':40})
        print('tras tocar tarjeta -> calendario visible:', await pg.is_visible('#v-calendario'), '| mes:', await pg.inner_text('#mes-titulo'), '| señalados:', await pg.locator('.dia.foco').count(), '| pestaña:', await pg.get_attribute('#n-calendario','aria-current'))
        await pg.screenshot(path=OUT+'d7_calendario_foco.png')
        await pg.wait_for_timeout(3700); print('la señal se quita sola:', await pg.locator('.dia.foco').count() == 0)
        await pg.click('#n-peticiones'); await pg.locator('.tarjeta', has_text='marzo').first.locator('h3 button').tap()
        print('otra tarjeta:', await pg.inner_text('#mes-titulo'), '| señalados:', await pg.locator('.dia.foco').count())
        # tocar muchas veces seguidas la flecha: avanza un mes por toque
        for _ in range(6): await pg.locator('#mes-sig').tap()
        print('6 toques seguidos en la flecha:', await pg.inner_text('#mes-titulo'), '| escala de la página:', await pg.evaluate('window.visualViewport.scale'))
        await ctx.close()
        print('ERRORES:', errs); await b.close()
asyncio.run(main())
