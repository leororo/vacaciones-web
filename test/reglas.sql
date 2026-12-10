-- Pruebas de las reglas. Se ejecutan como el rol "anon", igual que la web.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on

-- Preparación (como dueño): código de alta y tabla de resultados
update vac.ajustes set setup_hash = extensions.crypt('CODIGO-PRUEBA', extensions.gen_salt('bf', 6));
create table if not exists public.t_res (n serial, nombre text, ok boolean);
grant all on public.t_res to anon; grant all on sequence public.t_res_n_seq to anon;
create or replace function public.t(p_nombre text, p_ok boolean) returns void language sql as
$$ insert into public.t_res (nombre, ok) values (p_nombre, coalesce(p_ok, false)) $$;
create or replace function public.semana(p_lunes date) returns date[] language sql as
$$ select array_agg(d::date) from generate_series(p_lunes, p_lunes + 6, interval '1 day') d $$;

set role anon;

-- Permisos: la web no puede leer tablas ni piezas internas
do $$ begin
  begin perform * from vac.llaves; perform public.t('anon NO lee vac.llaves', false);
  exception when insufficient_privilege then perform public.t('anon NO lee vac.llaves', true); end;
  begin perform vac.es_admin('x'); perform public.t('anon NO llama a piezas internas', false);
  exception when insufficient_privilege then perform public.t('anon NO llama a piezas internas', true); end;
end $$;

-- Admin
select public.t('panel sin configurar', (public.vac_admin_inicio()->>'configurado') = 'false');
select public.t('alta con código malo falla', (public.vac_admin_configurar('MALO', 'clave-de-pruebas-1')->>'error') = 'codigo');
select public.t('alta con clave corta falla', (public.vac_admin_configurar('CODIGO-PRUEBA', 'corta')->>'error') = 'corta');
select public.t('alta correcta', (public.vac_admin_configurar('CODIGO-PRUEBA', 'clave-de-pruebas-1')->>'ok') = 'true');
select public.t('el código de alta no se puede reutilizar', (public.vac_admin_configurar('CODIGO-PRUEBA', 'otra-clave-larga')->>'error') = 'hecho');
select public.t('panel con clave mala falla', (public.vac_admin_panel('no-es')->>'error') = 'clave');
select public.t('crear llave con clave mala falla', (public.vac_admin_crear_llave('no-es', 'SALA-0001', 'sala')->>'error') = 'clave');

select public.t('crear ' || k, (public.vac_admin_crear_llave('clave-de-pruebas-1', k, g)->>'ok') = 'true')
from (values ('SALA-0001','sala'),('SALA-0002','sala'),('SALA-0003','sala'),('SALA-0004','sala'),
             ('BARR-0001','barra'),('BARR-0002','barra'),
             ('RESP-0001','responsables'),('RESP-0002','responsables')) v(k, g);
select public.t('llave repetida falla', (public.vac_admin_crear_llave('clave-de-pruebas-1', 'sala0001', 'sala')->>'error') = 'repetida');

-- Llaves
select public.t('llave inventada no entra', (public.vac_entrar('NOPE-9999')->>'error') = 'llave');
select public.t('llave en minúsculas y sin guion entra', (public.vac_entrar(' sala0001 ')->>'grupo') = 'sala');

