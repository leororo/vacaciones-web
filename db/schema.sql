-- =====================================================================
-- Web de vacaciones · base de datos (Supabase / Postgres)
--
-- Todo lo privado vive en el esquema "vac", que la API no expone.
-- La web solo puede llamar a las funciones public.vac_*, y cada una
-- comprueba la llave del trabajador o la clave del admin.
-- Aquí no se guarda ningún nombre: solo llaves (en forma de huella),
-- el grupo de cada llave y los días pedidos.
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema if not exists vac;
revoke all on schema vac from public;

-- ---------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------

-- Ajustes generales (una sola fila)
create table vac.ajustes (
  id                  boolean primary key default true check (id),
  anio                int  not null default 2027,
  plazo_horas         int  not null default 24 check (plazo_horas between 1 and 720),
  semanas_por_persona int  not null default 4,
  dias_sueltos        int  not null default 3,
  admin_hash          text,   -- clave del admin, cifrada
  setup_hash          text    -- código de un solo uso para crear la clave del admin
);
insert into vac.ajustes default values;

-- Fechas tranquilas: en ellas pueden coincidir 2 de sala
create table vac.fechas_tranquilas (
  desde date not null,
  hasta date not null,
  check (hasta >= desde)
);
insert into vac.fechas_tranquilas (desde, hasta) values
  ('2027-01-01', '2027-01-31'),   -- enero
  ('2027-02-01', '2027-02-07'),   -- primera semana de febrero
  ('2027-11-01', '2027-11-30'),   -- noviembre
  ('2027-12-01', '2027-12-12');   -- dos primeras semanas de diciembre (hasta el domingo 12)

-- Llaves de acceso: se guarda la huella, nunca la llave ni el nombre
create table vac.llaves (
  id     uuid primary key default gen_random_uuid(),
  hash   text not null unique,
  grupo  text not null check (grupo in ('sala', 'barra', 'responsables')),
  activa boolean not null default true,
  creada timestamptz not null default now()
);

create table vac.peticiones (
  id       uuid primary key default gen_random_uuid(),
  llave_id uuid not null references vac.llaves (id),
  tipo     text not null check (tipo in ('semana', 'dias')),
  estado   text not null default 'pendiente'
           check (estado in ('pendiente', 'confirmada', 'rechazada', 'caducada', 'cancelada', 'anulada')),
  creada   timestamptz not null default now(),
  caduca   timestamptz not null,
  resuelta timestamptz
);
create index peticiones_llave_idx on vac.peticiones (llave_id);

create table vac.peticion_dias (
  peticion_id uuid not null references vac.peticiones (id) on delete cascade,
  dia         date not null,
  primary key (peticion_id, dia)
);
create index peticion_dias_dia_idx on vac.peticion_dias (dia);

alter table vac.ajustes           enable row level security;
alter table vac.fechas_tranquilas enable row level security;
alter table vac.llaves            enable row level security;
alter table vac.peticiones        enable row level security;
alter table vac.peticion_dias     enable row level security;

-- ---------------------------------------------------------------------
-- Piezas internas
--
-- Aviso: la API de Supabase rechaza cualquier UPDATE o DELETE sin WHERE.
-- Por eso las tablas de una sola fila se actualizan con "where id".
-- ---------------------------------------------------------------------

-- La llave se compara sin guiones, espacios ni minúsculas
create function vac.huella(p_llave text) returns text
language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(upper(regexp_replace(coalesce(p_llave, ''), '[^A-Za-z0-9]', '', 'g')), 'UTF8')), 'hex')
$$;

create function vac.hoy() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'Europe/Madrid')::date
$$;

create function vac.es_tranquila(p_dia date) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from vac.fechas_tranquilas f where p_dia between f.desde and f.hasta)
$$;

-- Una petición "cuenta" si está confirmada o si está pendiente y no ha caducado
create view vac.ocupacion as
select pd.dia,
       (count(*) filter (where l.grupo = 'sala'))::int         as sala,
       (count(*) filter (where l.grupo = 'barra'))::int        as barra,
       (count(*) filter (where l.grupo = 'responsables'))::int as resp
