-- Deryae Atelier: database setup. Paste into Supabase > SQL Editor > New query, then Run.
-- BEFORE RUNNING: replace YOUR-ADMIN-EMAIL@example.com (last section) with the email you will sign in with as admin.

-- ===== Tables =====
create table if not exists products (
  id bigint generated always as identity primary key,
  name text not null,
  price int not null check (price > 0),          -- AED
  category text not null,
  blurb text default '',
  images text[] not null default '{}',
  sort int default 0,
  active boolean not null default true,
  created_at timestamptz default now()
);
create table if not exists orders (
  id uuid primary key default gen_random_uuid(),
  ref text unique not null,
  user_id uuid references auth.users(id) on delete set null,
  name text not null, email text not null,
  country text not null, address text not null,
  items jsonb not null, total int not null,
  payment_method text not null check (payment_method in ('Cash on delivery','Bank transfer')),
  paid boolean not null default false,
  status text not null default 'Received' check (status in ('Received','In the atelier','Shipped','Delivered')),
  created_at timestamptz default now()
);
create table if not exists messages (
  id bigint generated always as identity primary key,
  name text not null, email text not null, phone text, topic text,
  message text not null check (char_length(message) between 1 and 4000),
  created_at timestamptz default now()
);
create table if not exists subscribers (email text primary key, created_at timestamptz default now());
create table if not exists settings (key text primary key, value text not null);
create table if not exists admins (email text primary key);

-- ===== Admin check (needs a confirmed email, so keep "Confirm email" ON in Supabase Auth) =====
create or replace function is_admin() returns boolean
language sql security definer set search_path = public as $$
  select exists (select 1 from admins a join auth.users u on lower(u.email) = a.email
                 where u.id = auth.uid() and u.email_confirmed_at is not null)
$$;

-- ===== Row Level Security =====
alter table products enable row level security;
alter table orders enable row level security;
alter table messages enable row level security;
alter table subscribers enable row level security;
alter table settings enable row level security;
alter table admins enable row level security;   -- no policies: only is_admin() can read it

create policy "see products" on products for select using (active or is_admin());
create policy "admin products" on products for all using (is_admin()) with check (is_admin());

create policy "see own orders" on orders for select using (user_id = auth.uid() or is_admin());
create policy "admin update orders" on orders for update using (is_admin()) with check (is_admin());
create policy "admin delete orders" on orders for delete using (is_admin());
-- no insert policy on purpose: orders are created only through place_order() below

create policy "send message" on messages for insert with check (true);
create policy "admin read messages" on messages for select using (is_admin());
create policy "admin delete messages" on messages for delete using (is_admin());

create policy "join list" on subscribers for insert with check (true);
create policy "admin read list" on subscribers for select using (is_admin());

create policy "read settings" on settings for select using (true);
create policy "admin settings" on settings for all using (is_admin()) with check (is_admin());

-- ===== Place an order (prices are taken from the products table, never from the browser) =====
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

-- ===== Track an order with reference + email (guests included) =====
create or replace function track_order(p_ref text, p_email text) returns json
language sql security definer set search_path = public as $$
  select json_build_object('ref', ref, 'items', items, 'total', total, 'status', status,
                           'payment_method', payment_method, 'paid', paid)
  from orders where ref = upper(trim(p_ref)) and email = lower(trim(p_email))
$$;
grant execute on function place_order(text,text,text,text,boolean,text,jsonb,text) to anon, authenticated;
grant execute on function track_order(text,text) to anon, authenticated;

-- ===== Starting data =====
insert into products (name, price, category, blurb, images, sort) values
('Nour Shimmer Open Set',240,'Atelier','Shimmering navy open abaya with matching wide-leg trousers.',array['/photos/i4021.jpg','/photos/i4025.jpg','/photos/i4031.jpg','/photos/i4038.jpg','/photos/i4039.jpg'],1),
('Lina Mocha Satin Abaya',240,'Signature','Fluid mocha satin with a soft, draped fall and matching hijab.',array['/photos/i9628.jpg','/photos/i9631.jpg','/photos/i9643.jpg'],2),
('Yasmin Pleated Set',300,'Signature','Sage pleated abaya, layered open over a matching slip.',array['/photos/i9115.jpg','/photos/i9001.jpg'],3),
('Zahra Champagne Open Abaya',240,'Atelier','Champagne open abaya that catches the light as you move.',array['/photos/i4191.jpg','/photos/i4192.jpg'],4),
('Salma Printed Abaya',300,'Signature','Soft grey botanical print with a relaxed, easy cut.',array['/photos/i4063.jpg'],5),
('Amal Emerald Makhawer',65,'Makhawer','Floral with hand-embroidered neckline and emerald scarf.',array['/photos/i9475.jpg','/photos/i9476.jpg'],6),
('Dana Lilac Makhawer',65,'Makhawer','Lilac floral with embroidered detail, with burgundy scarf.',array['/photos/i9497.jpg','/photos/i9498.jpg'],7),
('Hana Golden Makhawer',65,'Makhawer','Beaded neckline on a golden print, with a violet scarf.',array['/photos/i9507.jpg','/photos/i9508.jpg'],8),
('Reem Peacock Makhawer',65,'Makhawer','Bold peacock print paired with a rich burgundy scarf.',array['/photos/i9516.jpg','/photos/i9517.jpg'],9),
('Mira Teal Makhawer',65,'Makhawer','Teal floral print with embroidered trim and grey scarf.',array['/photos/i9529.jpg','/photos/i9530.jpg'],10);

insert into settings (key, value) values ('bank_details', E'Bank name: \nAccount holder: \nIBAN: ') on conflict do nothing;

-- Replace with the email you will sign in with as admin:
insert into admins (email) values (lower('YOUR-ADMIN-EMAIL@example.com')) on conflict do nothing;
