-- Every call mutation gets a monotonically increasing version. Clients use it
-- to discard a late `call.state` frame that was produced before a newer
-- join/leave/rejoin. Without this, ending and immediately starting another call
-- could let the old "ended" frame close the room that had just been rejoined.
alter table calls
  add column if not exists version bigint not null default 0;

create or replace function veil_bump_call_version()
returns trigger
language plpgsql
as $$
begin
  if tg_table_name = 'calls' then
    new.version := old.version + 1;
    return new;
  end if;
  -- Participant rows carry the same ordering as the room they belong to.
  -- The nested UPDATE fires the calls trigger above, so call.version is
  -- advanced exactly once per participant mutation.
  update calls
     set version = version
   where id = coalesce(new.call_id, old.call_id);
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists calls_bump_version on calls;
create trigger calls_bump_version
before update on calls
for each row execute function veil_bump_call_version();

drop trigger if exists call_participants_bump_version on call_participants;
create trigger call_participants_bump_version
after insert or update or delete on call_participants
for each row execute function veil_bump_call_version();
