create table public.products (
  kind text not null, service_id text not null, pid text not null,
  service_name text not null, name text not null,
  price integer not null check (price > 0), active boolean not null default true,
  primary key (kind, service_id, pid)
);
create table public.orders (
  id text primary key, kind text not null, service_id text not null, service_name text not null,
  product_id text not null, product_name text not null, targets jsonb not null,
  subtotal integer not null, fee integer not null, total integer not null,
  status text not null default 'Menunggu Pembayaran'
    check (status in ('Menunggu Pembayaran','Diproses','Berhasil','Gagal','Dibatalkan')),
  created_at timestamptz not null default now(), expires_at timestamptz not null default now() + interval '24 hours',
  paid_at timestamptz, done_at timestamptz, note text
);
create index orders_created_idx on public.orders (created_at desc);
create table public.admins (user_id uuid primary key references auth.users(id) on delete cascade);

alter table public.products enable row level security;
alter table public.orders enable row level security;
alter table public.admins enable row level security;
revoke all on public.products, public.orders, public.admins from anon, authenticated;

create function public.is_admin() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.admins where user_id = auth.uid()) $$;
create policy admin_read on public.orders for select to authenticated using (public.is_admin());
create policy admin_update on public.orders for update to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.orders to authenticated;
grant update (status, note, done_at) on public.orders to authenticated;

create function public.order_json(o public.orders) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id',o.id,'kind',o.kind,'serviceId',o.service_id,'serviceName',o.service_name,
    'productId',o.product_id,'productName',o.product_name,'targets',o.targets,'subtotal',o.subtotal,'fee',o.fee,'total',o.total,
    'methodId','qris','methodName','QRIS','status',o.status,'note',o.note,
    'createdAt',(extract(epoch from o.created_at)*1000)::bigint,'expiresAt',(extract(epoch from o.expires_at)*1000)::bigint,
    'paidAt',(extract(epoch from o.paid_at)*1000)::bigint,'processingAt',(extract(epoch from o.paid_at)*1000)::bigint,
    'doneAt',(extract(epoch from o.done_at)*1000)::bigint) $$;

-- price and fee are always computed here; nothing money-related is accepted from the browser
create function public.create_order(p_kind text, p_service text, p_product text, p_targets jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pr public.products; o public.orders; v_fee integer;
begin
  select * into pr from public.products where kind = p_kind and service_id = p_service and pid = p_product and active;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  if p_targets is null or jsonb_typeof(p_targets) <> 'array' or jsonb_array_length(p_targets) not between 1 and 4
     or length(p_targets::text) > 800
     or exists (select 1 from jsonb_array_elements(p_targets) t where coalesce(trim(t->>'label'),'') = '' or coalesce(trim(t->>'value'),'') = '')
  then raise exception 'Data tujuan tidak valid.'; end if;
  -- shortcut: global flood cap, switch to per-IP limiting if real traffic ever reaches it
  if (select count(*) from public.orders where status = 'Menunggu Pembayaran' and created_at > now() - interval '1 hour') >= 200
  then raise exception 'Sedang terlalu ramai, coba lagi nanti.'; end if;
  v_fee := ceil(pr.price * 7 / 1000.0);
  insert into public.orders (id, kind, service_id, service_name, product_id, product_name, targets, subtotal, fee, total)
  values ('MCD' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),
          pr.kind, pr.service_id, pr.service_name, pr.pid, pr.name, p_targets, pr.price, v_fee, pr.price + v_fee)
  returning * into o;
  return public.order_json(o);
end $$;

create function public.get_order(p_id text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.orders;
begin
  update public.orders set status = 'Dibatalkan', done_at = expires_at, note = 'Melewati batas waktu pembayaran.'
   where id = upper(p_id) and status = 'Menunggu Pembayaran' and expires_at <= now();
  select * into o from public.orders where id = upper(p_id);
  if not found then return null; end if;
  return public.order_json(o);
end $$;

-- the customer only reports "paid"; success is set by an admin after checking the money arrived
create function public.pay_order(p_id text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.orders;
begin
  update public.orders set status = 'Diproses', paid_at = now()
   where id = upper(p_id) and status = 'Menunggu Pembayaran' and expires_at > now() returning * into o;
  if not found then raise exception 'Pesanan ini tidak bisa dibayar lagi.'; end if;
  return public.order_json(o);
end $$;

create function public.cancel_order(p_id text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.orders;
begin
  update public.orders set status = 'Dibatalkan', done_at = now()
   where id = upper(p_id) and status = 'Menunggu Pembayaran' returning * into o;
  if not found then raise exception 'Pesanan ini tidak bisa dibatalkan.'; end if;
  return public.order_json(o);
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.create_order(text,text,text,jsonb), public.get_order(text), public.pay_order(text), public.cancel_order(text) to anon, authenticated;
grant execute on function public.is_admin() to authenticated;
