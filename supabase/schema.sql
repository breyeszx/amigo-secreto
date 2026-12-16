-- =====================================================================
-- Amigo secreto: base de datos para Supabase
--
-- Cómo usarlo:
--   1. Abre tu proyecto en Supabase > SQL Editor > New query.
--   2. Pega TODO este archivo y pulsa Run.
--   3. Cambia la clave de la última línea (amigo_definir_clave) y ejecútala.
--
-- Se puede ejecutar más de una vez sin perder datos.
--
-- Seguridad: las tablas no son accesibles desde la web. Todo pasa por las
-- funciones de abajo, que validan los datos. El sorteo se hace dentro de la
-- base de datos y nadie puede leer la lista completa de parejas desde la web.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- Tablas ----------

create table if not exists public.amigo_participantes (
  id          uuid primary key default gen_random_uuid(),
  nombre      text not null check (char_length(nombre) between 1 and 40),
  correo      text not null unique check (correo = lower(correo) and char_length(correo) <= 100),
  sugerencias text[] not null default '{}',
  regala_a    uuid references public.amigo_participantes(id) on delete set null,
  creado      timestamptz not null default now()
);

-- Una sola fila: clave del organizador (cifrada) y fecha del sorteo.
create table if not exists public.amigo_config (
  id          boolean primary key default true check (id),
  admin_hash  text,
  sorteado_en timestamptz
);
insert into public.amigo_config (id) values (true) on conflict (id) do nothing;

-- Nadie lee ni escribe las tablas directamente desde la web.
alter table public.amigo_participantes enable row level security;
alter table public.amigo_config        enable row level security;
revoke all on public.amigo_participantes from anon, authenticated;
revoke all on public.amigo_config        from anon, authenticated;

-- ---------- Funciones internas (no se pueden llamar desde la web) ----------

-- Define o cambia la clave del organizador. Solo desde el SQL Editor.
create or replace function public.amigo_definir_clave(p_clave text)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  if char_length(coalesce(p_clave, '')) < 8 then
    raise exception 'La clave debe tener al menos 8 caracteres.';
  end if;
  update amigo_config set admin_hash = crypt(p_clave, gen_salt('bf', 10)) where id;
end $$;

-- Comprueba la clave del organizador; falla si no coincide.
create or replace function public.amigo__es_admin(p_clave text)
returns boolean
language plpgsql security definer set search_path = public, extensions
as $$
declare
  v_hash text;
begin
  select admin_hash into v_hash from amigo_config;
  if v_hash is null then
    raise exception 'Aún no se define la clave del organizador. Ejecuta amigo_definir_clave en el SQL Editor de Supabase.';
  end if;
  if v_hash = crypt(coalesce(p_clave, ''), v_hash) then
    return true;
  end if;
  perform pg_sleep(1); -- frena los intentos de adivinar la clave
  raise exception 'Clave incorrecta.';
end $$;

-- ---------- Funciones para participantes ----------

-- Lista pública: nombres y cantidad de sugerencias. Sin correos.
create or replace function public.amigo_estado()
returns json
language sql stable security definer set search_path = public, extensions
as $$
  select json_build_object(
    'sorteado', (select sorteado_en is not null from amigo_config),
    'participantes', coalesce((
      select json_agg(json_build_object('nombre', nombre, 'sugerencias', cardinality(sugerencias)) order by lower(nombre))
      from amigo_participantes
    ), '[]'::json)
  );
$$;

-- Inscribe a alguien, o actualiza sus datos si el correo ya existe.
create or replace function public.amigo_inscribir(p_nombre text, p_correo text, p_sugerencias text[] default '{}')
returns json
language plpgsql security definer set search_path = public, extensions
as $$
declare
  v_nombre text := regexp_replace(btrim(coalesce(p_nombre, '')), '\s+', ' ', 'g');
  v_correo text := lower(btrim(coalesce(p_correo, '')));
  v_sug    text[];
begin
  if char_length(v_nombre) not between 1 and 40 then
    raise exception 'Escribe tu nombre (máximo 40 caracteres).';
  end if;
  if char_length(v_correo) > 100 or v_correo !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
    raise exception 'Escribe un correo válido, como nombre@ejemplo.com.';
  end if;

  -- Hasta 8 sugerencias, de 80 caracteres cada una, sin líneas vacías.
  select coalesce(array_agg(s order by n), '{}') into v_sug
  from (
    select left(btrim(g), 80) as s, n
    from unnest(coalesce(p_sugerencias, '{}')) with ordinality as t(g, n)
    where btrim(g) <> ''
    order by n
    limit 8
  ) x;

  if exists (select 1 from amigo_participantes where correo = v_correo) then
    update amigo_participantes set nombre = v_nombre, sugerencias = v_sug where correo = v_correo;
    return json_build_object('estado', 'actualizado');
  end if;

  if (select sorteado_en is not null from amigo_config) then
    raise exception 'El sorteo ya se hizo; ya no se puede entrar a esta ronda.';
  end if;
  if (select count(*) from amigo_participantes) >= 200 then
    raise exception 'Se alcanzó el máximo de participantes.';
  end if;

  insert into amigo_participantes (nombre, correo, sugerencias) values (v_nombre, v_correo, v_sug);
  return json_build_object('estado', 'inscrito');
