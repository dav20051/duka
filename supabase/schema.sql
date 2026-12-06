-- =====================================================================================
-- Duka · complete database structure (Supabase / Postgres 17)
-- Run once on an empty Supabase project to rebuild everything: tables, views, functions,
-- triggers, row level security and permissions. Contains no shop data.
-- Security model: staff never see what they are not allowed to; owners only touch their
-- own shop; expired shops are read-only; money records cannot be deleted from the app.
-- The FIRST account that signs up becomes the platform admin (see private.bootstrap_admin).
-- =====================================================================================

create schema if not exists private;
grant usage on schema private to authenticated;
create extension if not exists pgcrypto with schema extensions;

-- ===================================== TABLES ========================================
create table public.shops (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text,
  plan text not null default 'trial' check (plan in ('trial','basic','standard','premium')),
  paid_until date,
  created_at timestamptz not null default now(),
  type text not null default 'general',
  parent_id uuid references public.shops(id) on delete cascade,
  referral_code text unique,
  referred_by_shop uuid references public.shops(id) on delete set null,
  agent_code text,
  kra_pin text check (kra_pin is null or kra_pin ~ '^[A-Z][0-9]{9}[A-Z]$'),
  pay_type text, pay_number text, pay_account text, receipt_footer text,
  deletion_requested_at timestamptz,
  ui_mode text not null default 'simple' check (ui_mode in ('simple','full')),
  constraint shops_pay_check check ((pay_type is null and pay_number is null) or (pay_type in ('till','paybill','phone') and pay_number ~ '^[0-9]{5,12}$')),
  constraint shops_text_lengths check (length(name) between 1 and 120 and coalesce(length(phone),0) <= 30 and coalesce(length(pay_account),0) <= 30 and coalesce(length(receipt_footer),0) <= 200)
);
create index shops_parent_idx on public.shops (parent_id);
create index shops_referred_by_idx on public.shops (referred_by_shop);

create table public.shop_members (
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'staff' check (role in ('owner','staff')),
  primary key (shop_id, user_id)
);
create index shop_members_user_idx on public.shop_members (user_id);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null, unit text not null default 'pc',
  buy_price numeric not null default 0, sell_price numeric not null default 0,
  stock_qty numeric not null default 0, low_stock_at numeric not null default 5,
  active boolean not null default true, created_at timestamptz not null default now(),
  category text, variant text, sku text, expiry date,
  constraint products_text_lengths check (length(name) between 1 and 120 and length(unit) between 1 and 20 and coalesce(length(sku),0) <= 64
    and coalesce(length(category),0) <= 60 and coalesce(length(variant),0) <= 60)
);
create index products_shop_id_idx on public.products (shop_id);
create unique index products_shop_sku on public.products (shop_id, sku) where sku is not null;

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null, phone text, created_at timestamptz not null default now(),
  credit_limit numeric check (credit_limit is null or credit_limit >= 0),
  active boolean not null default true,
  constraint customers_text_lengths check (length(name) between 1 and 120 and coalesce(length(phone),0) <= 30)
);
create index customers_shop_idx on public.customers (shop_id);

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  total numeric not null default 0, paid numeric not null default 0,
  method text not null default 'cash', mpesa_code text check (coalesce(length(mpesa_code),0) <= 30),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  voided boolean not null default false, voided_at timestamptz, voided_by uuid
);
create index sales_shop_created_idx on public.sales (shop_id, created_at);
create index sales_customer_id_idx on public.sales (customer_id) where customer_id is not null;
create index sales_created_by_idx on public.sales (created_by);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  name text not null check (length(name) between 1 and 200),
  qty numeric not null, unit_price numeric not null, unit_cost numeric not null default 0
);
create index sale_items_sale_idx on public.sale_items (sale_id);
create index sale_items_shop_idx on public.sale_items (shop_id);
create index sale_items_product_idx on public.sale_items (product_id);

create table public.debt_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  amount numeric not null check (amount > 0),
  method text not null default 'cash', mpesa_code text check (coalesce(length(mpesa_code),0) <= 30),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);
create index debt_payments_customer_id_idx on public.debt_payments (customer_id);
create index debt_payments_shop_created_idx on public.debt_payments (shop_id, created_at);

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid references public.products(id) on delete cascade,
  change numeric not null,
  reason text not null check (reason in ('restock','sale','adjustment','stocktake','import')),
  created_at timestamptz not null default now()
);
create index stock_movements_shop_idx on public.stock_movements (shop_id, created_at);
create index stock_movements_product_idx on public.stock_movements (product_id);

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  label text not null, amount numeric not null check (amount > 0),
  created_at timestamptz not null default now(),
  category text,
  paid_from text not null default 'cash' check (paid_from in ('cash','mpesa','bank','other')),
  spent_on date not null default ((now() at time zone 'Africa/Nairobi')::date),
  created_by uuid default auth.uid(),
  constraint expenses_text_lengths check (length(label) between 1 and 200 and coalesce(length(category),0) <= 60)
);
create index expenses_shop_day_idx on public.expenses (shop_id, spent_on);

create table public.staff_invites (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  email text not null check (length(email) between 3 and 254),
  user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  perms jsonb not null default '{"credit":true,"void":true,"expenses":true,"discount":false}'
);
create index staff_invites_shop_idx on public.staff_invites (shop_id);
create index staff_invites_user_idx on public.staff_invites (user_id);
create unique index staff_invites_shop_email_key on public.staff_invites (shop_id, lower(email));

create table public.cash_counts (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  day date not null default ((now() at time zone 'Africa/Nairobi')::date),
  opening_float numeric not null default 0 check (opening_float >= 0),
  expected numeric not null,
  counted numeric not null check (counted >= 0),
  difference numeric generated always as (counted - expected) stored,
  note text check (coalesce(length(note),0) <= 200),
  counted_by uuid not null default auth.uid(),
  created_at timestamptz not null default now()
);
create index cash_counts_shop_idx on public.cash_counts (shop_id, created_at desc);

create table public.client_errors (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  user_id uuid not null default auth.uid(),
  shop_id uuid,
  message text not null check (length(message) <= 500),
  source text check (length(source) <= 300),
  stack text check (length(stack) <= 2000),
  url text check (length(url) <= 300),
  user_agent text check (length(user_agent) <= 300),
  app_version text check (length(app_version) <= 20)
);
create index client_errors_created_idx on public.client_errors (created_at desc);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null check (length(name) between 1 and 120),
  phone text check (length(phone) <= 30),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index suppliers_shop_idx on public.suppliers (shop_id);

