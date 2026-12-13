-- Subir el comprobante (y el banco) de un desembolso por transferencia que se hizo sin él,
-- p. ej. los desembolsados antes de que el comprobante fuera obligatorio.
create or replace function public.desembolso_comprobante_completar(p_sid bigint, p_banco text, p_comprobante_path text, p_comprobante_mime text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; v_banco text; v_pid bigint;
begin
  if not tiene_rol('analista','asesor') then raise exception 'Sin permiso'; end if;
  s := _bloquear(p_sid);
  if s.estado <> 'desembolsada' then raise exception 'La solicitud no está desembolsada'; end if;
  if s.forma_desembolso is distinct from 'transferencia' then raise exception 'El desembolso no fue por transferencia'; end if;
  if s.desembolso_comprobante_path is not null then raise exception 'Este desembolso ya tiene comprobante'; end if;
  if coalesce(p_comprobante_path, '') not like p_sid || '/desembolso-%' then raise exception 'Suba el comprobante de la transferencia'; end if;
  v_banco := s.desembolso_banco;
  if nullif(trim(coalesce(v_banco, '')), '') is null then
    select nombre into v_banco from cj_cuentas where lower(nombre) = lower(trim(coalesce(p_banco, ''))) and lower(nombre) <> 'caja' limit 1;
    if v_banco is null then raise exception 'Elija el banco de donde salió la transferencia'; end if;
  end if;
  update solicitudes set desembolso_banco = v_banco, desembolso_comprobante_path = p_comprobante_path,
    desembolso_comprobante_mime = nullif(trim(coalesce(p_comprobante_mime, '')), ''),
    desembolso_referencia = coalesce(nullif(trim(desembolso_referencia), ''), 'Transferencia desde ' || v_banco)
   where id = p_sid;
  select id into v_pid from prestamos where solicitud_id = p_sid and origen = 'propio';
  if v_pid is not null then
    update cj_movimientos set comprobante_path = p_comprobante_path, comprobante_mime = nullif(trim(coalesce(p_comprobante_mime, '')), '')
     where origen = 'desembolso' and origen_id = v_pid and comprobante_path is null and not coalesce(conciliado, false);
    perform _presta_traslado_desembolso(p_sid);
  end if;
  perform _evento(p_sid, 'comprobante_desembolso', 'desembolsada', 'desembolsada', 'Comprobante del desembolso subido · ' || v_banco);
  return jsonb_build_object('ok', true, 'banco', v_banco, 'prestamo_id', v_pid);
end $function$;
revoke all on function public.desembolso_comprobante_completar(bigint, text, text, text) from public, anon;
grant execute on function public.desembolso_comprobante_completar(bigint, text, text, text) to authenticated;

-- la ficha trae también la forma del desembolso, para ofrecer subir el comprobante solo en transferencias
do $m$
declare d text; a text := $r$'desembolso_banco', (select s.desembolso_banco from solicitudes s where s.id = pr.solicitud_id),$r$;
begin
  d := pg_get_functiondef('public.cliente_ficha(bigint)'::regprocedure);
  if position('desembolso_forma' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'cliente_ficha cambió: no se encontró desembolso_banco'; end if;
  d := replace(d, a, a || $r$ 'desembolso_forma', (select s.forma_desembolso from solicitudes s where s.id = pr.solicitud_id),$r$);
  execute d;
end $m$;
