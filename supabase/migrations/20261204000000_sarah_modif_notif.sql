-- =====================================================================
-- SARAH: (1) e-mail para a Sarah a cada devis novo vindo do site;
--        (2) modificar as linhas de um devis/commande (cor, nome, quantidade...):
--            preço recalculado pelo banco, « Prix validé » volta a zero, o contrato
--            não assinado deixa de valer e um novo contrato deve ser assinado.
-- =====================================================================

alter table sarah.settings
  add column if not exists notify_email text not null default '' check (length(notify_email) <= 200);

alter table sarah.orders
  add column if not exists notified_at      timestamptz,
  add column if not exists revision         integer not null default 1,
  add column if not exists lines_changed_at timestamptz,
  add column if not exists lines_changed_by text;

-- ---------------------------------------------------------------------
-- Linhas do pedido: preço sempre calculado aqui (usado na criação e na modificação)
-- ---------------------------------------------------------------------
create or replace function sarah.write_order_items(p_order uuid, p_lines jsonb)
returns table (total_cents integer, pieces integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_total    integer := 0;
  v_pieces   integer := 0;
  v_line     jsonb;
  v_opt      jsonb;
  v_product  sarah.products%rowtype;
  v_option   sarah.options%rowtype;
  v_qty      integer;
  v_tech     text;
  v_base     integer;
  v_unit     integer;
  v_opts     jsonb;
  v_pos      integer := 0;
begin
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Commande vide';
  end if;
  if jsonb_array_length(p_lines) > 300 then
    raise exception 'Trop de lignes (max. 300)';
  end if;

  for v_line in select * from jsonb_array_elements(p_lines) loop
    v_pos := v_pos + 1;

    select * into v_product from sarah.products
    where id = (v_line ->> 'product_id')::uuid and active and kind = 'textile';
    if not found then
      raise exception 'Ligne %: modèle indisponible', v_pos;
    end if;

    v_tech := v_line ->> 'technique';
    v_base := (v_product.prices ->> v_tech)::integer;
    if v_base is null then
      raise exception 'Ligne %: % indisponible en %', v_pos, v_product.name, coalesce(v_tech, '?');
    end if;

    v_qty := (v_line ->> 'quantity')::integer;
    if v_qty is null or v_qty < 1 or v_qty > 500 then
      raise exception 'Ligne %: quantité invalide', v_pos;
    end if;
    if not (v_line ->> 'size') = any (v_product.sizes) then
      raise exception 'Ligne %: taille invalide', v_pos;
    end if;
    if jsonb_array_length(v_product.colors) > 0 and not exists (
      select 1 from jsonb_array_elements(v_product.colors) c where c ->> 'name' = v_line ->> 'color'
    ) then
      raise exception 'Ligne %: couleur invalide', v_pos;
    end if;

    v_unit := v_base;
    v_opts := '[]'::jsonb;
    for v_opt in select * from jsonb_array_elements(coalesce(v_line -> 'options', '[]'::jsonb)) loop
      select * into v_option from sarah.options where code = v_opt ->> 'code' and active;
      if not found then
        raise exception 'Ligne %: option inconnue', v_pos;
      end if;
      if v_opts @> jsonb_build_array(jsonb_build_object('code', v_option.code)) then
        continue; -- mesma opção duas vezes: ignora
      end if;
      v_unit := v_unit + v_option.price_cents;
      v_opts := v_opts || jsonb_build_array(jsonb_build_object(
        'code', v_option.code,
        'name', v_option.name,
        'detail', left(coalesce(trim(v_opt ->> 'detail'), ''), 80),
        'price_cents', v_option.price_cents
      ));
    end loop;

    insert into sarah.order_items (order_id, position, grade, person_name, product_id, product_name,
                                   technique, size, color, quantity, options, remarks, unit_price_cents)
    values (p_order, v_pos,
            left(coalesce(trim(v_line ->> 'grade'), ''), 40),
            upper(left(coalesce(trim(v_line ->> 'person_name'), ''), 80)),
            v_product.id, v_product.name, v_tech,
            v_line ->> 'size', coalesce(v_line ->> 'color', ''), v_qty, v_opts,
            left(coalesce(trim(v_line ->> 'remarks'), ''), 300),
            v_unit);

    v_total := v_total + v_qty * v_unit;
    v_pieces := v_pieces + v_qty;
  end loop;

  return query select v_total, v_pieces;
end;
$$;

-- create_order: mesma assinatura e comportamento, agora usando write_order_items
create or replace function sarah.create_order(p_contact jsonb, p_lines jsonb, p_source text default 'site')
returns table (order_number bigint, total_cents integer, pieces integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_order_id uuid;
  v_number   bigint;
  v_total    integer;
  v_pieces   integer;
  v_source   text := case when p_source = 'painel' and sarah.is_staff() then 'painel' else 'site' end;
  -- Chave aleatória criada no navegador: abre o envio dos visuels por 2 horas
  v_upload_key uuid := case when (p_contact ->> 'upload_key') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                            then (p_contact ->> 'upload_key')::uuid end;
begin
  insert into sarah.orders (contact_name, contact_phone, contact_email, unit, notes, total_cents, source, upload_key, upload_until)
  values (
    trim(p_contact ->> 'name'),
    trim(p_contact ->> 'phone'),
    coalesce(trim(p_contact ->> 'email'), ''),
    coalesce(trim(p_contact ->> 'unit'), ''),
    coalesce(trim(p_contact ->> 'notes'), ''),
    0,
    v_source,
    v_upload_key,
    case when v_upload_key is not null then now() + interval '2 hours' end
  )
  returning id, number into v_order_id, v_number;

  select w.total_cents, w.pieces into v_total, v_pieces from sarah.write_order_items(v_order_id, p_lines) w;
  update sarah.orders set total_cents = v_total, pieces = v_pieces where id = v_order_id;

  return query select v_number, v_total, v_pieces;
end;
$$;

-- ---------------------------------------------------------------------
-- « Prix validé »: só a assinatura marca; a modificação do devis desmarca
-- ---------------------------------------------------------------------
create or replace function sarah.devis_steps() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_actor text := sarah.actor_name();
begin
  -- « Prix validé » vem só da assinatura do contrato (Edge Function, sem usuário logado);
  -- exceção: update_order_lines desmarca quando as linhas mudam
  if new.prix_ok_at is distinct from old.prix_ok_at and (select auth.uid()) is not null
     and not (new.prix_ok_at is null and current_setting('sarah.lines_reset', true) = 'on') then
    raise exception 'Le prix est validé uniquement par la signature du contrat';
  end if;

  -- Cada étape: hora do servidor e autor; desmarcar apaga os dois
  if new.prix_ok_at is distinct from old.prix_ok_at then
    new.prix_ok_at := case when new.prix_ok_at is null then null else now() end;
    new.prix_ok_by := case when new.prix_ok_at is null then null else v_actor end;
  end if;
  if new.bat_ok_at is distinct from old.bat_ok_at then
    new.bat_ok_at := case when new.bat_ok_at is null then null else now() end;
    new.bat_ok_by := case when new.bat_ok_at is null then null else v_actor end;
  end if;
  if new.tailles_ok_at is distinct from old.tailles_ok_at then
    new.tailles_ok_at := case when new.tailles_ok_at is null then null else now() end;
    new.tailles_ok_by := case when new.tailles_ok_at is null then null else v_actor end;
  end if;
  if new.acompte_ok_at is distinct from old.acompte_ok_at then
    new.acompte_ok_at := case when new.acompte_ok_at is null then null else now() end;
    new.acompte_ok_by := case when new.acompte_ok_at is null then null else v_actor end;
  end if;

  -- 100 %: o devis vira commande
  if new.status = 'devis'
     and new.prix_ok_at is not null and new.bat_ok_at is not null
     and new.tailles_ok_at is not null and new.acompte_ok_at is not null then
    new.status := 'novo';
    new.converted_at := now();
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------
-- Modificar as linhas (equipe). Commande ainda não entregue volta a devis:
-- o cliente assina o novo contrato e, com as 4 étapes, ela volta a commande.
-- ---------------------------------------------------------------------
create or replace function sarah.update_order_lines(p_order uuid, p_lines jsonb)
returns table (total_cents integer, pieces integer, revision integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_status sarah.order_status;
  v_total  integer;
  v_pieces integer;
  v_rev    integer;
begin
  if not sarah.is_staff() then
    raise exception 'Accès réservé à l’équipe';
  end if;
  select o.status into v_status from sarah.orders o where o.id = p_order for update;
  if not found then
    raise exception 'Devis introuvable';
  end if;
  if v_status in ('entregue', 'cancelado') then
    raise exception 'Une commande livrée ou annulée ne peut plus être modifiée';
  end if;

  delete from sarah.order_items where order_id = p_order;
  select w.total_cents, w.pieces into v_total, v_pieces from sarah.write_order_items(p_order, p_lines) w;

  perform set_config('sarah.lines_reset', 'on', true);
  update sarah.orders o
     set total_cents = v_total,
         pieces = v_pieces,
         revision = o.revision + 1,
         lines_changed_at = now(),
         lines_changed_by = sarah.actor_name(),
         prix_ok_at = null,
         status = 'devis',
         converted_at = null
   where o.id = p_order
  returning o.revision into v_rev;
  perform set_config('sarah.lines_reset', 'off', true);

  -- Contrato ainda não assinado: o link do cliente deixa de valer
  update sarah.documents
     set status = 'remplace', client_token_hash = null
   where order_id = p_order and status = 'attente_client';

  return query select v_total, v_pieces, v_rev;
end;
$$;

revoke all on function sarah.write_order_items(uuid, jsonb), sarah.update_order_lines(uuid, jsonb) from public, anon, authenticated;
grant execute on function sarah.update_order_lines(uuid, jsonb) to authenticated;
