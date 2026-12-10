-- Datos de ejemplo para las pruebas de navegador en local (nunca para la base real)
\set ON_ERROR_STOP 1
update vac.ajustes set setup_hash = extensions.crypt('ALTA-TEST-01', extensions.gen_salt('bf', 6)) where id;
insert into vac.llaves (hash, grupo, creada) values
  (vac.huella('K7M4-2QXP'), 'sala',         now() - interval '50 minutes'),
  (vac.huella('SALA-0002'), 'sala',         now() - interval '40 minutes'),
  (vac.huella('SALA-0003'), 'sala',         now() - interval '30 minutes'),
  (vac.huella('BARR-0001'), 'barra',        now() - interval '20 minutes'),
  (vac.huella('RESP-0001'), 'responsables', now() - interval '10 minutes');
create function pg_temp.semana(p_lunes date) returns date[] language sql as
$$ select array_agg(d::date) from generate_series(p_lunes, p_lunes + 6, interval '1 day') d $$;
-- Pendientes
select public.vac_pedir('SALA-0002', 'semana', pg_temp.semana('2027-08-02'))->>'ok' as sala2_agosto;
select public.vac_pedir('SALA-0003', 'dias', array['2027-08-26']::date[])->>'ok' as sala3_dia_26;
select public.vac_pedir('RESP-0001', 'semana', pg_temp.semana('2027-09-06'))->>'ok' as resp_septiembre;
-- Confirmadas
select public.vac_pedir('K7M4-2QXP', 'semana', pg_temp.semana('2027-07-05'))->>'ok' as sala1_julio;
select public.vac_pedir('BARR-0001', 'dias', array['2027-08-04','2027-08-05','2027-08-20']::date[])->>'ok' as barra_dias;
update vac.peticiones p set estado = 'confirmada', resuelta = now()
 where p.llave_id in (select id from vac.llaves where hash in (vac.huella('K7M4-2QXP'), vac.huella('BARR-0001')));
-- Cada pendiente caduca a una hora distinta, para que el orden del panel sea siempre el mismo
update vac.peticiones p set caduca = p.caduca - (interval '1 hour' * (select count(*) from vac.peticiones q where q.creada > p.creada))
 where p.estado = 'pendiente';
