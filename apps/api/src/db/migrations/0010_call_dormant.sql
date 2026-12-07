-- A room whose last participant disconnected stays available for a short
-- grace period so a manual rejoin can reuse the same session. It is not
-- marked ended (and no Call Ended log is written) until this expires.
alter table calls
  add column if not exists dormant_until timestamptz;

create index if not exists calls_dormant_idx
  on calls (dormant_until) where dormant_until is not null;
