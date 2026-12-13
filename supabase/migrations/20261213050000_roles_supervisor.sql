-- Roles de supervisor (13-dic-2026): dos roles adicionales en perfiles.roles_extra
--  sup_cobros:   ve todas las carteras en Cobro y hace lo del analista en Cobro (archivos del día, meta, cobrado,
--                cambiar cartera, visitas, zonas, plantillas, nivelado, incobrables). Sirve con cualquier rol, también gestor.
--  sup_creditos: ve todo el proceso de crédito, la calidad de colocación, busca en el historial y reasigna verificadores.
--                No dictamina ni desembolsa. No aplica al gestor de cobro.

create or replace function public._cobro_sup_extra() returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from perfiles where id = auth.uid() and activo and 'sup_cobros' = any(coalesce(roles_extra, '{}')))
$f$;
create or replace function public._cobro_todo() returns boolean language sql stable security definer set search_path to 'public' as $f$
  select tiene_rol('asesor', 'analista') or _cobro_sup_extra()
$f$;
create or replace function public._cobro_sup() returns boolean language sql stable security definer set search_path to 'public' as $f$
  select tiene_rol('analista') or _cobro_sup_extra()
$f$;
create or replace function public._cred_sup() returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from perfiles where id = auth.uid() and activo and rol <> 'gestor' and 'sup_creditos' = any(coalesce(roles_extra, '{}')))
$f$;
revoke all on function public._cobro_sup_extra(), public._cobro_todo(), public._cobro_sup(), public._cred_sup() from public, anon;
grant execute on function public._cobro_sup_extra(), public._cobro_todo(), public._cobro_sup(), public._cred_sup() to authenticated;

do $m$
declare
  r record; def text; nuevo text;
  -- [función, texto a buscar, reemplazo]
  cambios text[][] := array[
    ['_cobro_claves_visibles',   'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['_cobro_puede_cliente',     'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cliente_cartera_cambiar',  'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_datos',              'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_extra',              'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_historial',          'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_recorrido_guardar',  'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_reporte_cuotas',     'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_ruta_agregar',       'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_ruta_datos',         'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_visita_cancelar',    'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_visita_programar',   'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_visitas_datos',      'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_zonas_datos',        'tiene_rol(''asesor'', ''analista'')', '_cobro_todo()'],
    ['cobro_zonas_datos',        'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['niv_datos',                'tiene_rol(''asesor'',''analista'')',  '_cobro_todo()'],
    ['niv_datos',                'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['_niv_puede',               'tiene_rol(''asesor'',''analista'')',  '_cobro_todo()'],
    ['_cobro_puede_cargar',      'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['cobro_cobrado_guardar',    'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['cobro_meta_sistema_guardar','tiene_rol(''analista'')',            '_cobro_sup()'],
    ['cobro_plantilla_guardar',  'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['cobro_zona_borrar',        'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['cobro_zona_dividir',       'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['cobro_zona_guardar',       'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['inc_datos',                'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['niv_cargar',               'tiene_rol(''analista'')',             '_cobro_sup()'],
    ['asignar_verificador',      'tiene_rol(''analista'',''asesor'')',  '(tiene_rol(''analista'',''asesor'') or _cred_sup())'],
    ['asignar_verificador_trabajo','tiene_rol(''analista'',''asesor'')','(tiene_rol(''analista'',''asesor'') or _cred_sup())'],
    ['calidad_colocacion',       'tiene_rol(''analista'')',             '(tiene_rol(''analista'') or _cred_sup())'],
    ['calidad_ingreso',          'tiene_rol(''analista'')',             '(tiene_rol(''analista'') or _cred_sup())'],
    ['calidad_resultado',        'tiene_rol(''analista'')',             '(tiene_rol(''analista'') or _cred_sup())'],
    ['calidad_segmentos',        'tiene_rol(''analista'')',             '(tiene_rol(''analista'') or _cred_sup())'],
    ['hist_buscar',              'not in (''admin'', ''analista'', ''asesor'') then', 'not in (''admin'', ''analista'', ''asesor'') and not _cred_sup() then']
  ];
  i int; n int;
begin
  for i in 1 .. array_length(cambios, 1) loop
    n := 0;
    for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = cambios[i][1] loop
      def := pg_get_functiondef(r.oid);
      if position(cambios[i][2] in def) > 0 then
        nuevo := replace(def, cambios[i][2], cambios[i][3]);
        execute nuevo; n := n + 1;
      end if;
    end loop;
    if n = 0 then raise exception 'No se encontró % en %', cambios[i][2], cambios[i][1]; end if;
  end loop;
end $m$;

create or replace function public.fijar_roles_extra(p_id uuid, p_roles text[])
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_rol text;
begin
  if coalesce(mi_rol(),'') <> 'admin' then raise exception 'Solo admin'; end if;
  if exists (select 1 from unnest(coalesce(p_roles,'{}')) r where r not in ('gerente', 'presencial', 'sup_cobros', 'sup_creditos')) then raise exception 'Rol adicional no válido'; end if;
  select rol into v_rol from perfiles where id = p_id;
  if not found then raise exception 'Usuario no encontrado'; end if;
  if v_rol = 'gestor' and coalesce(p_roles,'{}') && array['presencial'] then
    raise exception 'Un gestor de cobro no lleva "gestor presencial": póngale otro rol (por ejemplo verificador)'; end if;
  if v_rol = 'gestor' and coalesce(p_roles,'{}') && array['gerente', 'sup_creditos'] then
    raise exception 'Un gestor de cobro no puede ser gerente ni supervisor de créditos: póngale otro rol'; end if;
  update perfiles set roles_extra = (select coalesce(array_agg(distinct r), '{}') from unnest(coalesce(p_roles,'{}')) r) where id = p_id;
end $function$;

-- El gestor de cobro conserva «Supervisor de cobros» al cambiarle las carteras
create or replace function public.configurar_gestor(p_id uuid, p_carteras smallint[])
 returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if coalesce(mi_rol(),'') <> 'admin' then raise exception 'Solo admin'; end if;
  if p_id = auth.uid() then raise exception 'No puede cambiarse a sí mismo a gestor'; end if;
  if coalesce(array_length(p_carteras, 1), 0) = 0 then raise exception 'Asigne al menos una cartera al gestor'; end if;
  if exists (select 1 from unnest(p_carteras) x where not exists (select 1 from carteras where id = x)) then raise exception 'Cartera no válida'; end if;
  update perfiles set rol = 'gestor', carteras = p_carteras,
    roles_extra = case when 'sup_cobros' = any(coalesce(roles_extra, '{}')) then array['sup_cobros'] else '{}' end where id = p_id;
  if not found then raise exception 'Usuario no encontrado'; end if;
end $function$;
