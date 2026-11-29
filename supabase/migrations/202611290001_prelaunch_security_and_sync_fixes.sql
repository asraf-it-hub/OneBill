-- Pre-launch security, RLS, and sync correctness hardening.
-- Additive migration preserving all earlier migration files.

-- 1. Restrict direct client table writes via RLS so all mutations flow through
--    the validated apply_sync_operation RPC (select-only for authenticated owners).
do $$
declare
  tbl text;
begin
  foreach tbl in array array[
    'businesses',
    'customers',
    'invoices',
    'invoice_items',
    'payments',
    'income_entries',
    'expenses'
  ] loop
    if to_regclass('public.' || tbl) is not null then
      execute format('drop policy if exists "Owners manage their %s" on public.%I', tbl, tbl);
      execute format('drop policy if exists "Owners manage their income" on public.%I', tbl);
      execute format('drop policy if exists "Owners manage their invoice items" on public.%I', tbl);
      execute format('drop policy if exists "Owners read their %s" on public.%I', tbl, tbl);
      execute format(
        'create policy "Owners read their %s" on public.%I for select to authenticated using (owner_id = auth.uid())',
        tbl, tbl
      );
    end if;
  end loop;
end $$;

do $$
begin
  if to_regclass('public.paper_receipts') is not null then
    drop policy if exists "Owners manage their paper receipts" on public.paper_receipts;
    drop policy if exists "Owners read their paper receipts" on public.paper_receipts;
    create policy "Owners read their paper receipts"
      on public.paper_receipts for select to authenticated
      using (
        exists (
          select 1 from public.businesses b
          where b.id = paper_receipts.business_id and b.owner_id = auth.uid()
        )
      );
  end if;
end $$;

-- 2. Wrap apply_sync_operation (phase 2) to fix:
--    a) Cross-tenant invoiceId tampering on PaymentReversed
--    b) Missing invoices.paid_paise update on PaymentRecorded
--    c) Clearing invoices.paper_receipt_image when explicitly set to null
--    d) Rejecting InvoiceVoided when paid_paise > 0
--    e) Stale updated_at guard on BusinessProfileUpdated
--    f) PaperReceiptCreated path format (<owner>/<business>/<id>.jpg) &
--       PaperReceiptDeleted without requiring customerId in payload
do $$
begin
  if to_regprocedure('public.apply_sync_operation(uuid,uuid,jsonb)') is not null
     and to_regprocedure('public.apply_sync_operation_phase2(uuid,uuid,jsonb)') is null then
    execute format(
      'alter function %s rename to apply_sync_operation_phase2',
      to_regprocedure('public.apply_sync_operation(uuid,uuid,jsonb)')
    );
  end if;
end $$;

