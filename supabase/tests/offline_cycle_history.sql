-- Synthetic fixtures are rolled back even when this runs inside a migration.
do $$
declare
  owner_id uuid := pg_catalog.gen_random_uuid();
  start_ms bigint := pg_catalog.floor(extract(epoch from pg_catalog.transaction_timestamp()) * 1000)::bigint - 30::bigint * 86400000;
  next_ms bigint := start_ms + 10::bigint * 86400000;
  third_ms bigint := start_ms + 20::bigint * 86400000;
  record_ms bigint := third_ms + 7200000;
  verification jsonb;
  record_payload jsonb;
  operation_status text;
  failure text;
begin
  begin
    insert into auth.users (id) values (owner_id);
    insert into public.sync_operations
      (user_id, operation_id, operation_type, base_revision, client_created_at, payload)
    values (owner_id, 'reg-start', 'start', 0, app_private.millis_at(start_ms),
      pg_catalog.jsonb_build_object(
        'version', 1, 'local_revision', 1, 'committed_at', start_ms,
        'command', pg_catalog.jsonb_build_object(
          'id', 'reg-start', 'createdAt', start_ms, 'type', 'start', 'species', 'sprout',
          'draft', pg_catalog.jsonb_build_object(
            'preferredName', 'Offline regression', 'waterGoalMl', '2500',
            'sunscreenReapplications', 3,
            'waterTimes', pg_catalog.jsonb_build_array('08:00', '12:00', '16:00'),
            'sunscreenTimes', pg_catalog.jsonb_build_array('08:00', '11:00', '14:00', '17:00'),
            'timeZone', 'America/Cancun', 'notifications', true, 'notificationCap', 8,
            'quietPeriods', '[]'::jsonb, 'tone', 'gentle',
            'reinforcedSound', false, 'foregroundFlash', false
          )
        )
      )
    );
    if not exists (select 1 from public.sync_operations where user_id = owner_id
      and operation_id = 'reg-start' and status = 'applied') then
      raise exception 'regression: legacy start failed';
    end if;

    verification := pg_catalog.jsonb_build_object(
      'version', 1, 'captureId', 'reg-photo', 'capturedAt', record_ms,
      'source', 'android', 'assessment', 'uncertain'
    );
    record_payload := pg_catalog.jsonb_build_object(
      'version', 1, 'local_revision', 2, 'committed_at', record_ms,
      'cycle_starts', pg_catalog.jsonb_build_array(start_ms, next_ms, third_ms),
      'before', null, 'event_revision', 1,
      'after', pg_catalog.jsonb_build_object(
        'id', 'reg-event', 'kind', 'water', 'amount', 250, 'at', record_ms,
        'verification', verification
      ),
      'command', pg_catalog.jsonb_build_object(
        'id', 'reg-record', 'createdAt', record_ms, 'type', 'record',
        'eventId', 'reg-event', 'kind', 'water', 'amount', 250,
        'dayStart', third_ms, 'verification', verification
      )
    );
    insert into public.sync_operations
      (user_id, operation_id, operation_type, base_revision, client_created_at, payload)
    values (owner_id, 'reg-record', 'record', 1, app_private.millis_at(record_ms), record_payload);
    select status, failure_code into operation_status, failure from public.sync_operations
    where user_id = owner_id and operation_id = 'reg-record';
    if operation_status is distinct from 'applied' then
      raise exception 'regression: offline record failed: % %', operation_status, failure;
    end if;
    if (select count(*) from public.weekly_cycles where user_id = owner_id) <> 3
      or not exists (select 1 from public.weekly_cycles where user_id = owner_id
        and cycle_index = 2 and started_at = app_private.millis_at(third_ms) and status = 'active')
      or not exists (select 1 from public.habit_events e join public.weekly_cycles c
        on e.cycle_id = c.id where e.user_id = owner_id and e.event_id = 'reg-event'
        and c.cycle_index = 2 and e.day_index = 0 and e.amount = 250) then
      raise exception 'regression: cycle or event projection incorrect';
    end if;

    record_payload := pg_catalog.jsonb_set(record_payload, '{cycle_starts,2}',
      pg_catalog.to_jsonb(third_ms + 1));
    record_payload := pg_catalog.jsonb_set(record_payload, '{command,id}', '"reg-conflict"'::jsonb);
    insert into public.sync_operations
      (user_id, operation_id, operation_type, base_revision, client_created_at, payload)
    values (owner_id, 'reg-conflict', 'record', 2, app_private.millis_at(record_ms), record_payload);
    if not exists (select 1 from public.sync_operations where user_id = owner_id
      and operation_id = 'reg-conflict' and status = 'conflict' and failure_code = 'stale-cycle')
      or (select server_revision from public.sync_checkpoints where user_id = owner_id) <> 2
      or (select count(*) from public.habit_events where user_id = owner_id) <> 1 then
      raise exception 'regression: divergent cycle was not safely rejected';
    end if;

    raise sqlstate 'HF001' using message = 'rollback regression fixtures';
  exception when sqlstate 'HF001' then
    null;
  end;
  if exists (select 1 from auth.users where id = owner_id) then
    raise exception 'regression: fixture rollback failed';
  end if;
end;
$$;