create table public.purchases (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  supplier_id uuid references public.suppliers(id) on delete set null,
  product_id uuid references public.products(id) on delete set null,
  description text check (length(description) <= 200),
  qty numeric, total numeric not null check (total >= 0),
  paid numeric not null default 0 check (paid >= 0 and paid <= total),
  paid_from text not null default 'cash' check (paid_from in ('cash','mpesa','bank','other')),
  created_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create index purchases_shop_idx on public.purchases (shop_id, created_at);
create index purchases_supplier_idx on public.purchases (supplier_id);
create index purchases_product_idx on public.purchases (product_id);

create table public.supplier_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  amount numeric not null check (amount > 0),
  method text not null default 'cash' check (method in ('cash','mpesa','bank','other')),
  mpesa_code text check (length(mpesa_code) <= 30), note text check (length(note) <= 200),
  created_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create index supplier_payments_supplier_idx on public.supplier_payments (supplier_id);
create index supplier_payments_shop_idx on public.supplier_payments (shop_id, created_at);

-- ---------------------------- private (platform) tables ------------------------------
create table private.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table private.subscription_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  days int not null, amount numeric, mpesa_code text,
  new_paid_until date not null,
  recorded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  plan text, source text not null default 'manual',
  reversed_at timestamptz, reversed_by uuid, reverse_reason text, note text
);
create unique index subscription_payments_mpesa_code_key on private.subscription_payments (mpesa_code) where mpesa_code is not null and reversed_at is null;
create index subscription_payments_shop_idx on private.subscription_payments (shop_id, created_at);
create index subscription_payments_recorded_by_idx on private.subscription_payments (recorded_by);
create table private.agents (
  code text primary key check (code ~ '^[A-Z0-9]{3,12}$'),
  name text not null, phone text,
  commission_pct numeric not null default 20 check (commission_pct between 0 and 100),
  active boolean not null default true, created_at timestamptz not null default now()
);
create table private.referral_rewards (
  id uuid primary key default gen_random_uuid(),
  referrer_shop uuid not null references public.shops(id) on delete cascade,
  referred_shop uuid not null unique references public.shops(id) on delete cascade,
  days int not null, created_at timestamptz not null default now()
);
create index referral_rewards_referrer_idx on private.referral_rewards (referrer_shop);
create table private.settings (key text primary key, value jsonb not null);
insert into private.settings values
  ('mpesa_stk_enabled', 'false'), ('sms_enabled', 'false'),
  ('announcement', '{"active":false,"message":"","level":"info"}');
create table private.mpesa_requests (
  checkout_request_id text primary key, merchant_request_id text,
  shop_id uuid not null references public.shops(id) on delete cascade,
  plan text not null, months int not null, amount numeric not null, phone text not null,
  status text not null default 'pending' check (status in ('pending','paid','failed')),
  receipt text, result_code int, result_desc text,
  created_by uuid not null, created_at timestamptz not null default now(), updated_at timestamptz
);
create index mpesa_requests_shop_idx on private.mpesa_requests (shop_id);
create table private.sms_log (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  phone text not null, message text not null,
  status text not null default 'pending', provider_response text,
  sent_by uuid not null, created_at timestamptz not null default now()
);
create index sms_log_shop_created_idx on private.sms_log (shop_id, created_at);
create index sms_log_customer_idx on private.sms_log (customer_id);
create table private.agent_payouts (
  id uuid primary key default gen_random_uuid(),
  agent_code text not null references private.agents(code) on update cascade,
  amount numeric not null check (amount > 0), mpesa_code text, note text,
  paid_by uuid not null, created_at timestamptz not null default now()
);
create index agent_payouts_agent_code_idx on private.agent_payouts (agent_code);

