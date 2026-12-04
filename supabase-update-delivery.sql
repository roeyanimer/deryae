-- Run this ONLY if you already ran the first setup script. It swaps in the new delivery fees.
drop function if exists place_order(text,text,text,text,boolean,text,jsonb);
create or replace function place_order(p_name text, p_email text, p_country text, p_address text,
  p_express boolean, p_payment text, p_items jsonb, p_area text default null) returns json
language plpgsql security definer set search_path = public as $$
declare v_ref text; v_total int := 0; v_items jsonb := '[]'::jsonb; r record; p record;
begin
  if p_country not in ('United Arab Emirates','Türkiye') then raise exception 'We deliver to the UAE and Türkiye only'; end if;
  if p_payment not in ('Cash on delivery','Bank transfer') then raise exception 'Invalid payment method'; end if;
  for r in select (e->>'id')::bigint as id, e->>'size' as size,
                   greatest(1, least(10, (e->>'q')::int)) as q
           from jsonb_array_elements(p_items) e loop
    select * into p from products where id = r.id and active;
    if not found then raise exception 'Unknown product'; end if;
    v_total := v_total + p.price * r.q;
    v_items := v_items || jsonb_build_array(jsonb_build_object('name', p.name, 'size', r.size, 'q', r.q, 'price', p.price));
  end loop;
  if jsonb_array_length(v_items) = 0 then raise exception 'Your bag is empty'; end if;
  v_total := v_total + case when p_express then 50                 -- delivery fee in AED
    when p_country = 'Türkiye' then 20
    else case p_area when 'Dubai' then 30 when 'Sharjah' then 30 when 'Ajman' then 40
      when 'Ras Al Khaimah' then 40 when 'Fujairah' then 40 when 'Abu Dhabi' then 50 else 20 end end;
  v_ref := 'DA-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6));
  insert into orders (ref, user_id, name, email, country, address, items, total, payment_method)
  values (v_ref, auth.uid(), p_name, lower(trim(p_email)), p_country, coalesce(p_area || ', ', '') || p_address, v_items, v_total, p_payment);
  return json_build_object('ref', v_ref, 'total', v_total);
end $$;
grant execute on function place_order(text,text,text,text,boolean,text,jsonb,text) to anon, authenticated;