end $$;

-- Datos de una persona por su correo y, si ya hubo sorteo, a quién le regala.
-- Devuelve null si el correo no está inscrito.
create or replace function public.amigo_consultar(p_correo text)
returns json
language sql stable security definer set search_path = public, extensions
as $$
  select json_build_object(
    'nombre', p.nombre,
    'correo', p.correo,
    'sugerencias', p.sugerencias,
    'sorteado', c.sorteado_en is not null,
    'amigo', case when t.id is not null
      then json_build_object('nombre', t.nombre, 'sugerencias', t.sugerencias) end
  )
  from amigo_participantes p
  cross join amigo_config c
  left join amigo_participantes t on t.id = p.regala_a
  where p.correo = lower(btrim(coalesce(p_correo, '')));
$$;

-- ---------- Funciones del organizador (todas piden la clave) ----------

-- Sirve de login: devuelve el panel con correos si la clave es correcta.
create or replace function public.amigo_admin_entrar(p_clave text)
returns json
language plpgsql security definer set search_path = public, extensions
as $$
begin
  perform amigo__es_admin(p_clave);
  return json_build_object(
    'sorteado', (select sorteado_en is not null from amigo_config),
    'participantes', coalesce((
      select json_agg(json_build_object(
        'id', id, 'nombre', nombre, 'correo', correo, 'sugerencias', cardinality(sugerencias)
      ) order by lower(nombre))
      from amigo_participantes
    ), '[]'::json)
  );
end $$;

-- Hace el sorteo: baraja y arma un ciclo, así nadie se saca a sí mismo.
create or replace function public.amigo_admin_sortear(p_clave text)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  perform amigo__es_admin(p_clave);
  if (select sorteado_en is not null from amigo_config) then
    raise exception 'El sorteo ya está hecho. Deshazlo primero si quieres repetirlo.';
  end if;
  if (select count(*) from amigo_participantes) < 3 then
    raise exception 'Se necesitan al menos 3 participantes para sortear.';
  end if;

  with orden as materialized (
    select id, row_number() over (order by random()) as pos, count(*) over () as total
    from amigo_participantes
  )
  update amigo_participantes p
  set regala_a = recibe.id
  from orden da
  join orden recibe on recibe.pos = (da.pos % da.total) + 1
  where p.id = da.id;

  update amigo_config set sorteado_en = now() where id;
end $$;

-- Deshace el sorteo; se mantienen los participantes.
create or replace function public.amigo_admin_deshacer(p_clave text)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  perform amigo__es_admin(p_clave);
  update amigo_participantes set regala_a = null where regala_a is not null;
  update amigo_config set sorteado_en = null where id;
end $$;

-- Quita a un participante (solo antes del sorteo).
create or replace function public.amigo_admin_quitar(p_clave text, p_id uuid)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  perform amigo__es_admin(p_clave);
  if (select sorteado_en is not null from amigo_config) then
    raise exception 'Deshaz el sorteo antes de quitar a alguien.';
  end if;
  delete from amigo_participantes where id = p_id;
end $$;

-- Borra a todos los participantes y el sorteo, para empezar de cero.
create or replace function public.amigo_admin_reiniciar(p_clave text)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  perform amigo__es_admin(p_clave);
  delete from amigo_participantes where true;
  update amigo_config set sorteado_en = null where id;
end $$;

-- ---------- Permisos ----------
-- Supabase da permiso de ejecución a todo por defecto: se quita y se concede
-- solo lo que la web necesita.

revoke execute on function public.amigo_definir_clave(text)             from public, anon, authenticated;
revoke execute on function public.amigo__es_admin(text)                 from public, anon, authenticated;
revoke execute on function public.amigo_estado()                        from public;
revoke execute on function public.amigo_inscribir(text, text, text[])   from public;
revoke execute on function public.amigo_consultar(text)                 from public;
revoke execute on function public.amigo_admin_entrar(text)              from public;
revoke execute on function public.amigo_admin_sortear(text)             from public;
revoke execute on function public.amigo_admin_deshacer(text)            from public;
revoke execute on function public.amigo_admin_quitar(text, uuid)        from public;
revoke execute on function public.amigo_admin_reiniciar(text)           from public;

grant execute on function public.amigo_estado()                         to anon, authenticated;
grant execute on function public.amigo_inscribir(text, text, text[])    to anon, authenticated;
grant execute on function public.amigo_consultar(text)                  to anon, authenticated;
grant execute on function public.amigo_admin_entrar(text)               to anon, authenticated;
grant execute on function public.amigo_admin_sortear(text)              to anon, authenticated;
grant execute on function public.amigo_admin_deshacer(text)             to anon, authenticated;
grant execute on function public.amigo_admin_quitar(text, uuid)         to anon, authenticated;
grant execute on function public.amigo_admin_reiniciar(text)            to anon, authenticated;

-- Avisa a la API de Supabase que hay funciones nuevas.
notify pgrst, 'reload schema';

-- =====================================================================
-- ÚLTIMO PASO: define la clave del organizador.
-- Cambia el texto entre comillas (mínimo 8 caracteres) y ejecuta la línea.
-- Para cambiar la clave más adelante, vuelve a ejecutarla con otra.
-- =====================================================================
-- select public.amigo_definir_clave('cambia-esta-clave');
