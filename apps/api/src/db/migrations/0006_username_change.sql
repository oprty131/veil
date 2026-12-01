-- A handle can be changed once every seven days; display names stay editable.
alter table users add column if not exists username_changed_at timestamptz;