-- A. Resto del año (semana 16–22 agosto)
select public.t('A1 sala pide semana de agosto', (public.vac_pedir('SALA-0001','semana',public.semana('2027-08-16'))->>'ok') = 'true');
select public.t('A2 segundo de sala, misma semana: NO', (public.vac_pedir('SALA-0002','semana',public.semana('2027-08-16'))->>'error') = 'ocupado');
select public.t('A3 barra, misma semana: SÍ (otro grupo)', (public.vac_pedir('BARR-0001','semana',public.semana('2027-08-16'))->>'ok') = 'true');
select public.t('A4 responsable, misma semana: NO (serían 3 grupos)', (public.vac_pedir('RESP-0001','semana',public.semana('2027-08-16'))->>'error') = 'ocupado');
select public.t('A5 segundo de barra: NO', (public.vac_pedir('BARR-0002','semana',public.semana('2027-08-16'))->>'error') = 'ocupado');
select public.t('A6 a otro de sala le sale ocupado el 16 y el 22', (public.vac_entrar('SALA-0002')->'bloqueados') @> '["2027-08-16","2027-08-22"]'::jsonb);
select public.t('A7 a un responsable también', (public.vac_entrar('RESP-0001')->'bloqueados') @> '["2027-08-18"]'::jsonb);
select public.t('A8 al que la pidió no le sale como ocupado', not ((public.vac_entrar('SALA-0001')->'bloqueados') @> '["2027-08-18"]'::jsonb));
select public.t('A9 día suelto de sala dentro de esa semana: NO', (public.vac_pedir('SALA-0002','dias',array['2027-08-18']::date[])->>'error') = 'ocupado');
select public.t('A10 semana siguiente libre para sala', (public.vac_pedir('SALA-0002','semana',public.semana('2027-08-23'))->>'ok') = 'true');

-- B. Fechas tranquilas (semana 11–17 enero)
select public.t('B1 sala 1', (public.vac_pedir('SALA-0001','semana',public.semana('2027-01-11'))->>'ok') = 'true');
select public.t('B2 sala 2: SÍ (hasta 2 de sala)', (public.vac_pedir('SALA-0002','semana',public.semana('2027-01-11'))->>'ok') = 'true');
select public.t('B3 sala 3: NO', (public.vac_pedir('SALA-0003','semana',public.semana('2027-01-11'))->>'error') = 'ocupado');
select public.t('B4 barra con 2 de sala: SÍ', (public.vac_pedir('BARR-0001','semana',public.semana('2027-01-11'))->>'ok') = 'true');
select public.t('B5 responsable además: NO (3 grupos)', (public.vac_pedir('RESP-0001','semana',public.semana('2027-01-11'))->>'error') = 'ocupado');
select public.t('B6 segundo de barra: NO', (public.vac_pedir('BARR-0002','semana',public.semana('2027-01-11'))->>'error') = 'ocupado');

-- B'. Noviembre: barra + responsable, y luego sala no cabe
select public.t('B7 barra en noviembre', (public.vac_pedir('BARR-0002','semana',public.semana('2027-11-08'))->>'ok') = 'true');
select public.t('B8 responsable con barra: SÍ', (public.vac_pedir('RESP-0001','semana',public.semana('2027-11-08'))->>'ok') = 'true');
select public.t('B9 sala además: NO (3 grupos)', (public.vac_pedir('SALA-0003','semana',public.semana('2027-11-08'))->>'error') = 'ocupado');
select public.t('B10 segundo responsable: NO', (public.vac_pedir('RESP-0002','semana',public.semana('2027-11-08'))->>'error') = 'ocupado');

-- C. Límites de las fechas tranquilas
select public.t('C1 1–7 feb: sala 1', (public.vac_pedir('SALA-0003','semana',public.semana('2027-02-01'))->>'ok') = 'true');
select public.t('C2 1–7 feb: sala 2 SÍ', (public.vac_pedir('SALA-0004','semana',public.semana('2027-02-01'))->>'ok') = 'true');
select public.t('C3 8–14 feb: sala 1', (public.vac_pedir('SALA-0003','semana',public.semana('2027-02-08'))->>'ok') = 'true');
select public.t('C4 8–14 feb: sala 2 NO (ya no es fecha tranquila)', (public.vac_pedir('SALA-0004','semana',public.semana('2027-02-08'))->>'error') = 'ocupado');
select public.t('C5 6–12 dic: sala 1', (public.vac_pedir('SALA-0003','semana',public.semana('2027-12-06'))->>'ok') = 'true');
select public.t('C6 6–12 dic: sala 2 SÍ', (public.vac_pedir('SALA-0004','semana',public.semana('2027-12-06'))->>'ok') = 'true');
select public.t('C7 13–19 dic: sala 1', (public.vac_pedir('SALA-0003','semana',public.semana('2027-12-13'))->>'ok') = 'true');
select public.t('C8 13–19 dic: sala 2 NO', (public.vac_pedir('SALA-0004','semana',public.semana('2027-12-13'))->>'error') = 'ocupado');