-- =========================== HELPER FUNCTIONS (private) ==============================
create function private.is_shop_member(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from shop_members where shop_id = p_shop and user_id = auth.uid());
$$;
create function private.is_shop_owner(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from shop_members where shop_id = p_shop and user_id = auth.uid() and role = 'owner');
$$;
create function private.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from private.admins where user_id = auth.uid());
$$;
-- Billing happens on the main shop; branches follow it.
create function private.billing_shop(p_shop uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce(parent_id, id) from shops where id = p_shop;
$$;
create function private.shop_active(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from shops where id = private.billing_shop(p_shop)
    and (paid_until is null or paid_until >= (now() at time zone 'Africa/Nairobi')::date));
$$;
create function private.shop_plan(p_shop uuid) returns text
language sql stable security definer set search_path = public as $$
  select plan from shops where id = private.billing_shop(p_shop);
$$;
create function private.plan_limit(p_plan text, p_kind text) returns int
language sql immutable set search_path = '' as $$
  select case p_kind
    when 'staff'    then case p_plan when 'basic' then 1   when 'premium' then null else 5 end
    when 'products' then case p_plan when 'basic' then 300 else null end
  end;
$$;
create function private.plan_price(p_plan text, p_months int) returns numeric
language sql immutable set search_path = '' as $$
  select case when m is null or p_months not in (1,6,12) then null
              when p_months = 1 then m when p_months = 6 then round(m*6*0.9) else m*10 end
  from (select case p_plan when 'basic' then 500 when 'standard' then 1000 when 'premium' then 2000 end::numeric m) x;
$$;
create function private.months_to_days(p_months int) returns int
language sql immutable set search_path = '' as $$ select case p_months when 1 then 30 when 6 then 182 when 12 then 365 end $$;
create function private.new_referral_code() returns text
language plpgsql set search_path = public, extensions as $$
declare c text;
begin
  loop
    c := upper(substr(translate(encode(gen_random_bytes(8), 'base64'), '+/=0O1Il', ''), 1, 6));
    exit when length(c) = 6 and not exists (select 1 from public.shops where referral_code = c);
  end loop;
  return c;
end $$;
create function private.staff_can(p_shop uuid, p_perm text) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when private.is_shop_owner(p_shop) then true
    when not private.is_shop_member(p_shop) then false
    else coalesce((select (i.perms ->> p_perm)::boolean from staff_invites i where i.shop_id = p_shop and i.user_id = auth.uid() limit 1),
                  p_perm in ('credit','void','expenses'))
  end;
$$;

-- Payments (admin and automatic M-Pesa). First real payment of a referred shop rewards the referrer.
create function private.apply_payment(p_shop uuid, p_days int, p_amount numeric, p_code text,
                                      p_plan text, p_by uuid, p_source text)
returns date language plpgsql security definer set search_path = public as $$
declare b uuid; d date; first_payment boolean; ref uuid; today date := (now() at time zone 'Africa/Nairobi')::date;
begin
  b := private.billing_shop(p_shop);
  if b is null then raise exception 'Shop not found'; end if;
  first_payment := p_source <> 'gift' and not exists (select 1 from private.subscription_payments
                     where shop_id = b and source <> 'gift' and reversed_at is null);
  update shops set paid_until = greatest(coalesce(paid_until, today), today) + p_days,
                   plan = coalesce(p_plan, case when plan = 'trial' and p_source <> 'gift' then 'standard' else plan end)
   where id = b returning paid_until, referred_by_shop into d, ref;
  update shops s set plan = p.plan from shops p where p.id = b and s.parent_id = b;
  insert into private.subscription_payments (shop_id, days, amount, mpesa_code, new_paid_until, recorded_by, plan, source)
  values (b, p_days, p_amount, nullif(upper(btrim(p_code)), ''), d, p_by, (select plan from shops where id = b), p_source);
  if first_payment and ref is not null then
    ref := private.billing_shop(ref);
    insert into private.referral_rewards (referrer_shop, referred_shop, days) values (ref, b, 30) on conflict do nothing;
    if found then update shops set paid_until = greatest(coalesce(paid_until, today), today) + 30 where id = ref; end if;
  end if;
  return d;
end $$;

-- ===================================== VIEWS =========================================
-- Balances, plus how long the oldest unpaid debt has been open (payments clear the oldest debts first).
create view public.customer_balances with (security_invoker = true) as
select c.id as customer_id, c.shop_id, c.name, c.phone,
  coalesce((select sum(s.total - s.paid) from sales s where s.customer_id = c.id and not s.voided), 0)
   - coalesce((select sum(d.amount) from debt_payments d where d.customer_id = c.id), 0) as balance,
  c.credit_limit, c.active, c.created_at,
  (select min(x.created_at) from (
     select s.created_at, sum(s.total - s.paid) over (order by s.created_at, s.id) as cum
     from sales s where s.customer_id = c.id and not s.voided and s.total > s.paid) x
   where x.cum > coalesce((select sum(d.amount) from debt_payments d where d.customer_id = c.id), 0)) as oldest_unpaid_at,
  (select max(d.created_at) from debt_payments d where d.customer_id = c.id) as last_payment_at
from customers c;

create view public.daily_summary with (security_invoker = true) as
with s as (
  select id, shop_id, total, paid, (created_at at time zone 'Africa/Nairobi')::date as day from sales where not voided
), p as (
  select s.shop_id, s.day, sum(i.qty * (i.unit_price - i.unit_cost)) as profit
  from sale_items i join s on s.id = i.sale_id group by s.shop_id, s.day
)
select s.shop_id, s.day, sum(s.total) as sales_total, sum(s.paid) as cash_in, sum(s.total - s.paid) as new_debt,
       coalesce(max(p.profit), 0) as profit_estimate
from s left join p on p.shop_id = s.shop_id and p.day = s.day
group by s.shop_id, s.day;

create view public.low_stock with (security_invoker = true) as
select id, shop_id, name, unit, buy_price, sell_price, stock_qty, low_stock_at, active, created_at
from products where active and stock_qty <= low_stock_at;

create view public.supplier_balances with (security_invoker = true) as
select s.id as supplier_id, s.shop_id, s.name, s.phone, s.active, s.created_at,
  coalesce((select sum(p.total - p.paid) from purchases p where p.supplier_id = s.id), 0)
   - coalesce((select sum(x.amount) from supplier_payments x where x.supplier_id = s.id), 0) as owed,
  (select max(p.created_at) from purchases p where p.supplier_id = s.id) as last_purchase_at,
  (select max(x.created_at) from supplier_payments x where x.supplier_id = s.id) as last_payment_at
from suppliers s;

-- ================================ TRIGGER FUNCTIONS ==================================
-- Each sale line lowers stock; product and sale must belong to the seller's shop.
create function private.apply_sale_item_stock() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.qty is null or new.qty <= 0 then raise exception 'Quantity must be greater than zero'; end if;
  if not exists (select 1 from sales s where s.id = new.sale_id and s.shop_id = new.shop_id and not s.voided) then
    raise exception 'Sale does not belong to this shop';
  end if;
  if new.product_id is not null then
    update products set stock_qty = stock_qty - new.qty where id = new.product_id and shop_id = new.shop_id;
    if not found then raise exception 'Product does not belong to this shop'; end if;
    insert into stock_movements (shop_id, product_id, change, reason) values (new.shop_id, new.product_id, -new.qty, 'sale');
  end if;
  return new;
end $$;

-- Subscription fields can only be changed by the server (runs as the caller on purpose).
create function private.protect_shop_billing() returns trigger
language plpgsql set search_path = public as $$
begin
  if current_user in ('anon', 'authenticated')
     and (new.paid_until is distinct from old.paid_until or new.plan is distinct from old.plan or new.id <> old.id) then
    raise exception 'Billing fields can only be changed by the server';
  end if;
  return new;
end $$;

create function private.enforce_plan_limits() returns trigger
language plpgsql security definer set search_path = public as $$
declare p text; lim int; n int;
begin
  p := private.shop_plan(new.shop_id);
  if tg_table_name = 'staff_invites' then
    lim := private.plan_limit(p, 'staff');
    if lim is not null then
      select count(*) into n from staff_invites where shop_id = new.shop_id;
      if n >= lim then raise exception 'Your % plan allows % staff account(s). Upgrade to add more.', initcap(p), lim; end if;
    end if;
  elsif tg_table_name = 'products' then
    if tg_op = 'UPDATE' and (old.active or not new.active) then return new; end if;
    if tg_op = 'INSERT' and not coalesce(new.active, true) then return new; end if;
    lim := private.plan_limit(p, 'products');
    if lim is not null then
      select count(*) into n from products where shop_id = new.shop_id and active;
      if n >= lim then raise exception 'Your % plan allows % products. Upgrade to Standard for unlimited products.', initcap(p), lim; end if;
    end if;
  end if;
  return new;
end $$;

-- Offline sales keep their time, but never in the future or more than 7 days back.
create function private.clamp_sale_time() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.created_at is null or new.created_at > now() + interval '5 minutes' or new.created_at < now() - interval '7 days' then
    new.created_at := now();
  end if;
  return new;
end $$;

-- Selling on credit needs the "credit" permission (runs as the caller).
create function private.check_sale_perms() returns trigger
language plpgsql security invoker set search_path = public as $$
begin
  if current_user in ('anon','authenticated') and new.total > new.paid and not private.staff_can(new.shop_id, 'credit') then
    raise exception 'You are not allowed to sell on credit. Ask the shop owner.';
  end if;
  return new;
end $$;

-- Only owners change credit limits or hide customers; customers who owe cannot be hidden (runs as the caller).
create function private.protect_customer() returns trigger
language plpgsql security invoker set search_path = public as $$
declare bal numeric;
begin
  if new.shop_id <> old.shop_id then raise exception 'Customers cannot move between shops'; end if;
  if current_user in ('anon','authenticated') and (new.credit_limit is distinct from old.credit_limit or new.active is distinct from old.active)
     and not private.is_shop_owner(old.shop_id) then
    raise exception 'Only the shop owner can change credit limits or remove customers';
  end if;
  if old.active and not new.active then
    select balance into bal from customer_balances where customer_id = old.id;
    if coalesce(bal, 0) > 0 then raise exception 'This customer still owes %. Record the payment first.', bal; end if;
  end if;
  return new;
end $$;

create function private.check_customer_shop() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.customer_id is not null and not exists (select 1 from customers c where c.id = new.customer_id and c.shop_id = new.shop_id) then
    raise exception 'Customer does not belong to this shop';
  end if;
  return new;
end $$;

create function private.check_supplier_shop() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.supplier_id is not null and not exists (select 1 from suppliers s where s.id = new.supplier_id and s.shop_id = new.shop_id) then
    raise exception 'Supplier does not belong to this shop';
  end if;
  return new;
end $$;

-- At most 30 error reports per person per 10 minutes; old reports are cleaned up.
create function private.limit_client_errors() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from client_errors where user_id = new.user_id and created_at > now() - interval '10 minutes') >= 30 then return null; end if;
  delete from client_errors where created_at < now() - interval '60 days';
  return new;
end $$;

-- The first account to sign up on a fresh database becomes the platform admin.
-- More admins are added by an existing admin directly in the database.
create function private.bootstrap_admin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from private.admins) then
    insert into private.admins (user_id) values (new.id) on conflict do nothing;
  end if;
  return new;
end $$;

-- ===================================== TRIGGERS ======================================
create trigger trg_sale_item_stock after insert on public.sale_items for each row execute function private.apply_sale_item_stock();
create trigger trg_protect_shop_billing before update on public.shops for each row execute function private.protect_shop_billing();
create trigger trg_staff_limit before insert on public.staff_invites for each row execute function private.enforce_plan_limits();
create trigger trg_product_limit before insert or update of active on public.products for each row execute function private.enforce_plan_limits();
create trigger trg_clamp_sale_time before insert on public.sales for each row execute function private.clamp_sale_time();
create trigger trg_sale_perms before insert on public.sales for each row execute function private.check_sale_perms();
create trigger trg_sale_customer before insert or update of customer_id on public.sales for each row execute function private.check_customer_shop();
create trigger trg_debt_payment_customer before insert or update on public.debt_payments for each row execute function private.check_customer_shop();
create trigger trg_protect_customer before update on public.customers for each row execute function private.protect_customer();
create trigger trg_purchase_supplier before insert or update on public.purchases for each row execute function private.check_supplier_shop();
create trigger trg_supplier_payment_supplier before insert or update on public.supplier_payments for each row execute function private.check_supplier_shop();
create trigger trg_limit_client_errors before insert on public.client_errors for each row execute function private.limit_client_errors();
create trigger trg_bootstrap_admin after insert on auth.users for each row execute function private.bootstrap_admin();