from vac.peticion_dias pd
join vac.peticiones p on p.id = pd.peticion_id
join vac.llaves l     on l.id = p.llave_id
where p.estado = 'confirmada'
   or (p.estado = 'pendiente' and p.caduca > now())
group by pd.dia;

-- LA REGLA. ¿Cabe una persona más de p_grupo en un día que ya tiene
-- p_sala / p_barra / p_resp personas fuera?
--   · Fechas tranquilas: hasta 2 de sala. Resto del año: 1 de sala.
--   · Barra: máximo 1. Responsables: máximo 1.
--   · Nunca los tres grupos el mismo día (como mucho, dos grupos distintos).
create function vac.cabe(p_grupo text, p_tranquila boolean, p_sala int, p_barra int, p_resp int)
returns boolean
language sql immutable set search_path = '' as $$
  with n as (
    select p_sala  + (p_grupo = 'sala')::int         as s,
           p_barra + (p_grupo = 'barra')::int        as b,
           p_resp  + (p_grupo = 'responsables')::int as r
  )
  select s <= case when p_tranquila then 2 else 1 end
     and b <= 1
     and r <= 1
     and ((s > 0)::int + (b > 0)::int + (r > 0)::int) <= 2
  from n
$$;

-- Las pendientes que pasan del plazo se liberan solas
create function vac.caducar() returns void
language sql set search_path = '' as $$
  update vac.peticiones
     set estado = 'caducada', resuelta = now()
   where estado = 'pendiente' and caduca <= now()
$$;

create function vac.es_admin(p_clave text) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(
    (select a.admin_hash is not null
        and a.admin_hash = extensions.crypt(coalesce(p_clave, ''), a.admin_hash)
       from vac.ajustes a),
    false)
$$;

create function vac.fallo(p_error text, p_mensaje text) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('ok', false, 'error', p_error, 'mensaje', p_mensaje)
$$;

-- ---------------------------------------------------------------------
-- Funciones del trabajador
-- ---------------------------------------------------------------------

