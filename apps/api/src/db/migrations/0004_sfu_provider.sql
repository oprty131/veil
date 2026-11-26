alter table calls drop constraint if exists calls_provider_check;
alter table calls add constraint calls_provider_check check (provider in ('livekit','sfu','mesh'));
