-- Lista de bloqueo del bot de créditos según «No aplica». Parte 2: encender (se aplica con el sí de Somar).
drop trigger if exists wa_bot_lista on public.wa_conversaciones;
create trigger wa_bot_lista after update of etapa on public.wa_conversaciones
  for each row execute function private.wa_bot_lista_trg();

select cron.schedule('wa_bot_lista', '*/10 * * * *', 'select private.wa_bot_lista_tick()');

-- Los chats que ya están en «No aplica» también se bloquean
insert into public.wa_bot_lista_cola (telefono) select telefono from public.wa_conversaciones where etapa = 'no_aplica';
select private.wa_bot_lista_llamar();