-- ================================ APP FUNCTIONS (public) =============================
create function public.claim_invites() returns void
language plpgsql security definer set search_path = public as $$
declare e text;
begin
  if auth.uid() is null then return; end if;
  -- Only a CONFIRMED email can claim staff invites (prevents signing up with someone else's address)
  select lower(u.email) into e from auth.users u where u.id = auth.uid() and u.email_confirmed_at is not null;
  if e is null then return; end if;
  insert into shop_members (shop_id, user_id, role)
    select shop_id, auth.uid(), 'staff' from staff_invites where lower(email) = e and user_id is null
  on conflict do nothing;
  update staff_invites set user_id = auth.uid() where lower(email) = e and user_id is null;
end $$;

create function public.create_shop(p_name text, p_phone text default null, p_type text default 'general',
                                   p_ref text default null, p_parent uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid; r text := upper(nullif(btrim(p_ref), '')); ref_shop uuid; agent text; par shops%rowtype;
        today date := (now() at time zone 'Africa/Nairobi')::date;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if p_name is null or length(btrim(p_name)) = 0 or length(p_name) > 120 then raise exception 'Invalid shop name'; end if;
  if coalesce(p_type, 'general') not in ('general','hardware','boutique','pharmacy','agrovet','other') then raise exception 'Unknown shop type'; end if;
  if p_parent is not null then
    select * into par from shops where id = p_parent;
    if not found or par.parent_id is not null or not private.is_shop_owner(p_parent) then raise exception 'Not allowed'; end if;
    if par.plan <> 'premium' or not private.shop_active(p_parent) then raise exception 'Branches are part of the Premium plan'; end if;
    if (select count(*) from shops where parent_id = p_parent) >= 2 then raise exception 'Premium includes up to 3 shops. Contact us for more.'; end if;
    insert into shops (name, phone, type, plan, paid_until, parent_id, referral_code)
    values (btrim(p_name), p_phone, coalesce(p_type, 'general'), 'premium', null, p_parent, private.new_referral_code())
    returning id into new_id;
  else
    if exists (select 1 from shop_members where user_id = auth.uid()) then
      raise exception 'This account already belongs to a shop. Contact us to add another shop.';
    end if;
    if r is not null then
      select id into ref_shop from shops where referral_code = r;
      if ref_shop is null then select code into agent from private.agents where code = r and active; end if;
      if ref_shop is null and agent is null then raise exception 'That referral or agent code was not found'; end if;
    end if;
    insert into shops (name, phone, type, paid_until, referral_code, referred_by_shop, agent_code)
    values (btrim(p_name), p_phone, coalesce(p_type, 'general'), today + 30, private.new_referral_code(), ref_shop, agent)
    returning id into new_id;
  end if;
  insert into shop_members (shop_id, user_id, role) values (new_id, auth.uid(), 'owner');
  return new_id;
end $$;

create function public.remove_staff(p_invite uuid) returns void
language plpgsql security definer set search_path = public as $$
declare i staff_invites%rowtype;
begin
  select * into i from staff_invites where id = p_invite;
  if not found or not private.is_shop_owner(i.shop_id) then raise exception 'Not allowed'; end if;
  if i.user_id is not null then delete from shop_members where shop_id = i.shop_id and user_id = i.user_id and role = 'staff'; end if;
  delete from staff_invites where id = p_invite;
end $$;

create function public.void_sale(p_sale uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v sales%rowtype; r text;
begin
  select * into v from sales where id = p_sale for update;
  if not found then raise exception 'Sale not found'; end if;
  select role into r from shop_members where shop_id = v.shop_id and user_id = auth.uid();
  if r is null then raise exception 'Not allowed'; end if;
  if not private.shop_active(v.shop_id) then raise exception 'Subscription ended'; end if;
  if not private.staff_can(v.shop_id, 'void') then raise exception 'You are not allowed to void sales. Ask the shop owner.'; end if;
  if v.voided then raise exception 'Already voided'; end if;
  if r = 'staff' and v.created_at < now() - interval '30 minutes' then
    raise exception 'Staff can only void sales from the last 30 minutes. Ask the owner.';
  end if;
  update products p set stock_qty = p.stock_qty + i.qty from sale_items i where i.sale_id = v.id and i.product_id = p.id;
  insert into stock_movements (shop_id, product_id, change, reason)
    select v.shop_id, i.product_id, i.qty, 'adjustment' from sale_items i where i.sale_id = v.id and i.product_id is not null;
  update sales set voided = true, voided_at = now(), voided_by = auth.uid() where id = v.id;
end $$;

-- Delivery: add stock, update prices, optionally record the supplier and what was paid (runs as the caller).
create function public.restock_product(p_product uuid, p_qty numeric, p_buy numeric default null,
  p_sell numeric default null, p_expiry date default null, p_supplier uuid default null, p_paid numeric default null,
  p_paid_from text default 'cash')
returns numeric language plpgsql security invoker set search_path = public as $$
declare v_shop uuid; v_new numeric; v_cost numeric; v_total numeric;
begin
  if p_qty is null or p_qty <= 0 then raise exception 'Quantity must be greater than zero'; end if;
  if (p_buy is not null and p_buy < 0) or (p_sell is not null and p_sell < 0) then raise exception 'Prices cannot be negative'; end if;
  update products set stock_qty = stock_qty + p_qty, buy_price = coalesce(p_buy, buy_price), sell_price = coalesce(p_sell, sell_price),
         expiry = coalesce(p_expiry, expiry)
   where id = p_product returning shop_id, stock_qty, buy_price into v_shop, v_new, v_cost;
  if v_shop is null then raise exception 'Product not found or not allowed'; end if;
  insert into stock_movements (shop_id, product_id, change, reason) values (v_shop, p_product, p_qty, 'restock');
  if p_supplier is not null then
    v_total := round(p_qty * coalesce(v_cost, 0), 2);
    insert into purchases (shop_id, supplier_id, product_id, description, qty, total, paid, paid_from)
    values (v_shop, p_supplier, p_product, (select name from products where id = p_product), p_qty, v_total,
            least(v_total, greatest(0, coalesce(p_paid, v_total))), coalesce(p_paid_from, 'cash'));
  end if;
  return v_new;
end $$;

-- Stock-take: set counted quantities and log each difference (runs as the caller).
create function public.apply_stocktake(p_shop uuid, p_counts jsonb)
returns table (changed int, units_missing numeric, value_missing numeric, value_extra numeric)
language plpgsql security invoker set search_path = public as $$
declare r record; v_changed int := 0; v_um numeric := 0; v_vm numeric := 0; v_ve numeric := 0; d numeric;
begin
  if jsonb_typeof(p_counts) <> 'array' or jsonb_array_length(p_counts) > 5000 then raise exception 'Bad stock-take data'; end if;
  for r in
    select p.id, p.stock_qty, p.buy_price, (c->>'qty')::numeric as counted
    from jsonb_array_elements(p_counts) c join products p on p.id = (c->>'id')::uuid and p.shop_id = p_shop
    for update of p
  loop
    if r.counted is null or r.counted < 0 then raise exception 'Counts cannot be negative'; end if;
    d := r.counted - r.stock_qty;
    if d <> 0 then
      update products set stock_qty = r.counted where id = r.id;
      if not found then raise exception 'Not allowed'; end if;
      insert into stock_movements (shop_id, product_id, change, reason) values (p_shop, r.id, d, 'stocktake');
      v_changed := v_changed + 1;
      if d < 0 then v_um := v_um - d; v_vm := v_vm - d * coalesce(r.buy_price, 0); else v_ve := v_ve + d * coalesce(r.buy_price, 0); end if;
    end if;
  end loop;
  return query select v_changed, v_um, round(v_vm, 2), round(v_ve, 2);
end $$;

-- Report for any date range (runs as the caller, so shop access rules apply)
create function public.shop_report(p_shop uuid, p_from date, p_to date) returns jsonb
language sql stable security invoker set search_path = public as $$
  with s as (select * from sales where shop_id = p_shop and not voided
               and (created_at at time zone 'Africa/Nairobi')::date between p_from and p_to),
       vd as (select count(*) as n, coalesce(sum(total), 0) as amt from sales where shop_id = p_shop and voided
               and (created_at at time zone 'Africa/Nairobi')::date between p_from and p_to),
       i as (select i.* from sale_items i join s on s.id = i.sale_id),
       d as (select * from debt_payments where shop_id = p_shop and (created_at at time zone 'Africa/Nairobi')::date between p_from and p_to),
       e as (select * from expenses where shop_id = p_shop and spent_on between p_from and p_to),
       pu as (select * from purchases where shop_id = p_shop and (created_at at time zone 'Africa/Nairobi')::date between p_from and p_to),
       sp as (select * from supplier_payments where shop_id = p_shop and (created_at at time zone 'Africa/Nairobi')::date between p_from and p_to)
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'sales_total', coalesce((select sum(total) from s), 0),
    'sales_count', (select count(*) from s),
    'cash_sales', coalesce((select sum(paid) from s where method <> 'mpesa'), 0),
    'mpesa_sales', coalesce((select sum(paid) from s where method = 'mpesa'), 0),
    'new_debt', coalesce((select sum(total - paid) from s), 0),
    'debt_cash', coalesce((select sum(amount) from d where method <> 'mpesa'), 0),
    'debt_mpesa', coalesce((select sum(amount) from d where method = 'mpesa'), 0),
    'expenses', coalesce((select sum(amount) from e), 0),
    'expenses_cash', coalesce((select sum(amount) from e where paid_from = 'cash'), 0),
    'purchases', coalesce((select sum(total) from pu), 0),
    'supplier_paid', coalesce((select sum(paid) from pu), 0) + coalesce((select sum(amount) from sp), 0),
    'supplier_cash', coalesce((select sum(paid) from pu where paid_from = 'cash'), 0) + coalesce((select sum(amount) from sp where method = 'cash'), 0),
    'gross_profit', coalesce((select sum(qty * (unit_price - unit_cost)) from i), 0),
    'voided_count', (select n from vd), 'voided_total', (select amt from vd),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', x.dy, 'sales', x.t) order by x.dy) from
       (select (created_at at time zone 'Africa/Nairobi')::date as dy, sum(total) as t from s group by 1) x), '[]'),
    'by_staff', coalesce((select jsonb_agg(jsonb_build_object('user', x.created_by, 'sales', x.t, 'count', x.n) order by x.t desc) from
       (select created_by, sum(total) as t, count(*) as n from s group by created_by) x), '[]'),
    'top_items', coalesce((select jsonb_agg(jsonb_build_object('name', x.name, 'qty', x.q, 'revenue', x.r, 'profit', x.pr) order by x.r desc) from
       (select name, sum(qty) as q, sum(qty * unit_price) as r, sum(qty * (unit_price - unit_cost)) as pr from i group by name order by 3 desc limit 10) x), '[]'),
    'expense_by_cat', coalesce((select jsonb_agg(jsonb_build_object('category', x.c, 'amount', x.a) order by x.a desc) from
       (select coalesce(nullif(category, ''), 'Other') as c, sum(amount) as a from e group by 1) x), '[]'));
