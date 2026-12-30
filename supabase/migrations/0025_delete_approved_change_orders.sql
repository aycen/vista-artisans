-- Approved change orders can be deleted; deleting one undoes it (its amount comes back out of the contract).
create or replace function change_order_rules() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_contract bigint;
begin
  if tg_op = 'DELETE' then
    -- Deleting an approved change order undoes it: its amount comes back out of the contract
    -- (skipped when the whole job is being deleted).
    if old.status = 'approved' then
      select contract_cents into v_contract from jobs where id = old.job_id and org_id = old.org_id for update;
      if found then
        if v_contract - old.amount_cents < 0 then
          raise exception 'Deleting this would reduce the contract below $0.' using errcode = 'VA001';
        end if;
        update jobs set contract_cents = contract_cents - old.amount_cents where id = old.job_id and org_id = old.org_id;
      end if;
    end if;
    return old;
  end if;
  if tg_op = 'UPDATE' then
    if old.status = 'approved' then
      raise exception 'This change order is approved and locked.' using errcode = 'VA001';
    end if;
  end if;
  if new.status = 'approved' then
    select contract_cents into v_contract from jobs where id = new.job_id and org_id = new.org_id for update;
    if v_contract + new.amount_cents < 0 then
      raise exception 'This would reduce the contract below $0.' using errcode = 'VA001';
    end if;
    new.approved_at := coalesce(new.approved_at, now());
    update jobs set contract_cents = contract_cents + new.amount_cents where id = new.job_id and org_id = new.org_id;
  else
    new.approved_at := null;
  end if;
  return new;
end $$;
revoke execute on function change_order_rules() from public, anon, authenticated;
