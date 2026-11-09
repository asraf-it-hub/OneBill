-- Permanent, owner-scoped business deletion used by the Danger Zone action.
create or replace function public.delete_business_permanently(p_business_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'Authentication required.' using errcode = '40100';
  end if;
  if not exists (
    select 1 from public.businesses
    where id = p_business_id and owner_id = v_owner
  ) then
    raise exception 'Business not found or not owned by the current user.';
  end if;

  -- Delete children explicitly because several tables intentionally use
  -- restrictive foreign keys. Optional tables are guarded for older installs.
  if to_regclass('public.inventory_movements') is not null then
    execute 'delete from public.inventory_movements where business_id = $1' using p_business_id;
  end if;
  if to_regclass('public.supplier_payments') is not null then
    execute 'delete from public.supplier_payments where business_id = $1' using p_business_id;
  end if;
  if to_regclass('public.purchase_bills') is not null then
    execute 'delete from public.purchase_bills where business_id = $1' using p_business_id;
  end if;
  delete from public.invoice_items where invoice_id in (select id from public.invoices where business_id = p_business_id);
  delete from public.payments where business_id = p_business_id;
  delete from public.invoices where business_id = p_business_id;
  delete from public.paper_receipts where business_id = p_business_id;
  delete from public.customers where business_id = p_business_id;
  delete from public.income_entries where business_id = p_business_id;
  delete from public.expenses where business_id = p_business_id;
  delete from public.sync_operations where business_id = p_business_id;
  if to_regclass('public.app_notifications') is not null then
    execute 'delete from public.app_notifications where business_id = $1' using p_business_id;
  end if;
  if to_regclass('public.invoice_sequences') is not null then
    execute 'delete from public.invoice_sequences where business_id = $1' using p_business_id;
  end if;
  if to_regclass('public.suppliers') is not null then
    execute 'delete from public.suppliers where business_id = $1' using p_business_id;
  end if;
  if to_regclass('public.inventory_products') is not null then
    execute 'delete from public.inventory_products where business_id = $1' using p_business_id;
  end if;

  delete from public.businesses where id = p_business_id and owner_id = v_owner;
  return jsonb_build_object('success', true, 'business_id', p_business_id);
end;
$$;

revoke execute on function public.delete_business_permanently(uuid) from public, anon;
grant execute on function public.delete_business_permanently(uuid) to authenticated, service_role;
notify pgrst, 'reload schema';
