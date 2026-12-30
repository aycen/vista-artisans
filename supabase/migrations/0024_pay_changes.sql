-- Pay change history: every time someone's pay on a job is changed (or they're taken off it), the old and new amounts,
-- who changed it, when, and an optional reason are recorded. Written by triggers, so every way of changing pay is covered.
create table pay_changes (
  id bigint generated always as identity primary key,
  org_id uuid not null,
  job_id bigint not null,
  user_id uuid references auth.users(id) on delete set null,   -- crew with an account
  sub_id bigint references subcontractors(id) on delete set null, -- or a subcontractor without one
  old_cents bigint not null,
  new_cents bigint,                                             -- null = taken off the job
  reason text not null default '' check (length(reason) <= 500),
  changed_by uuid references auth.users(id) on delete set null default auth.uid(),
  changed_at timestamptz not null default now(),
  foreign key (job_id, org_id) references jobs(id, org_id) on delete cascade
);
create index pay_changes_job_idx on pay_changes(job_id, changed_at desc);
alter table pay_changes enable row level security;
create policy org_rows on pay_changes for select to authenticated using (is_admin(org_id));
grant select on pay_changes to authenticated;
revoke all on pay_changes from anon;

create function log_pay_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_reason text := left(coalesce(current_setting('keystone.pay_reason', true), ''), 500);
  v_user uuid := (to_jsonb(old)->>'user_id')::uuid; v_sub bigint := (to_jsonb(old)->>'sub_id')::bigint;
begin
  if tg_op = 'UPDATE' and new.payout_cents is distinct from old.payout_cents then
    insert into pay_changes (org_id, job_id, user_id, sub_id, old_cents, new_cents, reason)
    values (old.org_id, old.job_id, v_user, v_sub, old.payout_cents, new.payout_cents, v_reason);
  elsif tg_op = 'DELETE' and exists (select 1 from jobs where id = old.job_id) then  -- not when the whole job is deleted
    insert into pay_changes (org_id, job_id, user_id, sub_id, old_cents, new_cents, reason)
    values (old.org_id, old.job_id, v_user, v_sub, old.payout_cents, null, v_reason);
  end if;
  return null;
end $$;
create trigger log_pay_change after update or delete on job_assignments for each row execute function log_pay_change();
create trigger log_pay_change after update or delete on sub_assignments for each row execute function log_pay_change();
revoke execute on function log_pay_change() from public, anon, authenticated;

-- Clearer wording for a change order that reduces the contract.
create or replace function change_order_rules() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_contract bigint;
begin
  if tg_op = 'DELETE' then
    if old.status = 'approved' and exists (select 1 from jobs where id = old.job_id) then
      raise exception 'An approved change order is part of the contract and can''t be deleted.' using errcode = 'VA001';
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
