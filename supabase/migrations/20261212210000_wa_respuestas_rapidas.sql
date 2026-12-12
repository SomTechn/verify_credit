-- WhatsApp: respuestas rápidas (como en WhatsApp Business). En el chat se escribe / y el atajo, y el texto queda
-- en la caja para revisarlo y enviarlo. Las comparten todos los que ven los chats; ellos mismos las agregan o cambian.
create table if not exists public.wa_respuestas (
  id bigint generated always as identity primary key,
  atajo text not null unique check (atajo ~ '^[a-z0-9_-]{1,30}$'),
  texto text not null check (length(trim(texto)) between 1 and 1000),
  orden int not null default 0,
  creado_por uuid references public.perfiles(id) on delete set null default auth.uid(),
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
alter table public.wa_respuestas enable row level security;
drop policy if exists wa_respuestas_sel on public.wa_respuestas;
drop policy if exists wa_respuestas_ins on public.wa_respuestas;
drop policy if exists wa_respuestas_upd on public.wa_respuestas;
drop policy if exists wa_respuestas_del on public.wa_respuestas;
create policy wa_respuestas_sel on public.wa_respuestas for select to authenticated using (public.puede_ver_whatsapp());
create policy wa_respuestas_ins on public.wa_respuestas for insert to authenticated with check (public.puede_ver_whatsapp());
create policy wa_respuestas_upd on public.wa_respuestas for update to authenticated using (public.puede_ver_whatsapp()) with check (public.puede_ver_whatsapp());
create policy wa_respuestas_del on public.wa_respuestas for delete to authenticated using (public.puede_ver_whatsapp());
revoke all on public.wa_respuestas from anon;
grant select, insert, update, delete on public.wa_respuestas to authenticated;

insert into public.wa_respuestas (atajo, texto, orden) values
  ('saludo', 'Hola {cliente}, gracias por escribirnos. Le atiende {yo}, asistente de crédito. Para revisar su solicitud necesito unos datos y documentos.', 1),
  ('identidad', 'Por favor, envíeme una foto clara de su identidad por los dos lados (frente y reverso).', 2),
  ('comprobante', 'Envíeme su comprobante de pago más reciente (puede mandar hasta 4). Si no tiene comprobantes, me sirven los estados de cuenta del banco de los últimos 2 meses, en foto o PDF.', 3),
  ('sector', '¿En qué ciudad y en qué colonia o sector vive?', 4),
  ('empresa', '¿En qué empresa trabaja y cuánto tiempo tiene de trabajar ahí?', 5),
  ('listo', 'Gracias, {cliente}. Ya tengo todo lo necesario. En un momento le escribe su asesora para seguir con la solicitud.', 6),
  ('noaplica', 'Gracias por su interés, {cliente}. Por ahora no podemos ofrecerle un préstamo. Si su situación cambia, con gusto puede escribirnos de nuevo.', 7)
on conflict (atajo) do nothing;
