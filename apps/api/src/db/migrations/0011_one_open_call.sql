-- A conversation can only have one ringing/active room. Sequential client
-- logic already reused open rooms, but two simultaneous "Call" presses (or a
-- reconnect racing a fresh call) could both pass the SELECT and insert a
-- second room. Collapse historical duplicates once, then enforce the rule in
-- PostgreSQL so every API process sees the same invariant.
with ranked as (
  select id,
         row_number() over (
           partition by conversation_id
           order by created_at desc, id desc
         ) as rn
  from calls
  where status in ('ringing', 'active')
)
update calls c
   set status = 'ended', ended_at = now()
  from ranked
 where c.id = ranked.id and ranked.rn > 1;

create unique index if not exists calls_one_open_per_conversation
  on calls (conversation_id)
  where status in ('ringing', 'active');