-- D. Formato
select public.t('D1 semana que no empieza en lunes: NO', (public.vac_pedir('RESP-0002','semana',public.semana('2027-06-08'))->>'error') = 'semana');
select public.t('D2 semana de 6 días: NO', (public.vac_pedir('RESP-0002','semana',array['2027-06-07','2027-06-08','2027-06-09','2027-06-10','2027-06-11','2027-06-12']::date[])->>'error') = 'semana');
select public.t('D3 día de 2028: NO', (public.vac_pedir('RESP-0002','dias',array['2028-01-03']::date[])->>'error') = 'anio');
select public.t('D4 día pasado: NO', (public.vac_pedir('RESP-0002','dias',array['2026-12-01']::date[])->>'error') in ('anio','pasado'));
select public.t('D5 sin días: NO', (public.vac_pedir('RESP-0002','dias',array[]::date[])->>'error') = 'dias');
select public.t('D6 tipo raro: NO', (public.vac_pedir('RESP-0002','otra',array['2027-06-07']::date[])->>'error') = 'tipo');

-- E. Cupo: 4 semanas + 3 días (SALA-0003 ya lleva 4 semanas: feb x2, dic x2)
select public.t('E1 quinta semana: NO', (public.vac_pedir('SALA-0003','semana',public.semana('2027-05-03'))->>'error') = 'cupo');
select public.t('E2 dos días sueltos: SÍ', (public.vac_pedir('SALA-0003','dias',array['2027-05-04','2027-05-20']::date[])->>'ok') = 'true');
select public.t('E3 dos más: NO (solo queda 1)', (public.vac_pedir('SALA-0003','dias',array['2027-06-01','2027-06-02']::date[])->>'error') = 'cupo');
select public.t('E4 uno más: SÍ', (public.vac_pedir('SALA-0003','dias',array['2027-06-01']::date[])->>'ok') = 'true');
select public.t('E5 otro: NO', (public.vac_pedir('SALA-0003','dias',array['2027-06-02']::date[])->>'error') = 'cupo');
select public.t('E6 cuatro días de golpe: NO', (public.vac_pedir('RESP-0002','dias',array['2027-06-01','2027-06-02','2027-06-03','2027-06-04']::date[])->>'error') = 'dias');
select public.t('E7 contador: 4 semanas y 3 días usados',
  (public.vac_entrar('SALA-0003')->>'semanas_usadas') = '4' and (public.vac_entrar('SALA-0003')->>'dias_usados') = '3');

-- F. No repetir días propios
select public.t('F1 día suelto dentro de su propia semana: NO', (public.vac_pedir('SALA-0001','dias',array['2027-08-17']::date[])->>'error') = 'repetido');

-- G. Admin: confirmar, rechazar, anular
reset role;
create temp table ids as
  select p.id, l.hash, p.estado, (select min(dia) from vac.peticion_dias d where d.peticion_id = p.id) as d1
  from vac.peticiones p join vac.llaves l on l.id = p.llave_id;
grant select on ids to anon;
set role anon;

select public.t('G1 confirmar la de sala en agosto',
  (public.vac_admin_resolver('clave-de-pruebas-1', (select id from ids where d1 = '2027-08-16' and hash = vac_h.h), 'confirmar')->>'ok') = 'true')
from (select encode(sha256('SALA0001'::bytea), 'hex') as h) vac_h;
select public.t('G2 confirmada: el trabajador ya no puede cancelarla',
  (public.vac_cancelar('SALA-0001', (select id from ids where d1 = '2027-08-16' and hash = encode(sha256('SALA0001'::bytea), 'hex')))->>'error') = 'estado');
select public.t('G3 otra llave no puede cancelar una petición ajena',
  (public.vac_cancelar('SALA-0002', (select id from ids where d1 = '2027-08-16' and hash = encode(sha256('BARR0001'::bytea), 'hex')))->>'error') = 'estado');
