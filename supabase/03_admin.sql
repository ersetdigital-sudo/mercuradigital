grant select on public.products to anon, authenticated;
grant update (price, active) on public.products to authenticated;
create policy products_read on public.products for select to anon, authenticated using (true);
create policy products_admin_update on public.products for update to authenticated using (public.is_admin()) with check (public.is_admin());

create table public.settings (key text primary key check (key in ('qris_url','whatsapp','email')), value text not null default '' check (length(value) <= 500));
alter table public.settings enable row level security;
revoke all on public.settings from anon, authenticated;
grant select on public.settings to anon, authenticated;
grant insert, update on public.settings to authenticated;
create policy settings_read on public.settings for select to anon, authenticated using (true);
create policy settings_admin_insert on public.settings for insert to authenticated with check (public.is_admin());
create policy settings_admin_update on public.settings for update to authenticated using (public.is_admin()) with check (public.is_admin());

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('brand', 'brand', true, 2097152, array['image/png','image/jpeg','image/webp']);
create policy brand_admin_insert on storage.objects for insert to authenticated with check (bucket_id = 'brand' and public.is_admin());
