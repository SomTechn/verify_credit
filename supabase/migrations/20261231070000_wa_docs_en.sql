-- 31-dic-2026 (Somar): filtros «Sin información» y «Con documentos» en la bandeja de créditos.
-- docs_en = cuándo mandó el cliente su última foto o PDF por WhatsApp de créditos. La pone un disparador
-- solo para esos mensajes (WHEN), así no cuesta nada en los demás; la app lo lee con la lista de chats que ya trae.
alter table public.wa_conversaciones add column if not exists docs_en timestamptz;

create or replace function private.wa_docs_mensaje()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  begin
    update wa_conversaciones set docs_en = new.enviado_en
     where telefono = new.telefono and (docs_en is null or docs_en < new.enviado_en);
  exception when others then raise warning 'wa_docs_mensaje: %', sqlerrm;
  end;
  return null;
end $$;

revoke all on function private.wa_docs_mensaje() from public, anon, authenticated;

drop trigger if exists wa_docs_mensaje on public.wa_mensajes;
create trigger wa_docs_mensaje after insert on public.wa_mensajes
  for each row when (new.autor = 'cliente' and new.canal = 'creditos' and new.tipo in ('image','document'))
  execute function private.wa_docs_mensaje();

-- Chats que ya tienen fotos o PDF. Sin disparadores (no mueve cambiado_en ni casos): la app lo toma en la carga completa.
set local session_replication_role = replica;
update public.wa_conversaciones c set docs_en = m.ult
  from (select telefono, max(enviado_en) ult from public.wa_mensajes
         where autor = 'cliente' and canal = 'creditos' and tipo in ('image','document') group by telefono) m
 where m.telefono = c.telefono and c.docs_en is distinct from m.ult;
set local session_replication_role = origin;