$$;

create function public.shop_billing(p_shop uuid)
returns table (plan text, paid_until date, is_branch boolean, main_shop uuid, branches bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_shop_member(p_shop) then raise exception 'Not allowed'; end if;
  return query select b.plan, b.paid_until, b.id <> p_shop, b.id, (select count(*) from shops x where x.parent_id = b.id)
  from shops b where b.id = private.billing_shop(p_shop);
end $$;

create function public.my_permissions(p_shop uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('credit', private.staff_can(p_shop,'credit'), 'void', private.staff_can(p_shop,'void'),
                            'expenses', private.staff_can(p_shop,'expenses'), 'discount', private.staff_can(p_shop,'discount'));
$$;

create function public.my_referrals(p_shop uuid) returns table (signed_up bigint, rewarded bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_shop_owner(p_shop) then raise exception 'Not allowed'; end if;
  return query select (select count(*) from shops where referred_by_shop = private.billing_shop(p_shop)),
                      (select count(*) from private.referral_rewards where referrer_shop = private.billing_shop(p_shop));
end $$;

create function public.shop_team(p_shop uuid) returns table (user_id uuid, email text, role text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_shop_owner(p_shop) then raise exception 'Not allowed'; end if;
  return query select m.user_id, u.email::text, m.role from shop_members m join auth.users u on u.id = m.user_id where m.shop_id = p_shop;
end $$;

create function public.my_subscription_payments(p_shop uuid)
returns table (paid_on timestamptz, plan text, days int, amount numeric, mpesa_code text, paid_until date, source text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_shop_owner(p_shop) then raise exception 'Not allowed'; end if;
  return query select p.created_at, p.plan, p.days, p.amount, p.mpesa_code, p.new_paid_until, p.source
    from private.subscription_payments p where p.shop_id = private.billing_shop(p_shop) order by p.created_at desc limit 50;
end $$;

create function public.request_shop_deletion(p_shop uuid, p_cancel boolean default false) returns timestamptz
language plpgsql security definer set search_path = public as $$
declare d timestamptz;
begin
  if not private.is_shop_owner(p_shop) then raise exception 'Not allowed'; end if;
  update shops set deletion_requested_at = case when p_cancel then null else now() end
   where id = private.billing_shop(p_shop) returning deletion_requested_at into d;
  return d;
end $$;

create function public.am_i_admin() returns boolean
language sql stable set search_path = public as $$ select private.is_admin(); $$;

create function public.app_settings() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(key, value), '{}') from private.settings where key in ('mpesa_stk_enabled','sms_enabled','announcement');
$$;

create function public.my_mpesa_status(p_checkout text)
returns table (status text, result_desc text, paid_until date)
language sql stable security definer set search_path = public as $$
  select r.status, r.result_desc, s.paid_until from private.mpesa_requests r join shops s on s.id = r.shop_id
  where r.checkout_request_id = p_checkout and r.created_by = auth.uid();
$$;

-- ------------------------------ Admin (platform owner) -------------------------------
create function public.admin_list_shops()
returns table (id uuid, name text, phone text, type text, plan text, paid_until date, created_at timestamptz,
               owner_email text, members bigint, products bigint, sales_30d numeric, last_sale timestamptz,
               parent_id uuid, agent_code text, referred_by text, deletion_requested_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  select s.id, s.name, s.phone, s.type, s.plan,
    (select b.paid_until from shops b where b.id = coalesce(s.parent_id, s.id)), s.created_at,
    (select u.email::text from shop_members m join auth.users u on u.id = m.user_id where m.shop_id = s.id and m.role = 'owner' order by m.user_id limit 1),
    (select count(*) from shop_members m where m.shop_id = s.id),
    (select count(*) from products p where p.shop_id = s.id and p.active),
    (select coalesce(sum(x.total), 0) from sales x where x.shop_id = s.id and not x.voided and x.created_at > now() - interval '30 days'),
    (select max(x.created_at) from sales x where x.shop_id = s.id),
    s.parent_id, s.agent_code, (select r.name from shops r where r.id = s.referred_by_shop), s.deletion_requested_at
  from shops s order by s.deletion_requested_at desc nulls last, coalesce((select b.paid_until from shops b where b.id = coalesce(s.parent_id, s.id)), '1900-01-01'), s.name;
end $$;

create function public.admin_extend_shop(p_shop uuid, p_days int, p_amount numeric default null,
                                         p_mpesa_code text default null, p_plan text default null)
returns date language plpgsql security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if p_days is null or p_days < 1 or p_days > 400 then raise exception 'Days must be between 1 and 400'; end if;
  if p_plan is not null and p_plan not in ('basic','standard','premium') then raise exception 'Unknown plan'; end if;
  if nullif(btrim(p_mpesa_code), '') is not null and exists (select 1 from private.subscription_payments
       where mpesa_code = upper(btrim(p_mpesa_code)) and reversed_at is null) then
    raise exception 'This M-Pesa code has already been recorded';
  end if;
  return private.apply_payment(p_shop, p_days, p_amount, p_mpesa_code, p_plan, auth.uid(), 'manual');
end $$;

create function public.admin_gift_days(p_shop uuid, p_days int, p_reason text) returns date
language plpgsql security definer set search_path = public as $$
declare d date;
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then raise exception 'Gift between 1 and 90 days'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Write a short reason'; end if;
  d := private.apply_payment(p_shop, p_days, 0, null, null, auth.uid(), 'gift');
  update private.subscription_payments set note = left(btrim(p_reason), 200)
   where id = (select id from private.subscription_payments where shop_id = private.billing_shop(p_shop) order by created_at desc limit 1);
  return d;
end $$;

create function public.admin_reverse_payment(p_payment uuid, p_reason text) returns date
language plpgsql security definer set search_path = public as $$
declare p private.subscription_payments%rowtype; d date;
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Write a short reason'; end if;
  select * into p from private.subscription_payments where id = p_payment for update;
  if not found then raise exception 'Payment not found'; end if;
  if p.reversed_at is not null then raise exception 'Already reversed'; end if;
  update private.subscription_payments set reversed_at = now(), reversed_by = auth.uid(), reverse_reason = left(btrim(p_reason), 200) where id = p_payment;
  update shops set paid_until = paid_until - p.days where id = p.shop_id returning paid_until into d;
  return d;
end $$;

create function public.admin_list_payments(p_search text default null, p_limit int default 100)
returns table (id uuid, paid_on timestamptz, shop_id uuid, shop_name text, plan text, days int, amount numeric, mpesa_code text,
               source text, note text, paid_until date, recorded_by text, reversed_at timestamptz, reverse_reason text)
language plpgsql stable security definer set search_path = public as $$
declare q text := '%' || lower(coalesce(btrim(p_search), '')) || '%';
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  select p.id, p.created_at, p.shop_id, s.name, p.plan, p.days, p.amount, p.mpesa_code, p.source, p.note, p.new_paid_until,
         (select u.email::text from auth.users u where u.id = p.recorded_by), p.reversed_at, p.reverse_reason
  from private.subscription_payments p join shops s on s.id = p.shop_id
  where lower(coalesce(p.mpesa_code,'') || ' ' || s.name || ' ' || coalesce(p.note,'')) like q
  order by p.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500);
end $$;

create function public.admin_revenue() returns table (month text, payments bigint, amount numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  select to_char(date_trunc('month', p.created_at at time zone 'Africa/Nairobi'), 'YYYY-MM'), count(*), coalesce(sum(p.amount), 0)
  from private.subscription_payments p where p.reversed_at is null and p.source <> 'gift'
  group by 1 order by 1 desc limit 12;
end $$;

create function public.admin_set_shop_type(p_shop uuid, p_type text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if p_type not in ('general','hardware','boutique','pharmacy','agrovet','other') then raise exception 'Unknown shop type'; end if;
  update shops set type = p_type where id = p_shop;
  if not found then raise exception 'Shop not found'; end if;
end $$;

create function public.admin_delete_shop(p_shop uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if not exists (select 1 from shops where id = p_shop and deletion_requested_at is not null) then
    raise exception 'The owner has not asked for this shop to be deleted';
  end if;
  delete from shops where id = p_shop or parent_id = p_shop;
end $$;

create function public.admin_list_agents()
returns table (code text, name text, phone text, commission_pct numeric, active boolean,
               signups bigint, paying bigint, revenue numeric, commission numeric, paid_out numeric, balance numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  with rev as (select s.agent_code, count(distinct p.shop_id) as paying, coalesce(sum(p.amount), 0) as revenue
               from private.subscription_payments p join shops s on s.id = p.shop_id
               where p.reversed_at is null and p.source <> 'gift' group by s.agent_code),
       po as (select agent_code, sum(amount) as paid from private.agent_payouts group by agent_code)
  select a.code, a.name, a.phone, a.commission_pct, a.active,
    (select count(*) from shops s where s.agent_code = a.code),
    coalesce(r.paying, 0), coalesce(r.revenue, 0), round(coalesce(r.revenue, 0) * a.commission_pct / 100),
    coalesce(po.paid, 0), round(coalesce(r.revenue, 0) * a.commission_pct / 100) - coalesce(po.paid, 0)
  from private.agents a left join rev r on r.agent_code = a.code left join po on po.agent_code = a.code
  order by a.created_at;
end $$;

create function public.admin_save_agent(p_code text, p_name text, p_phone text default null,
                                        p_commission numeric default 20, p_active boolean default true)
returns void language plpgsql security definer set search_path = public as $$
declare c text := upper(btrim(p_code));
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if exists (select 1 from shops where referral_code = c) then raise exception 'Code already used by a shop'; end if;
  insert into private.agents (code, name, phone, commission_pct, active) values (c, btrim(p_name), p_phone, p_commission, p_active)
  on conflict (code) do update set name = excluded.name, phone = excluded.phone, commission_pct = excluded.commission_pct, active = excluded.active;
end $$;

create function public.admin_pay_agent(p_code text, p_amount numeric, p_mpesa_code text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount paid'; end if;
  insert into private.agent_payouts (agent_code, amount, mpesa_code, note, paid_by)
  values (upper(btrim(p_code)), p_amount, nullif(upper(btrim(p_mpesa_code)), ''), nullif(btrim(p_note), ''), auth.uid());
end $$;

create function public.admin_agent_payouts(p_code text)
returns table (paid_on timestamptz, amount numeric, mpesa_code text, note text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query select a.created_at, a.amount, a.mpesa_code, a.note from private.agent_payouts a where a.agent_code = upper(p_code) order by a.created_at desc;
end $$;

create function public.admin_set_setting(p_key text, p_value jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  if p_key in ('mpesa_stk_enabled','sms_enabled') then
    if jsonb_typeof(p_value) <> 'boolean' then raise exception 'Must be true or false'; end if;
  elsif p_key = 'announcement' then
    if jsonb_typeof(p_value) <> 'object' or length(coalesce(p_value->>'message','')) > 300
       or coalesce(p_value->>'level','info') not in ('info','warning') then raise exception 'Bad announcement'; end if;
    p_value := jsonb_build_object('active', coalesce((p_value->>'active')::boolean, false), 'message', coalesce(p_value->>'message',''),
                                  'level', coalesce(p_value->>'level','info'), 'id', extract(epoch from now())::bigint);
  else raise exception 'Unknown setting'; end if;
  insert into private.settings (key, value) values (p_key, p_value) on conflict (key) do update set value = excluded.value;
end $$;

create function public.admin_growth()
returns table (month text, new_shops bigint, paying bigint, lost bigint, revenue numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  with m as (select generate_series(date_trunc('month', now() at time zone 'Africa/Nairobi') - interval '11 months',
                                    date_trunc('month', now() at time zone 'Africa/Nairobi'), interval '1 month')::date as ms),
       mm as (select ms, least((ms + interval '1 month' - interval '1 day')::date, (now() at time zone 'Africa/Nairobi')::date) as me from m),
       paid as (select p.shop_id, (p.created_at at time zone 'Africa/Nairobi')::date as from_d, p.new_paid_until as to_d
                from private.subscription_payments p where p.reversed_at is null and p.source <> 'gift'),
       cov as (select mm.ms, mm.me, s.id as shop_id,
                 exists (select 1 from paid x where x.shop_id = s.id and x.from_d <= mm.me and x.to_d >= mm.me) as is_paying
               from mm cross join shops s where s.parent_id is null)
  select to_char(mm.ms, 'YYYY-MM'),
    (select count(*) from shops s where s.parent_id is null and (s.created_at at time zone 'Africa/Nairobi')::date between mm.ms and (mm.ms + interval '1 month' - interval '1 day')::date),
    (select count(*) from cov c where c.ms = mm.ms and c.is_paying),
    (select count(*) from cov c join cov prev on prev.shop_id = c.shop_id and prev.ms = (c.ms - interval '1 month')::date
       where c.ms = mm.ms and prev.is_paying and not c.is_paying),
    (select coalesce(sum(p.amount), 0) from private.subscription_payments p where p.reversed_at is null and p.source <> 'gift'
       and date_trunc('month', p.created_at at time zone 'Africa/Nairobi')::date = mm.ms)
  from mm order by mm.ms;
end $$;

create function public.admin_errors(p_days int default 7)
returns table (message text, source text, times bigint, people bigint, shops text, first_seen timestamptz, last_seen timestamptz, app_version text, sample_stack text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not private.is_admin() then raise exception 'Not allowed'; end if;
  return query
  select e.message, e.source, count(*), count(distinct e.user_id),
    (select string_agg(distinct s.name, ', ') from client_errors x join shops s on s.id = x.shop_id where x.message = e.message and x.created_at > now() - make_interval(days => p_days)),
    min(e.created_at), max(e.created_at), max(e.app_version), (array_agg(e.stack order by e.created_at desc))[1]
  from client_errors e where e.created_at > now() - make_interval(days => greatest(1, least(p_days, 60)))
  group by e.message, e.source order by max(e.created_at) desc limit 100;
end $$;

create function public.admin_clear_errors() returns void
language plpgsql security definer set search_path = public as $$
begin if not private.is_admin() then raise exception 'Not allowed'; end if; delete from client_errors; end $$;

-- --------------------- Called only by Edge Functions (service role) ------------------
create function public.svc_mpesa_prepare(p_user uuid, p_shop uuid, p_plan text, p_months int)
returns table (billing_shop uuid, amount numeric, shop_name text)
language plpgsql security definer set search_path = public as $$
declare b uuid := private.billing_shop(p_shop);
begin
  if b is null or not exists (select 1 from shop_members where shop_id = p_shop and user_id = p_user and role = 'owner') then
    raise exception 'Only the shop owner can pay';
  end if;
  if private.plan_price(p_plan, p_months) is null then raise exception 'Unknown plan or period'; end if;
  if (select count(*) from private.mpesa_requests where shop_id = b and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'Too many payment attempts. Please wait a few minutes.';
  end if;
  return query select b, private.plan_price(p_plan, p_months), (select name from shops where id = b);
end $$;

create function public.svc_mpesa_record(p_checkout text, p_merchant text, p_shop uuid, p_plan text,
                                        p_months int, p_amount numeric, p_phone text, p_user uuid)
returns void language sql security definer set search_path = public as $$
  insert into private.mpesa_requests (checkout_request_id, merchant_request_id, shop_id, plan, months, amount, phone, created_by)
  values (p_checkout, p_merchant, p_shop, p_plan, p_months, p_amount, p_phone, p_user);
$$;

create function public.svc_mpesa_complete(p_checkout text, p_result_code int, p_desc text, p_receipt text, p_amount numeric)
returns text language plpgsql security definer set search_path = public as $$
declare r private.mpesa_requests%rowtype;
begin
  select * into r from private.mpesa_requests where checkout_request_id = p_checkout for update;
  if not found then return 'unknown'; end if;
  if r.status <> 'pending' then return r.status; end if;
  if p_result_code = 0 and p_receipt is not null and coalesce(p_amount, 0) >= r.amount then
    update private.mpesa_requests set status = 'paid', receipt = p_receipt, result_code = 0, result_desc = p_desc, updated_at = now() where checkout_request_id = p_checkout;
    perform private.apply_payment(r.shop_id, private.months_to_days(r.months), p_amount, p_receipt, r.plan, r.created_by, 'mpesa_stk');
    return 'paid';
  end if;
  update private.mpesa_requests set status = 'failed', result_code = p_result_code, result_desc = p_desc, receipt = p_receipt, updated_at = now()
   where checkout_request_id = p_checkout;
  return 'failed';
end $$;

create function public.svc_sms_prepare(p_user uuid, p_shop uuid, p_customer uuid)
returns table (log_id uuid, phone text, message text)
language plpgsql security definer set search_path = public as $$
declare c record; v_ph text; v_msg text; v_id uuid; v_shop shops%rowtype; v_pay text := '';
begin
  if not exists (select 1 from shop_members m where m.shop_id = p_shop and m.user_id = p_user) then raise exception 'Not allowed'; end if;
  if not private.shop_active(p_shop) then raise exception 'Subscription ended'; end if;
  if private.shop_plan(p_shop) <> 'premium' then raise exception 'SMS reminders are part of the Premium plan'; end if;
  if (select count(*) from private.sms_log l where l.shop_id = private.billing_shop(p_shop) and l.created_at > date_trunc('month', now())) >= 300 then
    raise exception 'Monthly SMS limit (300) reached';
  end if;
  select cb.name, cb.phone, cb.balance into c from customer_balances cb where cb.customer_id = p_customer and cb.shop_id = p_shop;
  if not found then raise exception 'Customer not found'; end if;
  if coalesce(c.balance, 0) <= 0 then raise exception 'This customer does not owe anything'; end if;
  if exists (select 1 from private.sms_log l where l.customer_id = p_customer and l.created_at > now() - interval '24 hours') then
    raise exception 'A reminder was already sent to this customer in the last 24 hours';
  end if;
  v_ph := regexp_replace(coalesce(c.phone, ''), '\D', '', 'g');
  if v_ph ~ '^0[17]\d{8}$' then v_ph := '254' || substr(v_ph, 2); end if;
  if v_ph !~ '^254[17]\d{8}$' then raise exception 'Customer phone number is not a valid Kenyan mobile number'; end if;
  select * into v_shop from shops s where s.id = p_shop;
  if v_shop.pay_number is not null then
    v_pay := case v_shop.pay_type when 'till' then ' Lipa: Till ' || v_shop.pay_number
                                  when 'paybill' then ' Lipa: Paybill ' || v_shop.pay_number || coalesce(' Acc ' || v_shop.pay_account, '')
                                  else ' Tuma: ' || v_shop.pay_number end || '.';
  end if;
  v_msg := left(format('Habari %s, salio lako %s ni KES %s.%s Asante!', c.name, v_shop.name, to_char(c.balance, 'FM999,999,990'), v_pay), 300);
  insert into private.sms_log as l (shop_id, customer_id, phone, message, sent_by)
  values (private.billing_shop(p_shop), p_customer, '+' || v_ph, v_msg, p_user) returning l.id into v_id;
  return query select v_id, '+' || v_ph, v_msg;
end $$;

create function public.svc_sms_result(p_id uuid, p_status text, p_response text) returns void
language sql security definer set search_path = public as $$
  update private.sms_log set status = p_status, provider_response = left(p_response, 2000) where id = p_id;
$$;

-- ============================ ROW LEVEL SECURITY (policies) ==========================
do $$ declare t text; begin
  foreach t in array array['shops','shop_members','products','customers','sales','sale_items','debt_payments','stock_movements',
                           'expenses','staff_invites','cash_counts','client_errors','suppliers','purchases','supplier_payments'] loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
  foreach t in array array['admins','subscription_payments','agents','referral_rewards','settings','mpesa_requests','sms_log','agent_payouts'] loop
    execute format('alter table private.%I enable row level security', t);
  end loop;
end $$;

create policy "members read shop" on public.shops for select using (private.is_shop_member(id));
create policy "owners update shop" on public.shops for update using (private.is_shop_owner(id)) with check (private.is_shop_owner(id));
create policy "see own memberships" on public.shop_members for select using (user_id = (select auth.uid()));

create policy "products read" on public.products for select using (private.is_shop_member(shop_id));
create policy "products owner add" on public.products for insert with check (private.is_shop_owner(shop_id));
create policy "products owner edit" on public.products for update using (private.is_shop_owner(shop_id)) with check (private.is_shop_owner(shop_id));
create policy "products owner delete" on public.products for delete using (private.is_shop_owner(shop_id));

create policy "customers read" on public.customers for select using (private.is_shop_member(shop_id));
create policy "customers add" on public.customers for insert with check (private.is_shop_member(shop_id));
create policy "customers edit" on public.customers for update using (private.is_shop_member(shop_id)) with check (private.is_shop_member(shop_id));

create policy "sales read" on public.sales for select using (private.is_shop_member(shop_id));
create policy "sales add" on public.sales for insert with check (private.is_shop_member(shop_id));
create policy "sale_items read" on public.sale_items for select using (private.is_shop_member(shop_id));
create policy "sale_items add" on public.sale_items for insert with check (private.is_shop_member(shop_id));
create policy "debt_payments read" on public.debt_payments for select using (private.is_shop_member(shop_id));
create policy "debt_payments add" on public.debt_payments for insert with check (private.is_shop_member(shop_id));
create policy "stock_movements read" on public.stock_movements for select using (private.is_shop_member(shop_id));
create policy "stock_movements add" on public.stock_movements for insert with check (private.is_shop_member(shop_id));

create policy "expenses read" on public.expenses for select using (private.is_shop_member(shop_id));
create policy "expenses add" on public.expenses for insert with check (private.is_shop_member(shop_id) and private.staff_can(shop_id, 'expenses'));
create policy "expenses owner edit" on public.expenses for update using (private.is_shop_owner(shop_id)) with check (private.is_shop_owner(shop_id));
create policy "expenses owner delete" on public.expenses for delete using (private.is_shop_owner(shop_id));

create policy "owner manages invites" on public.staff_invites for all using (private.is_shop_owner(shop_id)) with check (private.is_shop_owner(shop_id));

create policy "cash counts read" on public.cash_counts for select using (private.is_shop_member(shop_id));
create policy "cash counts add" on public.cash_counts for insert with check (private.is_shop_member(shop_id) and counted_by = (select auth.uid()));

create policy "report own errors" on public.client_errors for insert to authenticated with check (user_id = (select auth.uid()));

do $$ declare t text; begin
  foreach t in array array['suppliers','purchases','supplier_payments'] loop
    execute format('create policy "owner reads" on public.%I for select using (private.is_shop_owner(shop_id))', t);
    execute format('create policy "owner adds" on public.%I for insert with check (private.is_shop_owner(shop_id))', t);
    execute format('create policy "owner edits" on public.%I for update using (private.is_shop_owner(shop_id)) with check (private.is_shop_owner(shop_id))', t);
  end loop;
  -- Expired shops are read-only: writes need an active subscription (restrictive, combined with the rules above)
  foreach t in array array['products','customers','sales','sale_items','debt_payments','stock_movements','expenses','staff_invites',
                           'suppliers','purchases','supplier_payments'] loop
    execute format('create policy "active subscription insert" on public.%I as restrictive for insert with check (private.shop_active(shop_id))', t);
    execute format('create policy "active subscription update" on public.%I as restrictive for update using (private.shop_active(shop_id)) with check (private.shop_active(shop_id))', t);
  end loop;
  foreach t in array array['products','expenses','staff_invites'] loop
    execute format('create policy "active subscription delete" on public.%I as restrictive for delete using (private.shop_active(shop_id))', t);
  end loop;
  execute 'create policy "active subscription insert" on public.cash_counts as restrictive for insert with check (private.shop_active(shop_id))';
end $$;

-- =================================== PERMISSIONS =====================================
-- Tables: signed-in users get only what the app needs; anonymous visitors get nothing.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;
grant select on public.shops to authenticated;
grant update (name, phone, kra_pin, pay_type, pay_number, pay_account, receipt_footer, ui_mode) on public.shops to authenticated;
grant select on public.shop_members to authenticated;
grant select, insert, update, delete on public.products to authenticated;
grant select, insert, update on public.customers to authenticated;
grant select, insert on public.sales, public.sale_items, public.debt_payments, public.stock_movements, public.cash_counts to authenticated;
grant select, insert, update, delete on public.expenses, public.staff_invites to authenticated;
grant insert on public.client_errors to authenticated;
grant select, insert, update on public.suppliers, public.purchases, public.supplier_payments to authenticated;
grant select on public.customer_balances, public.daily_summary, public.low_stock, public.supplier_balances to authenticated;

-- Functions: nothing callable by default; then exactly what each caller needs.
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all functions in schema private from public, anon, authenticated;
-- Helpers used inside security rules run as the caller, so signed-in users need them
grant execute on function private.is_shop_member(uuid), private.is_shop_owner(uuid), private.is_admin(),
  private.billing_shop(uuid), private.shop_active(uuid), private.shop_plan(uuid), private.staff_can(uuid, text),
  private.protect_customer(), private.check_sale_perms(), private.protect_shop_billing() to authenticated;
grant execute on function
  public.claim_invites(), public.create_shop(text,text,text,text,uuid), public.remove_staff(uuid), public.void_sale(uuid),
  public.restock_product(uuid,numeric,numeric,numeric,date,uuid,numeric,text), public.apply_stocktake(uuid,jsonb),
  public.shop_report(uuid,date,date), public.shop_billing(uuid), public.my_permissions(uuid), public.my_referrals(uuid),
  public.shop_team(uuid), public.my_subscription_payments(uuid), public.request_shop_deletion(uuid,boolean),
  public.am_i_admin(), public.app_settings(), public.my_mpesa_status(text),
  public.admin_list_shops(), public.admin_extend_shop(uuid,int,numeric,text,text), public.admin_gift_days(uuid,int,text),
  public.admin_reverse_payment(uuid,text), public.admin_list_payments(text,int), public.admin_revenue(),
  public.admin_set_shop_type(uuid,text), public.admin_delete_shop(uuid), public.admin_list_agents(),
  public.admin_save_agent(text,text,text,numeric,boolean), public.admin_pay_agent(text,numeric,text,text),
  public.admin_agent_payouts(text), public.admin_set_setting(text,jsonb), public.admin_growth(),
  public.admin_errors(int), public.admin_clear_errors()
  to authenticated;
grant execute on function public.svc_mpesa_prepare(uuid,uuid,text,int), public.svc_mpesa_record(text,text,uuid,text,int,numeric,text,uuid),
  public.svc_mpesa_complete(text,int,text,text,numeric), public.svc_sms_prepare(uuid,uuid,uuid), public.svc_sms_result(uuid,text,text)
  to service_role;

-- Future tables and functions start closed, too.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
