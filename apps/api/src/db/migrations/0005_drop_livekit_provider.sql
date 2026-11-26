-- LiveKit is no longer a supported media provider. Normalize any historical
-- rows before tightening the constraint.
update calls set provider = 'sfu' where provider = 'livekit';

alter table calls drop constraint if exists calls_provider_check;
alter table calls add constraint calls_provider_check check (provider in ('sfu','mesh'));
