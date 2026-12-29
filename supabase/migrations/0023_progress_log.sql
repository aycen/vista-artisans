-- Progress log: each job has a timeline of updates. An update is a note and/or photos, stamped with who posted it and when.
-- Photos posted before this (no update) still show in the log on their own.
create table job_log_entries (
  id bigint generated always as identity primary key,
  org_id uuid not null,
  job_id bigint not null,
  note text not null default '' check (length(note) <= 4000),
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (job_id, org_id) references jobs(id, org_id) on delete cascade
);
create index job_log_entries_job_idx on job_log_entries(job_id, created_at desc);
alter table job_log_entries enable row level security;
create policy org_rows on job_log_entries for all to authenticated using (is_admin(org_id)) with check (is_admin(org_id));
-- Crew on the job see its log and post to it; they can change or delete only their own updates.
create policy crew_read on job_log_entries for select to authenticated using (is_member(org_id) and on_job(job_id));
create policy crew_add on job_log_entries for insert to authenticated
  with check (is_member(org_id) and on_job(job_id) and created_by = auth.uid());
create policy crew_edit_own on job_log_entries for update to authenticated
  using (is_member(org_id) and created_by = auth.uid()) with check (is_member(org_id) and created_by = auth.uid());
create policy crew_delete_own on job_log_entries for delete to authenticated using (is_member(org_id) and created_by = auth.uid());
grant select, delete on job_log_entries to authenticated;
grant insert (org_id, job_id, note) on job_log_entries to authenticated;
grant update (note, updated_at) on job_log_entries to authenticated;
revoke all on job_log_entries from anon;

-- A photo can belong to an update (deleting the update deletes its photos).
alter table job_photos add column entry_id bigint references job_log_entries(id) on delete cascade;
create index job_photos_entry_idx on job_photos(entry_id);