-- Entrar con la llave: devuelve su grupo, lo que le queda, sus peticiones
-- y los días que no puede pedir (sin decir de quién son).
create function public.vac_entrar(p_llave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_llave  vac.llaves;
  v_aj     vac.ajustes;
  v_pets   jsonb;
  v_bloq   jsonb;
  v_sem    int;
  v_dias   int;
begin
  perform vac.caducar();
  select * into v_aj from vac.ajustes;
  select * into v_llave from vac.llaves where hash = vac.huella(p_llave) and activa;
  if not found then
    return vac.fallo('llave', 'Esa llave no es válida. Revisa que esté bien escrita.');
  end if;

  select count(*) filter (where p.tipo = 'semana'),
         coalesce(sum((select count(*) from vac.peticion_dias d where d.peticion_id = p.id))
                  filter (where p.tipo = 'dias'), 0)
    into v_sem, v_dias
    from vac.peticiones p
   where p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada');

  select coalesce(jsonb_agg(x.j order by x.primer_dia), '[]'::jsonb) into v_pets
  from (
    select jsonb_build_object(
             'id', p.id, 'tipo', p.tipo, 'estado', p.estado,
             'creada', p.creada, 'caduca', p.caduca,
             'dias', (select jsonb_agg(d.dia order by d.dia) from vac.peticion_dias d where d.peticion_id = p.id)
           ) as j,
           (select min(d.dia) from vac.peticion_dias d where d.peticion_id = p.id) as primer_dia
    from vac.peticiones p
    where p.llave_id = v_llave.id
      and (p.estado in ('pendiente', 'confirmada') or p.resuelta > now() - interval '30 days')
  ) x;

  select coalesce(jsonb_agg(t.dia order by t.dia), '[]'::jsonb) into v_bloq
  from (
    select g.dia::date as dia,
           coalesce(o.sala, 0) as s, coalesce(o.barra, 0) as b, coalesce(o.resp, 0) as r
    from generate_series(make_date(v_aj.anio, 1, 1), make_date(v_aj.anio, 12, 31), interval '1 day') as g(dia)
    left join vac.ocupacion o on o.dia = g.dia::date
  ) t
  where not vac.cabe(v_llave.grupo, vac.es_tranquila(t.dia), t.s, t.b, t.r)
    and not exists (
      select 1 from vac.peticion_dias d
      join vac.peticiones p on p.id = d.peticion_id
      where p.llave_id = v_llave.id and d.dia = t.dia and p.estado in ('pendiente', 'confirmada'));

  return jsonb_build_object(
    'ok', true,
    'grupo', v_llave.grupo,
    'anio', v_aj.anio,
    'plazo_horas', v_aj.plazo_horas,
    'semanas_total', v_aj.semanas_por_persona,
    'dias_total', v_aj.dias_sueltos,
    'semanas_usadas', v_sem,
    'dias_usados', v_dias,
    'hoy', vac.hoy(),
    'ahora', now(),
    'peticiones', v_pets,
    'bloqueados', v_bloq);
end $$;

-- Pedir una semana (7 días, de lunes a domingo) o días sueltos.
-- Si rompe alguna regla, no se crea la petición.
create function public.vac_pedir(p_llave text, p_tipo text, p_dias date[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_llave vac.llaves;
  v_aj    vac.ajustes;
  v_dias  date[];
  v_n     int;
  v_sem   int;
  v_sueltos int;
  v_malo  date;
  v_id    uuid;
  v_caduca timestamptz;
begin
  -- Las peticiones entran de una en una: dos personas no pueden quedarse el mismo hueco
  perform pg_advisory_xact_lock(727027);
  perform vac.caducar();
  select * into v_aj from vac.ajustes;
  select * into v_llave from vac.llaves where hash = vac.huella(p_llave) and activa;
  if not found then
    return vac.fallo('llave', 'Esa llave no es válida. Revisa que esté bien escrita.');
  end if;

  select array_agg(distinct d order by d) into v_dias from unnest(p_dias) as d where d is not null;
  v_n := coalesce(array_length(v_dias, 1), 0);
  if v_n = 0 then
    return vac.fallo('dias', 'Elige primero los días.');
  end if;

  if p_tipo = 'semana' then
    if v_n <> 7 or extract(isodow from v_dias[1]) <> 1 or v_dias[7] <> v_dias[1] + 6 then
      return vac.fallo('semana', 'Las semanas se piden completas, de lunes a domingo.');
    end if;
  elsif p_tipo = 'dias' then
    if v_n > v_aj.dias_sueltos then
      return vac.fallo('dias', 'Solo hay ' || v_aj.dias_sueltos || ' días sueltos.');
    end if;
  else
    return vac.fallo('tipo', 'Petición no válida.');
  end if;

  if exists (select 1 from unnest(v_dias) as d where extract(year from d) <> v_aj.anio) then
    return vac.fallo('anio', 'Todos los días tienen que ser de ' || v_aj.anio || '.');
  end if;
  if v_dias[1] <= vac.hoy() then
    return vac.fallo('pasado', 'Esos días ya han pasado.');
  end if;

  select count(*) filter (where p.tipo = 'semana'),
         coalesce(sum((select count(*) from vac.peticion_dias d where d.peticion_id = p.id))
                  filter (where p.tipo = 'dias'), 0)
    into v_sem, v_sueltos
    from vac.peticiones p
   where p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada');

  if p_tipo = 'semana' and v_sem >= v_aj.semanas_por_persona then
    return vac.fallo('cupo', 'Ya has pedido tus ' || v_aj.semanas_por_persona || ' semanas.');
  end if;
  if p_tipo = 'dias' and v_sueltos + v_n > v_aj.dias_sueltos then
    return vac.fallo('cupo', 'Solo te quedan ' || greatest(v_aj.dias_sueltos - v_sueltos, 0) || ' días sueltos.');
  end if;

  if exists (
    select 1 from vac.peticion_dias d
    join vac.peticiones p on p.id = d.peticion_id
    where p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada') and d.dia = any (v_dias)) then
    return vac.fallo('repetido', 'Ya tienes pedido alguno de esos días.');
  end if;

  select t.dia into v_malo
  from (
    select d as dia, coalesce(o.sala, 0) as s, coalesce(o.barra, 0) as b, coalesce(o.resp, 0) as r
    from unnest(v_dias) as d
    left join vac.ocupacion o on o.dia = d
  ) t
  where not vac.cabe(v_llave.grupo, vac.es_tranquila(t.dia), t.s, t.b, t.r)
  order by t.dia
  limit 1;
  if v_malo is not null then
    return vac.fallo('ocupado', 'El ' || to_char(v_malo, 'DD/MM') || ' ya está ocupado. Elige otros días.');
  end if;

  v_caduca := now() + make_interval(hours => v_aj.plazo_horas);
  insert into vac.peticiones (llave_id, tipo, caduca) values (v_llave.id, p_tipo, v_caduca) returning id into v_id;
  insert into vac.peticion_dias (peticion_id, dia) select v_id, d from unnest(v_dias) as d;

  return jsonb_build_object('ok', true, 'id', v_id, 'caduca', v_caduca);
end $$;

-- El trabajador puede retirar su petición mientras esté pendiente
create function public.vac_cancelar(p_llave text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_llave vac.llaves;
begin
  perform vac.caducar();
  select * into v_llave from vac.llaves where hash = vac.huella(p_llave) and activa;
  if not found then
    return vac.fallo('llave', 'Esa llave no es válida.');
  end if;
  update vac.peticiones set estado = 'cancelada', resuelta = now()
   where id = p_id and llave_id = v_llave.id and estado = 'pendiente';
  if not found then
    return vac.fallo('estado', 'Esa petición ya no se puede cancelar. Si está confirmada, habla con el encargado.');
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Funciones del admin (todas piden la clave del admin)
-- ---------------------------------------------------------------------

create function public.vac_admin_inicio() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('configurado', a.admin_hash is not null, 'anio', a.anio) from vac.ajustes a
$$;

-- Primera vez: con el código de un solo uso, el admin elige su clave
create function public.vac_admin_configurar(p_codigo text, p_clave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_aj vac.ajustes;
begin
  select * into v_aj from vac.ajustes for update;
  if v_aj.admin_hash is not null then
    return vac.fallo('hecho', 'El panel ya tiene clave.');
  end if;
  if v_aj.setup_hash is null or v_aj.setup_hash <> extensions.crypt(coalesce(p_codigo, ''), v_aj.setup_hash) then
    return vac.fallo('codigo', 'El código de alta no es correcto.');
  end if;
  if length(coalesce(p_clave, '')) < 10 then
    return vac.fallo('corta', 'La clave tiene que tener al menos 10 caracteres.');
  end if;
  update vac.ajustes
     set admin_hash = extensions.crypt(p_clave, extensions.gen_salt('bf', 10)),
         setup_hash = null
   where id;
  return jsonb_build_object('ok', true);
end $$;

create function public.vac_admin_cambiar_clave(p_clave text, p_nueva text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  if length(coalesce(p_nueva, '')) < 10 then
    return vac.fallo('corta', 'La clave tiene que tener al menos 10 caracteres.');
  end if;
  update vac.ajustes set admin_hash = extensions.crypt(p_nueva, extensions.gen_salt('bf', 10)) where id;
  return jsonb_build_object('ok', true);
end $$;

-- Todo lo que pinta el panel
create function public.vac_admin_panel(p_clave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_aj vac.ajustes;
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  perform vac.caducar();
  select * into v_aj from vac.ajustes;
  return jsonb_build_object(
    'ok', true,
    'ahora', now(),
    'hoy', vac.hoy(),
    'ajustes', jsonb_build_object(
      'anio', v_aj.anio, 'plazo_horas', v_aj.plazo_horas,
      'semanas_total', v_aj.semanas_por_persona, 'dias_total', v_aj.dias_sueltos),
    'tranquilas', (select coalesce(jsonb_agg(jsonb_build_object('desde', f.desde, 'hasta', f.hasta) order by f.desde), '[]'::jsonb)
                     from vac.fechas_tranquilas f),
    'llaves', (select coalesce(jsonb_agg(jsonb_build_object(
                        'id', l.id, 'grupo', l.grupo, 'activa', l.activa, 'creada', l.creada,
                        'semanas_usadas', (select count(*) from vac.peticiones p
                                            where p.llave_id = l.id and p.tipo = 'semana'
                                              and p.estado in ('pendiente', 'confirmada')),
                        'dias_usados', (select count(*) from vac.peticion_dias d
                                          join vac.peticiones p on p.id = d.peticion_id
                                         where p.llave_id = l.id and p.tipo = 'dias'
                                           and p.estado in ('pendiente', 'confirmada'))
                      ) order by l.creada), '[]'::jsonb)
                 from vac.llaves l),
    'peticiones', (select coalesce(jsonb_agg(x.j order by x.primer_dia), '[]'::jsonb)
                     from (
                       select jsonb_build_object(
                                'id', p.id, 'llave_id', p.llave_id, 'grupo', l.grupo,
                                'tipo', p.tipo, 'estado', p.estado,
                                'creada', p.creada, 'caduca', p.caduca, 'resuelta', p.resuelta,
                                'dias', (select jsonb_agg(d.dia order by d.dia) from vac.peticion_dias d where d.peticion_id = p.id)
                              ) as j,
                              (select min(d.dia) from vac.peticion_dias d where d.peticion_id = p.id) as primer_dia
                       from vac.peticiones p
                       join vac.llaves l on l.id = p.llave_id
                       where p.estado in ('pendiente', 'confirmada')
                          or p.resuelta > now() - interval '30 days'
                     ) x));
end $$;

-- Confirmar, rechazar o anular (anular = quitar una ya confirmada)
create function public.vac_admin_resolver(p_clave text, p_id uuid, p_accion text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  perform pg_advisory_xact_lock(727027);
  perform vac.caducar();
  if p_accion = 'confirmar' then
    update vac.peticiones set estado = 'confirmada', resuelta = now() where id = p_id and estado = 'pendiente';
  elsif p_accion = 'rechazar' then
    update vac.peticiones set estado = 'rechazada', resuelta = now() where id = p_id and estado = 'pendiente';
  elsif p_accion = 'anular' then
    update vac.peticiones set estado = 'anulada', resuelta = now() where id = p_id and estado = 'confirmada';
  else
    return vac.fallo('accion', 'Acción no válida.');
  end if;
  if not found then
    return vac.fallo('estado', 'Esa petición ya no está disponible: puede que haya caducado o que ya esté resuelta.');
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- El admin apunta a mano los días de una persona, o cambia los de una
-- petición que ya existe (p_cambia). Quedan confirmados al momento.
-- Si pasan del cupo o chocan con la regla de coincidencias no se guardan
-- a la primera: se devuelve el aviso y solo se guardan con p_forzar.
create function public.vac_admin_apuntar(
  p_clave text, p_llave_id uuid, p_tipo text, p_dias date[],
  p_forzar boolean default false, p_cambia uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_aj      vac.ajustes;
  v_llave   vac.llaves;
  v_dias    date[];
  v_n       int;
  v_sem     int;
  v_sueltos int;
  v_cupo    text;
  v_choques date[];
  v_id      uuid;
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  perform pg_advisory_xact_lock(727027);
  perform vac.caducar();
  select * into v_aj from vac.ajustes;
  select * into v_llave from vac.llaves where id = p_llave_id;
  if not found then
    return vac.fallo('llave', 'No encuentro esa llave.');
  end if;
  if p_cambia is not null and not exists (
    select 1 from vac.peticiones p
     where p.id = p_cambia and p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada')) then
    return vac.fallo('estado', 'Esos días ya no se pueden cambiar: puede que se hayan quitado o que hayan caducado.');
  end if;

  select array_agg(distinct d order by d) into v_dias from unnest(p_dias) as d where d is not null;
  v_n := coalesce(array_length(v_dias, 1), 0);
  if v_n = 0 then
    return vac.fallo('dias', 'Marca primero los días.');
  end if;
  if p_tipo = 'semana' then
    if v_n <> 7 or extract(isodow from v_dias[1]) <> 1 or v_dias[7] <> v_dias[1] + 6 then
      return vac.fallo('semana', 'Las semanas van completas, de lunes a domingo.');
    end if;
  elsif p_tipo = 'dias' then
    if v_n > 31 then
      return vac.fallo('dias', 'Son demasiados días de una vez.');
    end if;
  else
    return vac.fallo('tipo', 'Petición no válida.');
  end if;
  if exists (select 1 from unnest(v_dias) as d where extract(year from d) <> v_aj.anio) then
    return vac.fallo('anio', 'Todos los días tienen que ser de ' || v_aj.anio || '.');
  end if;

  -- Una misma persona no puede tener el mismo día dos veces
  if exists (
    select 1 from vac.peticion_dias d
    join vac.peticiones p on p.id = d.peticion_id
    where p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada')
      and p.id is distinct from p_cambia and d.dia = any (v_dias)) then
    return vac.fallo('repetido', 'Esa persona ya tiene apuntado alguno de esos días.');
  end if;

  -- Avisos: cupo y coincidencias con otras personas
  select count(*) filter (where p.tipo = 'semana'),
         coalesce(sum((select count(*) from vac.peticion_dias d where d.peticion_id = p.id))
                  filter (where p.tipo = 'dias'), 0)
    into v_sem, v_sueltos
    from vac.peticiones p
   where p.llave_id = v_llave.id and p.estado in ('pendiente', 'confirmada')
     and p.id is distinct from p_cambia;
  if p_tipo = 'semana' and v_sem + 1 > v_aj.semanas_por_persona then
    v_cupo := 'Llevaría ' || (v_sem + 1) || ' semanas completas y el cupo es de ' || v_aj.semanas_por_persona || '.';
  elsif p_tipo = 'dias' and v_sueltos + v_n > v_aj.dias_sueltos then
    v_cupo := 'Llevaría ' || (v_sueltos + v_n) || ' días sueltos y el cupo es de ' || v_aj.dias_sueltos || '.';
  end if;

  select array_agg(t.dia order by t.dia) into v_choques
  from (
    select d as dia,
           (count(*) filter (where l.grupo = 'sala'))::int         as s,
           (count(*) filter (where l.grupo = 'barra'))::int        as b,
           (count(*) filter (where l.grupo = 'responsables'))::int as r
    from unnest(v_dias) as d
    left join vac.peticion_dias pd on pd.dia = d
    left join vac.peticiones p on p.id = pd.peticion_id
         and p.id is distinct from p_cambia
         and (p.estado = 'confirmada' or (p.estado = 'pendiente' and p.caduca > now()))
    left join vac.llaves l on l.id = p.llave_id
    group by d
  ) t
  where not vac.cabe(v_llave.grupo, vac.es_tranquila(t.dia), t.s, t.b, t.r);

  if not coalesce(p_forzar, false) and (v_cupo is not null or v_choques is not null) then
    return jsonb_build_object(
      'ok', false, 'error', 'aviso',
      'mensaje', 'Esos días no cumplen las reglas. Revísalo antes de guardar.',
      'cupo', v_cupo,
      'choques', coalesce(to_jsonb(v_choques), '[]'::jsonb));
  end if;

  if p_cambia is null then
    insert into vac.peticiones (llave_id, tipo, estado, caduca, resuelta)
    values (v_llave.id, p_tipo, 'confirmada', now(), now()) returning id into v_id;
  else
    v_id := p_cambia;
    update vac.peticiones set tipo = p_tipo, estado = 'confirmada', resuelta = now() where id = v_id;
    delete from vac.peticion_dias where peticion_id = v_id;
  end if;
  insert into vac.peticion_dias (peticion_id, dia) select v_id, d from unnest(v_dias) as d;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Dar de alta una llave. La llave se crea en el ordenador de la oficina;
-- aquí solo llega para guardar su huella y su grupo.
create function public.vac_admin_crear_llave(p_clave text, p_llave text, p_grupo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  if p_grupo not in ('sala', 'barra', 'responsables') then
    return vac.fallo('grupo', 'Grupo no válido.');
  end if;
  if length(regexp_replace(coalesce(p_llave, ''), '[^A-Za-z0-9]', '', 'g')) < 8 then
    return vac.fallo('llave', 'La llave es demasiado corta.');
  end if;
  begin
    insert into vac.llaves (hash, grupo) values (vac.huella(p_llave), p_grupo) returning id into v_id;
  exception when unique_violation then
    return vac.fallo('repetida', 'Esa llave ya existe. Genera otra.');
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create function public.vac_admin_llave_activa(p_clave text, p_id uuid, p_activa boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  update vac.llaves set activa = coalesce(p_activa, false) where id = p_id;
  if not found then
    return vac.fallo('llave', 'No encuentro esa llave.');
  end if;
  return jsonb_build_object('ok', true);
end $$;

create function public.vac_admin_ajustes(p_clave text, p_plazo_horas int) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not vac.es_admin(p_clave) then
    return vac.fallo('clave', 'Clave incorrecta.');
  end if;
  if p_plazo_horas is null or p_plazo_horas < 1 or p_plazo_horas > 720 then
    return vac.fallo('plazo', 'El plazo tiene que estar entre 1 y 720 horas.');
  end if;
  update vac.ajustes set plazo_horas = p_plazo_horas where id;
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Permisos: la web (rol anon) solo puede llamar a las funciones public.vac_*
-- ---------------------------------------------------------------------
revoke all on all tables    in schema vac from public, anon, authenticated;
revoke all on all functions in schema vac from public, anon, authenticated;

revoke all on function public.vac_entrar(text)                          from public;
revoke all on function public.vac_pedir(text, text, date[])             from public;
revoke all on function public.vac_cancelar(text, uuid)                  from public;
revoke all on function public.vac_admin_inicio()                        from public;
revoke all on function public.vac_admin_configurar(text, text)          from public;
revoke all on function public.vac_admin_cambiar_clave(text, text)       from public;
revoke all on function public.vac_admin_panel(text)                     from public;
revoke all on function public.vac_admin_resolver(text, uuid, text)      from public;
revoke all on function public.vac_admin_apuntar(text, uuid, text, date[], boolean, uuid) from public;
revoke all on function public.vac_admin_crear_llave(text, text, text)   from public;
revoke all on function public.vac_admin_llave_activa(text, uuid, boolean) from public;
revoke all on function public.vac_admin_ajustes(text, int)              from public;

grant execute on function public.vac_entrar(text)                          to anon, authenticated;
grant execute on function public.vac_pedir(text, text, date[])             to anon, authenticated;
grant execute on function public.vac_cancelar(text, uuid)                  to anon, authenticated;
grant execute on function public.vac_admin_inicio()                        to anon, authenticated;
grant execute on function public.vac_admin_configurar(text, text)          to anon, authenticated;
grant execute on function public.vac_admin_cambiar_clave(text, text)       to anon, authenticated;
grant execute on function public.vac_admin_panel(text)                     to anon, authenticated;
grant execute on function public.vac_admin_resolver(text, uuid, text)      to anon, authenticated;
grant execute on function public.vac_admin_apuntar(text, uuid, text, date[], boolean, uuid) to anon, authenticated;
grant execute on function public.vac_admin_crear_llave(text, text, text)   to anon, authenticated;
grant execute on function public.vac_admin_llave_activa(text, uuid, boolean) to anon, authenticated;
grant execute on function public.vac_admin_ajustes(text, int)              to anon, authenticated;

-- ---------------------------------------------------------------------
-- Latido: en el plan gratuito, Supabase pausa los proyectos sin actividad.
-- Esta función hace una escritura mínima; se la llama cada pocos días
-- desde fuera (y también desde dentro, si pg_cron está disponible).
-- ---------------------------------------------------------------------
create table vac.latidos (
  id     boolean primary key default true check (id),
  ultimo timestamptz not null default now(),
  veces  bigint not null default 0
);
insert into vac.latidos default values;
alter table vac.latidos enable row level security;
revoke all on vac.latidos from public, anon, authenticated;

create function public.vac_latido() returns jsonb
language sql security definer set search_path = '' as $$
  update vac.latidos set ultimo = now(), veces = veces + 1
   where id
  returning jsonb_build_object('ok', true, 'ultimo', ultimo)
$$;
revoke all on function public.vac_latido() from public;
grant execute on function public.vac_latido() to anon, authenticated;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('vac-latido', '17 5 */2 * *', 'select public.vac_latido()');
  end if;
end $$;
