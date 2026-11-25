-- Native desktop clients identify themselves as macos/windows too.
alter table devices drop constraint if exists devices_platform_check;
alter table devices
  add constraint devices_platform_check
  check (platform in ('ios','android','macos','windows','web','unknown'));