select public.t('G4 el trabajador cancela su pendiente',
  (public.vac_cancelar('BARR-0001', (select id from ids where d1 = '2027-08-16' and hash = encode(sha256('BARR0001'::bytea), 'hex')))->>'ok') = 'true');
select public.t('G5 al cancelar barra, ahora cabe un responsable', (public.vac_pedir('RESP-0001','semana',public.semana('2027-08-16'))->>'ok') = 'true');
select public.t('G6 rechazar la del responsable',
  (public.vac_admin_resolver('clave-de-pruebas-1', (select (j->>'id')::uuid from jsonb_array_elements(public.vac_entrar('RESP-0001')->'peticiones') j where j->'dias'->>0 = '2027-08-16' and j->>'estado' = 'pendiente'), 'rechazar')->>'ok') = 'true');
select public.t('G7 rechazada: el hueco vuelve a estar libre para barra', (public.vac_pedir('BARR-0002','semana',public.semana('2027-08-16'))->>'ok') = 'true');
select public.t('G8 anular la confirmada de sala',
  (public.vac_admin_resolver('clave-de-pruebas-1', (select id from ids where d1 = '2027-08-16' and hash = encode(sha256('SALA0001'::bytea), 'hex')), 'anular')->>'ok') = 'true');
select public.t('G9 anulada: otro de sala ya puede pedir esa semana', (public.vac_pedir('SALA-0004','semana',public.semana('2027-08-16'))->>'ok') = 'true');
select public.t('G10 resolver con clave mala falla',
  (public.vac_admin_resolver('mala', (select id from ids limit 1), 'confirmar')->>'error') = 'clave');

-- H. Caducidad: pasan las 24 h sin confirmar
reset role;
update vac.peticiones p set caduca = now() - interval '1 minute'
 where p.estado = 'pendiente'
   and exists (select 1 from vac.peticion_dias d where d.peticion_id = p.id and d.dia = '2027-08-23');
create temp table cad as select p.id from vac.peticiones p
 where exists (select 1 from vac.peticion_dias d where d.peticion_id = p.id and d.dia = '2027-08-23');
grant select on cad to anon;
set role anon;
select public.t('H1 pasado el plazo, el hueco queda libre para otro de sala', (public.vac_pedir('SALA-0001','semana',public.semana('2027-08-23'))->>'ok') = 'true');
select public.t('H2 la petición vieja sale como caducada',
  exists (select 1 from jsonb_array_elements(public.vac_entrar('SALA-0002')->'peticiones') j where j->>'estado' = 'caducada' and j->'dias'->>0 = '2027-08-23'));
select public.t('H3 el admin ya no puede confirmar una caducada',
  (public.vac_admin_resolver('clave-de-pruebas-1', (select id from cad limit 1), 'confirmar')->>'error') = 'estado');

-- J. El admin apunta días a mano (quedan confirmados; avisa si rompe reglas o cupo)
reset role;
create temp table ll as
  select k, (select id from vac.llaves where hash = vac.huella(k)) as id
  from (values ('SALA-0001'),('SALA-0002'),('SALA-0003'),('SALA-0004'),('BARR-0001'),('BARR-0002'),('RESP-0001')) v(k);
grant select on ll to anon;
create or replace function public.id_de(p_k text) returns uuid language sql as $$ select id from ll where k = p_k $$;
create or replace function public.pet(p_llave text, p_dia text) returns jsonb language sql as
$$ select j from jsonb_array_elements(public.vac_entrar(p_llave)->'peticiones') j
    where j->'dias'->>0 = p_dia and j->>'estado' in ('pendiente','confirmada') limit 1 $$;
set role anon;