create or replace function public.apply_sync_operation(
  p_owner_id uuid,
  p_device_id uuid,
  p_operation jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_operation_id uuid := nullif(p_operation->>'operationId', '')::uuid;
  v_entity_id uuid := nullif(p_operation->>'entityId', '')::uuid;
  v_business_id uuid := nullif(p_operation->>'businessId', '')::uuid;
  v_operation_type text := coalesce(p_operation->>'operationType', '');
  v_payload jsonb := p_operation->'payload';
  v_customer_id uuid;
  v_invoice_id uuid;
  v_payment_invoice_id uuid;
  v_storage_path text;
  v_existing_owner uuid;
  v_existing_updated_at timestamptz;
  v_updated_at timestamptz;
  v_paid_paise bigint;
  v_result jsonb;
begin
  if auth.role() = 'anon' then
    raise exception 'Authentication is required';
  end if;
  if p_owner_id is null or p_device_id is null or v_operation_id is null
     or v_entity_id is null or v_payload is null then
    raise exception 'Invalid sync operation envelope';
  end if;
  if auth.role() = 'authenticated' and p_owner_id <> auth.uid() then
    raise exception 'p_owner_id does not match authenticated user';
  end if;

  -- Handle PaperReceiptCreated and PaperReceiptDeleted directly here
  if v_operation_type in ('PaperReceiptCreated', 'PaperReceiptDeleted') then
    select so.owner_id into v_existing_owner
    from public.sync_operations so
    where so.operation_id = v_operation_id
    for update;
    if found then
      if v_existing_owner <> p_owner_id then
        raise exception 'Operation belongs to another account';
      end if;
      return jsonb_build_object('acknowledged', true, 'operationId', v_operation_id, 'idempotent', true);
    end if;

    if v_business_id is null or not exists (
      select 1 from public.businesses b
      where b.id = v_business_id and b.owner_id = p_owner_id
    ) then
      raise exception 'Receipt business does not belong to the authenticated account';
    end if;

    if exists (select 1 from public.paper_receipts r where r.id = v_entity_id)
       and not exists (
         select 1 from public.paper_receipts r
         where r.id = v_entity_id and r.business_id = v_business_id
       ) then
      raise exception 'Receipt belongs to another business';
    end if;

    if v_operation_type = 'PaperReceiptCreated' then
      v_customer_id := nullif(v_payload->>'customerId', '')::uuid;
      v_storage_path := coalesce(v_payload->>'storagePath', v_payload->>'imageUrl');
      if v_customer_id is null or not exists (
        select 1 from public.customers c
        where c.id = v_customer_id and c.business_id = v_business_id and c.owner_id = p_owner_id
      ) then
        raise exception 'Receipt customer does not belong to this business';
      end if;
      if v_storage_path is null or v_storage_path = '' then
        raise exception 'Receipt image was not uploaded';
      end if;
      if v_storage_path !~ ('^' || p_owner_id::text || '/' || v_business_id::text || '/' || v_entity_id::text || '(/|\.)') then
        raise exception 'Receipt storage path is not account-scoped';
      end if;

      insert into public.paper_receipts (
        id, business_id, customer_id, receipt_date, image_url, notes,
        created_at, updated_at, deleted_at
      ) values (
        v_entity_id, v_business_id, v_customer_id,
        coalesce((v_payload->>'receiptDate')::timestamptz, now()),
        v_storage_path, v_payload->>'notes',
        coalesce((v_payload->>'createdAt')::timestamptz, now()),
        coalesce((v_payload->>'updatedAt')::timestamptz, now()),
        null
      )
      on conflict (id) do update set
        business_id = excluded.business_id,
        customer_id = excluded.customer_id,
        receipt_date = excluded.receipt_date,
        image_url = excluded.image_url,
        notes = excluded.notes,
        updated_at = excluded.updated_at,
        deleted_at = null;
    else
      update public.paper_receipts
      set deleted_at = coalesce((v_payload->>'deletedAt')::timestamptz, now()),
          updated_at = now()
      where id = v_entity_id and business_id = v_business_id;
    end if;

    insert into public.sync_operations (
      operation_id, owner_id, business_id, entity_type, entity_id,
      operation_type, payload, device_id, occurred_at
    ) values (
      v_operation_id, p_owner_id, v_business_id, 'PaperReceipt', v_entity_id,
      v_operation_type, v_payload, p_device_id,
      coalesce((p_operation->>'occurredAt')::timestamptz, now())
    );
    return jsonb_build_object('acknowledged', true, 'operationId', v_operation_id);
  end if;

  -- Pre-checks before delegating to phase 2
  if v_operation_type = 'PaymentReversed' then
    select p.invoice_id into v_payment_invoice_id
    from public.payments p
    where p.id = v_entity_id and p.owner_id = p_owner_id and p.business_id = v_business_id;
    if not found then
      raise exception 'Payment does not belong to this business';
    end if;
    v_invoice_id := nullif(v_payload->>'invoiceId', '')::uuid;
    if v_invoice_id is not null and v_invoice_id <> v_payment_invoice_id then
      raise exception 'Payment invoiceId does not match payment record';
    end if;
    p_operation := jsonb_set(p_operation, '{payload,invoiceId}', to_jsonb(v_payment_invoice_id::text));
  elsif v_operation_type = 'InvoiceVoided' then
    select i.paid_paise into v_paid_paise
    from public.invoices i
    where i.id = v_entity_id and i.owner_id = p_owner_id and i.business_id = v_business_id;
    if found and coalesce(v_paid_paise, 0) > 0 then
      raise exception 'An invoice with payments cannot be voided';
    end if;
  elsif v_operation_type in ('BusinessUpdated', 'BusinessProfileUpdated') then
    v_updated_at := nullif(v_payload->>'updatedAt', '')::timestamptz;
    select b.updated_at into v_existing_updated_at
    from public.businesses b
    where b.id = v_entity_id and b.owner_id = p_owner_id;
    if v_existing_updated_at is not null and v_updated_at is not null and v_updated_at < v_existing_updated_at then
      raise exception 'Stale business profile update';
    end if;
  end if;

  v_result := public.apply_sync_operation_phase2(p_owner_id, p_device_id, p_operation);

  if coalesce((v_result->>'acknowledged')::boolean, false) then
    if v_operation_type = 'PaymentRecorded' then
      v_invoice_id := nullif(v_payload->>'invoiceId', '')::uuid;
      if v_invoice_id is not null then
        select coalesce(sum(p.amount_paise), 0) into v_paid_paise
        from public.payments p
        where p.invoice_id = v_invoice_id
          and p.owner_id = p_owner_id
          and p.business_id = v_business_id
          and p.deleted_at is null;
        update public.invoices
        set paid_paise = v_paid_paise, updated_at = now()
        where id = v_invoice_id and owner_id = p_owner_id and business_id = v_business_id;
      end if;
    elsif v_operation_type = 'InvoiceUpdated' then
      if (v_payload->'invoice') ? 'paperReceiptImage'
         and nullif(v_payload->'invoice'->>'paperReceiptImage', '') is null then
        update public.invoices
        set paper_receipt_image = null
        where id = v_entity_id and owner_id = p_owner_id and business_id = v_business_id;
      end if;
    end if;
  end if;

  return v_result;
exception when others then
  return jsonb_build_object(
    'acknowledged', false,
    'operationId', v_operation_id,
    'reason', SQLERRM
  );
end;
$$;

do $$
begin
  if to_regprocedure('public.apply_sync_operation_phase2(uuid,uuid,jsonb)') is not null then
    revoke execute on function public.apply_sync_operation_phase2(uuid, uuid, jsonb) from public, anon, authenticated;
  end if;
end $$;
grant execute on function public.apply_sync_operation(uuid, uuid, jsonb) to authenticated;
grant execute on function public.apply_sync_operation(uuid, uuid, jsonb) to service_role;

-- 3. Ensure delete_user_account cleans up purchase_bills, app_notifications, and invoice_sequences
create or replace function public.delete_user_account()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid;
  v_deleted_businesses int := 0;
  v_deleted_invoices int := 0;
  v_deleted_customers int := 0;
  v_deleted_payments int := 0;
  v_deleted_expenses int := 0;
  v_deleted_income int := 0;
  v_deleted_receipts int := 0;
  v_deleted_sync_ops int := 0;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Authentication required. No authenticated user found.'
      using errcode = '40100';
  end if;

  if to_regclass('public.inventory_movements') is not null then
    execute 'delete from public.inventory_movements where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.supplier_payments') is not null then
    execute 'delete from public.supplier_payments where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.purchase_bills') is not null then
    execute 'delete from public.purchase_bills where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.suppliers') is not null then
    execute 'delete from public.suppliers where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.inventory_products') is not null then
    execute 'delete from public.inventory_products where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.payments') is not null then
    execute 'delete from public.payments where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_payments = row_count;
  end if;
  if to_regclass('public.invoice_items') is not null then
    execute 'delete from public.invoice_items where invoice_id in (select i.id from public.invoices i join public.businesses b on b.id = i.business_id where b.owner_id = $1) or owner_id = $1' using v_user_id;
  end if;
  if to_regclass('public.invoices') is not null then
    execute 'delete from public.invoices where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_invoices = row_count;
  end if;
  if to_regclass('public.paper_receipts') is not null then
    execute 'delete from public.paper_receipts where business_id in (select id from public.businesses where owner_id = $1)' using v_user_id;
    get diagnostics v_deleted_receipts = row_count;
  end if;
  if to_regclass('public.expenses') is not null then
    execute 'delete from public.expenses where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_expenses = row_count;
  end if;
  if to_regclass('public.income_entries') is not null then
    execute 'delete from public.income_entries where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_income = row_count;
  end if;
  if to_regclass('public.customers') is not null then
    execute 'delete from public.customers where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_customers = row_count;
  end if;
  if to_regclass('public.sync_operations') is not null then
    execute 'delete from public.sync_operations where business_id in (select id from public.businesses where owner_id = $1) or owner_id = $1' using v_user_id;
    get diagnostics v_deleted_sync_ops = row_count;
  end if;
  if to_regclass('public.app_notifications') is not null then
    execute 'delete from public.app_notifications where business_id in (select id from public.businesses where owner_id = $1)' using v_user_id;
  end if;
  if to_regclass('public.invoice_sequences') is not null then
    execute 'delete from public.invoice_sequences where business_id in (select id from public.businesses where owner_id = $1)' using v_user_id;
  end if;
  if to_regclass('public.businesses') is not null then
    execute 'delete from public.businesses where owner_id = $1' using v_user_id;
    get diagnostics v_deleted_businesses = row_count;
  end if;

  delete from auth.users where id = v_user_id;

  return jsonb_build_object(
    'success', true,
    'user_id', v_user_id,
    'businesses_deleted', v_deleted_businesses,
    'invoices_deleted', v_deleted_invoices,
    'customers_deleted', v_deleted_customers,
    'payments_deleted', v_deleted_payments,
    'expenses_deleted', v_deleted_expenses,
    'income_deleted', v_deleted_income,
    'paper_receipts_deleted', v_deleted_receipts,
    'sync_operations_deleted', v_deleted_sync_ops
  );
end;
$$;

revoke execute on function public.delete_user_account() from public, anon, authenticated;
grant execute on function public.delete_user_account() to service_role;
notify pgrst, 'reload schema';
