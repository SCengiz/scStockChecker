-- Notifications go through APNs only (device_tokens); the ntfy topic is gone.
alter table public.profiles drop column if exists ntfy_topic;