select public.t('J1 apuntar con clave mala falla', (public.vac_admin_apuntar('mala', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-01'))->>'error') = 'clave');
select public.t('J2 llave que no existe', (public.vac_admin_apuntar('clave-de-pruebas-1', gen_random_uuid(), 'semana', public.semana('2027-03-01'))->>'error') = 'llave');
select public.t('J3 el admin apunta una semana de marzo', (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-01'))->>'ok') = 'true');
select public.t('J4 el trabajador la ve ya confirmada', (public.pet('SALA-0004', '2027-03-01')->>'estado') = 'confirmada');
select public.t('J5 y no puede cancelarla', (public.vac_cancelar('SALA-0004', (public.pet('SALA-0004', '2027-03-01')->>'id')::uuid)->>'error') = 'estado');
select public.t('J6 a otro de sala le sale ocupada', (public.vac_pedir('SALA-0001','semana',public.semana('2027-03-01'))->>'error') = 'ocupado');
select public.t('J7 apuntar a otro de sala la misma semana: avisa y no guarda',
  r->>'error' = 'aviso' and jsonb_array_length(r->'choques') = 7 and r->>'cupo' is null
  and r->'choques'->>0 = '2027-03-01' and public.pet('SALA-0001', '2027-03-01') is null)
from (select public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0001'), 'semana', public.semana('2027-03-01')) as r) x;
select public.t('J8 con "guardar de todos modos" sí se guarda', (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0001'), 'semana', public.semana('2027-03-01'), true)->>'ok') = 'true'
  and (public.pet('SALA-0001', '2027-03-01')->>'estado') = 'confirmada');
select public.t('J9 la misma persona no puede tener un día dos veces, ni forzando',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0001'), 'dias', array['2027-03-03']::date[], true)->>'error') = 'repetido');
select public.t('J10 semana que no va de lunes a domingo', (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-09'), true)->>'error') = 'semana');
select public.t('J11 días de otro año', (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'dias', array['2028-01-03']::date[], true)->>'error') = 'anio');
select public.t('J12 sin días', (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'dias', array[]::date[], true)->>'error') = 'dias');
select public.t('J13 quinta semana: avisa del cupo y no guarda',
  r->>'error' = 'aviso' and r->>'cupo' like 'Llevaría 5 semanas%' and jsonb_array_length(r->'choques') = 0
  and public.pet('SALA-0003', '2027-09-06') is null)
from (select public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0003'), 'semana', public.semana('2027-09-06')) as r) x;
select public.t('J14 quinta semana forzada: se guarda y el panel cuenta 5',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0003'), 'semana', public.semana('2027-09-06'), true)->>'ok') = 'true'
  and (select (l->>'semanas_usadas')::int from jsonb_array_elements(public.vac_admin_panel('clave-de-pruebas-1')->'llaves') l where (l->>'id')::uuid = public.id_de('SALA-0003')) = 5);
select public.t('J15 al trabajador con 5 semanas no le quedan negativas', (public.vac_pedir('SALA-0003','semana',public.semana('2027-09-13'))->>'error') = 'cupo');
select public.t('J16 cuatro días sueltos: avisa del cupo',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('RESP-0001'), 'dias', array['2027-10-05','2027-10-06','2027-10-07','2027-10-08']::date[])->>'cupo') like 'Llevaría % días sueltos%');
select public.t('J17 dos días sueltos no seguidos: se guardan',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('RESP-0001'), 'dias', array['2027-10-05','2027-10-14']::date[])->>'ok') = 'true'
  and jsonb_array_length(public.pet('RESP-0001', '2027-10-05')->'dias') = 2);

-- Cambiar los días de algo ya apuntado
select public.t('J18 cambiar la semana de marzo a otra: misma petición, días nuevos',
  r->>'ok' = 'true' and r->>'id' = v.id and public.pet('SALA-0004', '2027-03-01') is null
  and (public.pet('SALA-0004', '2027-03-15')->>'id') = v.id and (public.pet('SALA-0004', '2027-03-15')->'dias'->>6) = '2027-03-21')
from (select public.pet('SALA-0004', '2027-03-01')->>'id' as id) v,
     lateral (select public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-15'), false, v.id::uuid) as r) x;
select public.t('J19 guardar el cambio con los mismos días no choca consigo misma',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-15'), false, (public.pet('SALA-0004', '2027-03-15')->>'id')::uuid)->>'ok') = 'true');
select public.t('J20 no se puede cambiar la petición de otra persona',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0002'), 'semana', public.semana('2027-03-22'), true, (public.pet('SALA-0004', '2027-03-15')->>'id')::uuid)->>'error') = 'estado');
select public.t('J21 cambiar a una semana que choca: avisa y deja la petición como estaba',
  r->>'error' = 'aviso' and (public.pet('SALA-0004', '2027-03-15')->>'estado') = 'confirmada')
from (select public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-01'), false, (public.pet('SALA-0004', '2027-03-15')->>'id')::uuid) as r) x;
select public.t('J22 cambiar una pendiente la deja confirmada en los días nuevos',
  v.estado = 'pendiente' and r->>'ok' = 'true' and (public.pet('BARR-0002', '2027-04-05')->>'estado') = 'confirmada' and public.pet('BARR-0002', '2027-08-16') is null)
from (select public.pet('BARR-0002', '2027-08-16')->>'id' as id, public.pet('BARR-0002', '2027-08-16')->>'estado' as estado) v,
     lateral (select public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('BARR-0002'), 'semana', public.semana('2027-04-05'), false, v.id::uuid) as r) x;
select public.t('J23 el admin quita (anula) algo apuntado a mano y el hueco queda libre',
  (public.vac_admin_resolver('clave-de-pruebas-1', (public.pet('SALA-0004', '2027-03-15')->>'id')::uuid, 'anular')->>'ok') = 'true'
  and (public.vac_pedir('SALA-0002','semana',public.semana('2027-03-15'))->>'ok') = 'true');
select public.t('J24 ya anulada no se puede cambiar',
  (public.vac_admin_apuntar('clave-de-pruebas-1', public.id_de('SALA-0004'), 'semana', public.semana('2027-03-22'), true,
     (select (j->>'id')::uuid from jsonb_array_elements(public.vac_entrar('SALA-0004')->'peticiones') j where j->>'estado' = 'anulada' limit 1))->>'error') = 'estado');
select public.t('J25 con dos de sala forzados en marzo, a un tercero le sigue saliendo ocupado', (public.vac_entrar('SALA-0002')->'bloqueados') @> '["2027-03-01","2027-03-07"]'::jsonb);

-- I. Ajustes y llaves
select public.t('I1 cambiar plazo a 48 h', (public.vac_admin_ajustes('clave-de-pruebas-1', 48)->>'ok') = 'true');
select public.t('I2 el panel lo refleja', (public.vac_admin_panel('clave-de-pruebas-1')->'ajustes'->>'plazo_horas') = '48');
select public.t('I3 plazo 0: NO', (public.vac_admin_ajustes('clave-de-pruebas-1', 0)->>'error') = 'plazo');
reset role;
create temp table r2 as select id from vac.llaves where hash = vac.huella('RESP-0002');
grant select on r2 to anon;
set role anon;
select public.t('I4 desactivar una llave', (public.vac_admin_llave_activa('clave-de-pruebas-1', (select id from r2), false)->>'ok') = 'true');
select public.t('I5 la llave desactivada ya no entra', (public.vac_entrar('RESP-0002')->>'error') = 'llave');
select public.t('I6 el panel no devuelve nombres ni llaves',
  not (public.vac_admin_panel('clave-de-pruebas-1')::text ~* '(SALA-?0001|nombre|hash)'));
select public.t('I7 cambiar clave', (public.vac_admin_cambiar_clave('clave-de-pruebas-1', 'clave-nueva-larga')->>'ok') = 'true');
select public.t('I8 la clave vieja ya no vale', (public.vac_admin_panel('clave-de-pruebas-1')->>'error') = 'clave');
select public.t('I9 la nueva sí', (public.vac_admin_panel('clave-nueva-larga')->>'ok') = 'true');

reset role;
\pset tuples_only off
\pset format aligned
select count(*) filter (where ok) as pasan, count(*) filter (where not ok) as fallan from public.t_res;
select n, nombre from public.t_res where not ok order by n;
