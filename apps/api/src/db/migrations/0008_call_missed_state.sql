alter table call_participants
  drop constraint if exists call_participants_state_check;

alter table call_participants
  add constraint call_participants_state_check
  check (state in ('invited','joined','left','declined','missed'));
