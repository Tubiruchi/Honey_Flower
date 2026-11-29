-- Preserve the local-first cycle start under the per-account checkpoint lock.
create or replace function app_private.align_local_cycles(
  owner_id uuid, cycle_starts jsonb, operation_at timestamptz, applied_revision bigint
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  cycle_count integer;
  canonical_count integer;
  item_index integer;
  candidate_ms bigint;
  candidate timestamptz;
  previous_start timestamptz;
  canonical_start timestamptz;
begin
  if pg_catalog.jsonb_typeof(cycle_starts) is distinct from 'array' then
    return false;
  end if;
  cycle_count := pg_catalog.jsonb_array_length(cycle_starts);
  if cycle_count not between 1 and 4096 then
    return false;
  end if;
  select pg_catalog.count(*)::integer into canonical_count
  from public.weekly_cycles where user_id = owner_id and deleted_at is null;
  if canonical_count = 0 or canonical_count > cycle_count then
    return false;
  end if;

  for item_index in 0..cycle_count - 1 loop
    candidate_ms := app_private.json_millis(cycle_starts -> item_index);
    if candidate_ms is null then
      return false;
    end if;
    candidate := app_private.millis_at(candidate_ms);
    if candidate > operation_at
      or (previous_start is not null and candidate < previous_start + interval '7 days') then
      return false;
    end if;
    if item_index < canonical_count then
      select started_at into canonical_start
      from public.weekly_cycles
      where user_id = owner_id and cycle_index = item_index and deleted_at is null;
      if not found or canonical_start <> candidate then
        return false;
      end if;
    else
      if app_private.ensure_active_cycle(owner_id, candidate, applied_revision) is null then
        return false;
      end if;
      if not exists (
        select 1 from public.weekly_cycles
        where user_id = owner_id and cycle_index = item_index
          and started_at = candidate and status = 'active' and deleted_at is null
      ) then
        return false;
      end if;
    end if;
    previous_start := candidate;
  end loop;
  return operation_at < previous_start + interval '7 days';
end;
$$;

revoke all on function app_private.align_local_cycles(uuid, jsonb, timestamptz, bigint)
  from public, anon, authenticated;

comment on function app_private.align_local_cycles(uuid, jsonb, timestamptz, bigint) is
  'Validates local cycle history and appends only compatible expired-cycle transitions.';

create or replace function app_private.process_sync_operation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  command jsonb;
  draft jsonb;
  before_event jsonb;
  after_event jsonb;
  target_operation public.sync_operations%rowtype;
  canonical_event public.habit_events%rowtype;
  active_cycle public.weekly_cycles%rowtype;
  active_cycle_id uuid;
  current_revision bigint;
  applied_revision bigint;
  created_ms bigint;
  committed_ms bigint;
  day_start_ms bigint;
  occurred_ms bigint;
  edited_ms bigint;
  captured_ms bigint;
  current_day integer;
  global_day integer;
  expected_revision bigint;
  event_revision bigint;
  operation_amount integer;
  old_water_goal integer;
  old_sunscreen_goal integer;
  new_water_goal integer;
  new_sunscreen_goal integer;
  current_sunscreen_count integer;
  schedule_revision bigint;
  desired_from_day integer;
  desired_effective_at timestamptz;
  previous_zone text;
  previous_times time[];
  operation_at timestamptz;
  created_at timestamptz;
  plant_day_start timestamptz;
  verification jsonb;
  appointment jsonb;
  target_event_id text;
  outcome text := 'rejected';
  failure text := 'invalid-operation';
begin
  begin
    if pg_catalog.jsonb_typeof(new.payload) <> 'object'
      or not (new.payload ?& array['version', 'local_revision', 'command', 'committed_at'])
      or new.payload - array[
        'version', 'local_revision', 'command', 'committed_at',
        'before', 'after', 'event_revision', 'cycle_starts'
      ] <> '{}'::jsonb
      or new.payload ->> 'version' <> '1'
      or pg_catalog.jsonb_typeof(new.payload -> 'local_revision') <> 'number'
      or (new.payload ->> 'local_revision')::numeric < 1
      or (new.payload ->> 'local_revision')::numeric
        <> pg_catalog.trunc((new.payload ->> 'local_revision')::numeric)
      or pg_catalog.jsonb_typeof(new.payload -> 'command') <> 'object' then
      failure := 'invalid-envelope';
      raise exception 'invalid-envelope';
    end if;
    command := new.payload -> 'command';
    created_ms := app_private.json_millis(command -> 'createdAt');
    committed_ms := app_private.json_millis(new.payload -> 'committed_at');
    if created_ms is null
      or committed_ms is null
      or committed_ms < created_ms
      or command ->> 'id' <> new.operation_id
      or command ->> 'type' <> new.operation_type
      or pg_catalog.char_length(command ->> 'id') not between 1 and 128 then
      failure := 'invalid-envelope';
      raise exception 'invalid-envelope';
    end if;
    created_at := app_private.millis_at(created_ms);
    operation_at := app_private.millis_at(committed_ms);
    if pg_catalog.abs(extract(epoch from new.client_created_at - created_at)) > 0.001
      or created_at > new.server_received_at + interval '5 minutes'
      or operation_at > new.server_received_at + interval '5 minutes' then
      failure := 'invalid-client-time';
      raise exception 'invalid-client-time';
    end if;

    insert into public.sync_checkpoints (user_id, server_revision)
    values (new.user_id, 0)
    on conflict (user_id) do nothing;
    select server_revision into current_revision
    from public.sync_checkpoints
    where user_id = new.user_id
    for update;
    if new.base_revision > current_revision then
      outcome := 'conflict';
      failure := 'future-base-revision';
      raise exception 'future-base-revision';
    end if;
    applied_revision := current_revision + 1;

    -- Legacy envelopes remain valid. New clients carry the local cycle history.
    if new.payload ? 'cycle_starts' then
      if new.operation_type = 'start' or not app_private.align_local_cycles(
        new.user_id, new.payload -> 'cycle_starts', operation_at, applied_revision
      ) then
        outcome := 'conflict';
        failure := 'stale-cycle';
        raise exception 'stale-cycle';
      end if;
    end if;

    if new.operation_type = 'start' then
      if command - array['id', 'createdAt', 'type', 'species', 'draft'] <> '{}'::jsonb
        or not (command ?& array['id', 'createdAt', 'type', 'species', 'draft'])
        or command ->> 'species' not in ('sprout', 'cactus')
        or new.payload ? 'before'
        or new.payload ? 'after'
        or new.payload ? 'event_revision'
        or not app_private.preferences_valid(command -> 'draft') then
        failure := 'invalid-start';
        raise exception 'invalid-start';
      end if;
      if exists (select 1 from public.profiles where user_id = new.user_id) then
        outcome := 'conflict';
        failure := 'profile-exists';
        raise exception 'profile-exists';
      end if;
      draft := command -> 'draft';
      insert into public.profiles (
        user_id, preferred_name, started_at, first_species, collection_time_zone,
        state_version, revision, server_revision
      ) values (
        new.user_id, pg_catalog.btrim(draft ->> 'preferredName'), operation_at,
        command ->> 'species', draft ->> 'timeZone', 1, 1, applied_revision
      );
      insert into public.user_preferences (
        user_id, water_goal_ml, sunscreen_reapplications, water_times, sunscreen_times,
        time_zone, notifications_enabled, notification_cap, quiet_periods, tone,
        reinforced_sound, foreground_flash, revision, server_revision
      ) values (
        new.user_id, (draft ->> 'waterGoalMl')::integer,
        (draft ->> 'sunscreenReapplications')::smallint,
        app_private.json_times(draft -> 'waterTimes'),
        app_private.json_times(draft -> 'sunscreenTimes'),
        draft ->> 'timeZone', (draft ->> 'notifications')::boolean,
        (draft ->> 'notificationCap')::smallint, draft -> 'quietPeriods',
        draft ->> 'tone', (draft ->> 'reinforcedSound')::boolean,
        (draft ->> 'foregroundFlash')::boolean, 1, applied_revision
      );
      insert into public.weekly_cycles (
        user_id, cycle_index, species, started_at, ends_at, status,
        policy_version, revision, server_revision
      ) values (
        new.user_id, 0, command ->> 'species', operation_at,
        operation_at + interval '7 days', 'active', 1, 1, applied_revision
      );
      insert into public.goal_changes (
        user_id, day_index, water_goal_ml, sunscreen_goal_count, revision, server_revision
      ) values (
        new.user_id, 0, (draft ->> 'waterGoalMl')::integer,
        ((draft ->> 'sunscreenReapplications')::integer + 1)::smallint, 1, applied_revision
      );
      insert into public.schedule_changes (
        user_id, habit, schedule_revision, from_day, effective_at, time_zone,
        times, revision, server_revision
      ) values (
        new.user_id, 'water', 1, 0, null, draft ->> 'timeZone',
        app_private.json_times(draft -> 'waterTimes'), 1, applied_revision
      );
      insert into public.schedule_changes (
        user_id, habit, schedule_revision, from_day, effective_at, time_zone,
        times, policy_version, window_minutes, context_fraction, revision, server_revision
      ) values (
        new.user_id, 'sunscreen', 1, 0, null, draft ->> 'timeZone',
        app_private.json_times(draft -> 'sunscreenTimes'), 1, 60, 0.5, 1, applied_revision
      );

    elsif new.operation_type = 'preferences' then
      if command - array['id', 'createdAt', 'type', 'draft', 'expectedRevision'] <> '{}'::jsonb
        or not (command ?& array['id', 'createdAt', 'type', 'draft', 'expectedRevision'])
        or new.payload ? 'before'
        or new.payload ? 'after'
        or new.payload ? 'event_revision'
        or not app_private.preferences_valid(command -> 'draft') then
        failure := 'invalid-preferences';
        raise exception 'invalid-preferences';
      end if;
      expected_revision := (command ->> 'expectedRevision')::bigint;
      if expected_revision < 1
        or (command ->> 'expectedRevision')::numeric <> expected_revision then
        failure := 'invalid-preferences-revision';
        raise exception 'invalid-preferences-revision';
      end if;
      select revision into event_revision
      from public.user_preferences
      where user_id = new.user_id
      for update;
      if not found then
        outcome := 'conflict';
        failure := 'profile-missing';
        raise exception 'profile-missing';
      end if;
      if event_revision <> expected_revision then
        outcome := 'conflict';
        failure := 'preferences-revision';
        raise exception 'preferences-revision';
      end if;
      active_cycle_id := app_private.ensure_active_cycle(new.user_id, operation_at, applied_revision);
      if active_cycle_id is null then
        outcome := 'conflict';
        failure := 'stale-cycle';
        raise exception 'stale-cycle';
      end if;
      select * into active_cycle from public.weekly_cycles
      where user_id = new.user_id and id = active_cycle_id;
      current_day := pg_catalog.floor(
        extract(epoch from operation_at - active_cycle.started_at) / 86400
      )::integer;
      current_day := greatest(0, least(6, current_day));
      global_day := active_cycle.cycle_index * 7 + current_day;
      select water_goal_ml, sunscreen_goal_count
        into old_water_goal, old_sunscreen_goal
      from public.goal_changes
      where user_id = new.user_id and day_index <= global_day and deleted_at is null
      order by day_index desc
      limit 1;
      if not found then
        failure := 'goal-history-missing';
        raise exception 'goal-history-missing';
      end if;
      draft := command -> 'draft';
      new_water_goal := (draft ->> 'waterGoalMl')::integer;
      new_sunscreen_goal := (draft ->> 'sunscreenReapplications')::integer + 1;
      if old_water_goal <> new_water_goal or old_sunscreen_goal <> new_sunscreen_goal then
        insert into public.goal_changes (
          user_id, day_index, water_goal_ml, sunscreen_goal_count,
          revision, server_revision, deleted_at
        ) values (
          new.user_id, global_day + 1, new_water_goal, new_sunscreen_goal, 1, applied_revision, null
        )
        on conflict (user_id, day_index) do update set
          water_goal_ml = excluded.water_goal_ml,
          sunscreen_goal_count = excluded.sunscreen_goal_count,
          revision = public.goal_changes.revision + 1,
          server_revision = excluded.server_revision,
          deleted_at = null;
      end if;

      -- Water schedules replace only future openings from the same plant day.
      desired_from_day := global_day;
      desired_effective_at := operation_at;
      update public.schedule_changes
      set deleted_at = operation_at, revision = revision + 1, server_revision = applied_revision
      where user_id = new.user_id and habit = 'water' and deleted_at is null
        and (
          from_day > desired_from_day
          or (from_day = desired_from_day
            and coalesce(effective_at, '-infinity'::timestamptz) >= desired_effective_at)
        );
      select time_zone, times into previous_zone, previous_times
      from public.schedule_changes
      where user_id = new.user_id and habit = 'water' and deleted_at is null
      order by from_day desc, effective_at desc nulls first
      limit 1;
      if not found
        or previous_zone <> draft ->> 'timeZone'
        or previous_times <> app_private.json_times(draft -> 'waterTimes') then
        select coalesce(pg_catalog.max(change.schedule_revision), 0) + 1
          into schedule_revision
        from public.schedule_changes as change
        where user_id = new.user_id and habit = 'water';
        insert into public.schedule_changes (
          user_id, habit, schedule_revision, from_day, effective_at,
          time_zone, times, revision, server_revision
        ) values (
          new.user_id, 'water', schedule_revision, desired_from_day, desired_effective_at,
          draft ->> 'timeZone', app_private.json_times(draft -> 'waterTimes'), 1, applied_revision
        );
      end if;

      -- Protector changes start tomorrow when its goal changes; otherwise they replace future slots today.
      desired_from_day := case
        when old_sunscreen_goal <> new_sunscreen_goal then global_day + 1
        else global_day
      end;
      desired_effective_at := case
        when old_sunscreen_goal <> new_sunscreen_goal then null
        else operation_at
      end;
      update public.schedule_changes
      set deleted_at = operation_at, revision = revision + 1, server_revision = applied_revision
      where user_id = new.user_id and habit = 'sunscreen' and deleted_at is null
        and (
          from_day > desired_from_day
          or (
            from_day = desired_from_day and (
              desired_effective_at is null
              or coalesce(effective_at, '-infinity'::timestamptz) >= desired_effective_at
            )
          )
        );
      select time_zone, times into previous_zone, previous_times
      from public.schedule_changes
      where user_id = new.user_id and habit = 'sunscreen' and deleted_at is null
      order by from_day desc, effective_at desc nulls first
      limit 1;
      if not found
        or previous_zone <> draft ->> 'timeZone'
        or previous_times <> app_private.json_times(draft -> 'sunscreenTimes') then
        select coalesce(pg_catalog.max(change.schedule_revision), 0) + 1
          into schedule_revision
        from public.schedule_changes as change
        where user_id = new.user_id and habit = 'sunscreen';
        insert into public.schedule_changes (
          user_id, habit, schedule_revision, from_day, effective_at, time_zone,
          times, policy_version, window_minutes, context_fraction, revision, server_revision
        ) values (
          new.user_id, 'sunscreen', schedule_revision, desired_from_day,
          desired_effective_at, draft ->> 'timeZone',
          app_private.json_times(draft -> 'sunscreenTimes'), 1, 60, 0.5, 1, applied_revision
        );
      end if;

      update public.user_preferences
      set water_goal_ml = new_water_goal,
          sunscreen_reapplications = (new_sunscreen_goal - 1)::smallint,
          water_times = app_private.json_times(draft -> 'waterTimes'),
          sunscreen_times = app_private.json_times(draft -> 'sunscreenTimes'),
          time_zone = draft ->> 'timeZone',
          notifications_enabled = (draft ->> 'notifications')::boolean,
          notification_cap = (draft ->> 'notificationCap')::smallint,
          quiet_periods = draft -> 'quietPeriods',
          tone = draft ->> 'tone',
          reinforced_sound = (draft ->> 'reinforcedSound')::boolean,
          foreground_flash = (draft ->> 'foregroundFlash')::boolean,
          revision = revision + 1,
          server_revision = applied_revision
      where user_id = new.user_id;
      update public.profiles
      set preferred_name = pg_catalog.btrim(draft ->> 'preferredName'),
          revision = revision + 1,
          server_revision = applied_revision
      where user_id = new.user_id
        and preferred_name is distinct from pg_catalog.btrim(draft ->> 'preferredName');

    elsif new.operation_type = 'record' then
      if command - array[
        'id', 'createdAt', 'type', 'eventId', 'kind', 'amount', 'dayStart',
        'verification', 'appointment'
      ] <> '{}'::jsonb
        or not (command ?& array['id', 'createdAt', 'type', 'eventId', 'kind', 'amount', 'dayStart'])
        or not (new.payload ?& array['before', 'after', 'event_revision'])
        or pg_catalog.jsonb_typeof(new.payload -> 'before') <> 'null'
        or new.payload ->> 'event_revision' <> '1'
        or not app_private.event_valid(new.payload -> 'after') then
        failure := 'invalid-record';
        raise exception 'invalid-record';
      end if;
      day_start_ms := app_private.json_millis(command -> 'dayStart');
      operation_amount := (command ->> 'amount')::integer;
      if day_start_ms is null
        or pg_catalog.jsonb_typeof(command -> 'eventId') <> 'string'
        or pg_catalog.char_length(command ->> 'eventId') not between 1 and 128
        or command ->> 'kind' not in ('water', 'sunscreen')
        or (command ->> 'amount')::numeric <> operation_amount
        or (command ->> 'kind' = 'water' and operation_amount not between 1 and 10000)
        or (command ->> 'kind' = 'sunscreen' and operation_amount <> 1)
        or new.payload -> 'after' ->> 'id' <> command ->> 'eventId'
        or new.payload -> 'after' ->> 'kind' <> command ->> 'kind'
        or (new.payload -> 'after' ->> 'amount')::integer <> operation_amount
        or app_private.json_millis(new.payload -> 'after' -> 'at') <> created_ms
        or (new.payload -> 'after' -> 'verification') is distinct from (command -> 'verification')
        or (new.payload -> 'after' -> 'appointment') is distinct from (command -> 'appointment') then
        failure := 'invalid-record';
        raise exception 'invalid-record';
      end if;
      active_cycle_id := app_private.ensure_active_cycle(new.user_id, operation_at, applied_revision);
      if active_cycle_id is null then
        outcome := 'conflict';
        failure := 'stale-cycle';
        raise exception 'stale-cycle';
      end if;
      select * into active_cycle from public.weekly_cycles
      where user_id = new.user_id and id = active_cycle_id;
      current_day := pg_catalog.floor(
        extract(epoch from operation_at - active_cycle.started_at) / 86400
      )::integer;
      current_day := greatest(0, least(6, current_day));
      global_day := active_cycle.cycle_index * 7 + current_day;
      plant_day_start := active_cycle.started_at + current_day * interval '1 day';
      if day_start_ms <> (extract(epoch from plant_day_start) * 1000)::bigint
        or created_at < plant_day_start
        or created_at >= plant_day_start + interval '1 day'
        or created_at > operation_at then
        outcome := 'conflict';
        failure := 'day-closed';
        raise exception 'day-closed';
      end if;
      if exists (
        select 1 from public.habit_events
        where user_id = new.user_id and event_id = command ->> 'eventId'
      ) then
        outcome := 'conflict';
        failure := 'event-exists';
        raise exception 'event-exists';
      end if;
      verification := command -> 'verification';
      appointment := command -> 'appointment';
      if command ->> 'kind' = 'water' then
        if appointment is not null
          or not app_private.verification_valid(verification, created_ms, day_start_ms)
          or (
            app_private.water_verification_required(new.user_id, global_day)
            and verification is null
          ) then
          failure := case
            when verification is null then 'capture-required'
            else 'invalid-verification'
          end;
          raise exception 'invalid-verification';
        end if;
      else
        if verification is not null
          or not app_private.appointment_valid(appointment, day_start_ms)
          or not app_private.sunscreen_window_valid(
            new.user_id,
            (appointment ->> 'scheduleRevision')::bigint,
            global_day,
            plant_day_start,
            (appointment ->> 'time')::time,
            created_at,
            operation_at
          ) then
          outcome := 'conflict';
          failure := 'appointment-expired';
          raise exception 'appointment-expired';
        end if;
        select sunscreen_goal_count into new_sunscreen_goal
        from public.goal_changes
        where user_id = new.user_id and day_index <= global_day and deleted_at is null
        order by day_index desc
        limit 1;
        select pg_catalog.count(*) into current_sunscreen_count
        from public.habit_events
        where user_id = new.user_id and cycle_id = active_cycle_id
          and day_index = current_day and habit = 'sunscreen' and deleted_at is null;
        if current_sunscreen_count >= new_sunscreen_goal then
          outcome := 'conflict';
          failure := 'sunscreen-complete';
          raise exception 'sunscreen-complete';
        end if;
      end if;
      captured_ms := app_private.json_millis(verification -> 'capturedAt');
      insert into public.habit_events (
        user_id, event_id, cycle_id, day_index, habit, amount, occurred_at,
        verification_capture_id, verification_captured_at, verification_source,
        verification_assessment, verification_analyzer, appointment_schedule_revision,
        appointment_day_start, appointment_time, revision, server_revision, last_operation_id
      ) values (
        new.user_id, command ->> 'eventId', active_cycle_id, current_day,
        command ->> 'kind', operation_amount, created_at,
        verification ->> 'captureId',
        case when captured_ms is null then null else app_private.millis_at(captured_ms) end,
        verification ->> 'source', verification ->> 'assessment', verification ->> 'analyzer',
        case when appointment is null then null else (appointment ->> 'scheduleRevision')::bigint end,
        case when appointment is null then null else plant_day_start end,
        case when appointment is null then null else (appointment ->> 'time')::time end,
        1, applied_revision, new.operation_id
      );

    elsif new.operation_type in ('edit', 'remove') then
      if not (new.payload ?& array['before', 'after', 'event_revision'])
        or command - (case when new.operation_type = 'edit'
          then array['id', 'createdAt', 'type', 'eventId', 'amount', 'expectedRevision', 'dayStart']
          else array['id', 'createdAt', 'type', 'eventId', 'expectedRevision', 'dayStart']
        end) <> '{}'::jsonb
        or not (command ?& array['id', 'createdAt', 'type', 'eventId', 'expectedRevision', 'dayStart'])
        or not app_private.event_valid(new.payload -> 'before') then
        failure := 'invalid-change';
        raise exception 'invalid-change';
      end if;
      expected_revision := (command ->> 'expectedRevision')::bigint;
      event_revision := (new.payload ->> 'event_revision')::bigint;
      day_start_ms := app_private.json_millis(command -> 'dayStart');
      if expected_revision < 1
        or (command ->> 'expectedRevision')::numeric <> expected_revision
        or event_revision <> expected_revision + 1
        or new.payload -> 'before' ->> 'id' <> command ->> 'eventId'
        or day_start_ms is null then
        failure := 'invalid-change';
        raise exception 'invalid-change';
      end if;
      active_cycle_id := app_private.ensure_active_cycle(new.user_id, operation_at, applied_revision);
      if active_cycle_id is null then
        outcome := 'conflict';
        failure := 'stale-cycle';
        raise exception 'stale-cycle';
      end if;
      select * into active_cycle from public.weekly_cycles
      where user_id = new.user_id and id = active_cycle_id;
      current_day := pg_catalog.floor(
        extract(epoch from operation_at - active_cycle.started_at) / 86400
      )::integer;
      current_day := greatest(0, least(6, current_day));
      plant_day_start := active_cycle.started_at + current_day * interval '1 day';
      if day_start_ms <> (extract(epoch from plant_day_start) * 1000)::bigint then
        outcome := 'conflict';
        failure := 'day-closed';
        raise exception 'day-closed';
      end if;
      select * into canonical_event
      from public.habit_events
      where user_id = new.user_id and event_id = command ->> 'eventId'
      for update;
      if not found or canonical_event.deleted_at is not null then
        outcome := 'conflict';
        failure := 'event-missing';
        raise exception 'event-missing';
      end if;
      if canonical_event.revision <> expected_revision then
        outcome := 'conflict';
        failure := 'event-revision';
        raise exception 'event-revision';
      end if;
      if canonical_event.cycle_id <> active_cycle_id
        or canonical_event.day_index <> current_day
        or canonical_event.occurred_at < plant_day_start then
        outcome := 'conflict';
        failure := 'day-closed';
        raise exception 'day-closed';
      end if;
      if new.operation_type = 'edit' then
        operation_amount := (command ->> 'amount')::integer;
        after_event := new.payload -> 'after';
        if canonical_event.habit <> 'water'
          or operation_amount not between 1 and 10000
          or (command ->> 'amount')::numeric <> operation_amount
          or not app_private.event_valid(after_event)
          or after_event ->> 'id' <> canonical_event.event_id
          or after_event ->> 'kind' <> 'water'
          or (after_event ->> 'amount')::integer <> operation_amount
          or app_private.json_millis(after_event -> 'at')
            <> (extract(epoch from canonical_event.occurred_at) * 1000)::bigint
          or app_private.json_millis(after_event -> 'editedAt') <> committed_ms then
          failure := 'invalid-edit';
          raise exception 'invalid-edit';
        end if;
        update public.habit_events
        set amount = operation_amount,
            edited_at = operation_at,
            revision = revision + 1,
            server_revision = applied_revision,
            last_operation_id = new.operation_id
        where user_id = new.user_id and event_id = canonical_event.event_id;
      else
        if pg_catalog.jsonb_typeof(new.payload -> 'after') <> 'null' then
          failure := 'invalid-remove';
          raise exception 'invalid-remove';
        end if;
        update public.habit_events
        set deleted_at = operation_at,
            revision = revision + 1,
            server_revision = applied_revision,
            last_operation_id = new.operation_id
        where user_id = new.user_id and event_id = canonical_event.event_id;
      end if;

    elsif new.operation_type = 'undo' then
      if command - array[
        'id', 'createdAt', 'type', 'targetOperationId', 'expectedRevision', 'dayStart'
      ] <> '{}'::jsonb
        or not (command ?& array[
          'id', 'createdAt', 'type', 'targetOperationId', 'expectedRevision', 'dayStart'
        ])
        or not (new.payload ?& array['before', 'after', 'event_revision']) then
        failure := 'invalid-undo';
        raise exception 'invalid-undo';
      end if;
      expected_revision := (command ->> 'expectedRevision')::bigint;
      event_revision := (new.payload ->> 'event_revision')::bigint;
      day_start_ms := app_private.json_millis(command -> 'dayStart');
      if expected_revision < 1
        or (command ->> 'expectedRevision')::numeric <> expected_revision
        or event_revision <> expected_revision + 1
        or day_start_ms is null then
        failure := 'invalid-undo';
        raise exception 'invalid-undo';
      end if;
      select * into target_operation
      from public.sync_operations
      where user_id = new.user_id
        and operation_id = command ->> 'targetOperationId'
        and status = 'applied';
      if not found or target_operation.operation_type in ('start', 'preferences', 'undo') then
        outcome := 'conflict';
        failure := 'undo-target';
        raise exception 'undo-target';
      end if;
      if exists (
        select 1
        from public.sync_operations as previous_undo
        where previous_undo.user_id = new.user_id
          and previous_undo.status = 'applied'
          and previous_undo.operation_type = 'undo'
          and previous_undo.payload -> 'command' ->> 'targetOperationId'
            = command ->> 'targetOperationId'
      ) then
        outcome := 'conflict';
        failure := 'already-undone';
        raise exception 'already-undone';
      end if;
      target_event_id := coalesce(
        target_operation.payload -> 'after' ->> 'id',
        target_operation.payload -> 'before' ->> 'id'
      );
      if target_event_id is null then
        outcome := 'conflict';
        failure := 'undo-target';
        raise exception 'undo-target';
      end if;
      active_cycle_id := app_private.ensure_active_cycle(new.user_id, operation_at, applied_revision);
      if active_cycle_id is null then
        outcome := 'conflict';
        failure := 'stale-cycle';
        raise exception 'stale-cycle';
      end if;
      select * into active_cycle from public.weekly_cycles
      where user_id = new.user_id and id = active_cycle_id;
      current_day := pg_catalog.floor(
        extract(epoch from operation_at - active_cycle.started_at) / 86400
      )::integer;
      current_day := greatest(0, least(6, current_day));
      plant_day_start := active_cycle.started_at + current_day * interval '1 day';
      if day_start_ms <> (extract(epoch from plant_day_start) * 1000)::bigint then
        outcome := 'conflict';
        failure := 'day-closed';
        raise exception 'day-closed';
      end if;
      select * into canonical_event
      from public.habit_events
      where user_id = new.user_id and event_id = target_event_id
      for update;
      if not found or canonical_event.revision <> expected_revision
        or canonical_event.cycle_id <> active_cycle_id
        or canonical_event.day_index <> current_day then
        outcome := 'conflict';
        failure := 'event-revision';
        raise exception 'event-revision';
      end if;
      after_event := new.payload -> 'after';
      if pg_catalog.jsonb_typeof(after_event) = 'null' then
        if canonical_event.deleted_at is not null then
          outcome := 'conflict';
          failure := 'event-missing';
          raise exception 'event-missing';
        end if;
        update public.habit_events
        set deleted_at = operation_at,
            revision = revision + 1,
            server_revision = applied_revision,
            last_operation_id = new.operation_id
        where user_id = new.user_id and event_id = target_event_id;
      else
        if not app_private.event_valid(after_event)
          or after_event ->> 'id' <> target_event_id
          or after_event ->> 'kind' <> canonical_event.habit
          or app_private.json_millis(after_event -> 'at')
            <> (extract(epoch from canonical_event.occurred_at) * 1000)::bigint then
          failure := 'invalid-undo-result';
          raise exception 'invalid-undo-result';
        end if;
        operation_amount := (after_event ->> 'amount')::integer;
        verification := after_event -> 'verification';
        appointment := after_event -> 'appointment';
        if canonical_event.habit = 'water' then
          if appointment is not null
            or not app_private.verification_valid(
              verification,
              app_private.json_millis(after_event -> 'at'),
              day_start_ms
            ) then
            failure := 'invalid-undo-result';
            raise exception 'invalid-undo-result';
          end if;
        else
          if verification is not null
            or not app_private.appointment_valid(appointment, day_start_ms) then
            failure := 'invalid-undo-result';
            raise exception 'invalid-undo-result';
          end if;
        end if;
        edited_ms := app_private.json_millis(after_event -> 'editedAt');
        captured_ms := app_private.json_millis(verification -> 'capturedAt');
        update public.habit_events
        set amount = operation_amount,
            edited_at = case when edited_ms is null then null else app_private.millis_at(edited_ms) end,
            verification_capture_id = verification ->> 'captureId',
            verification_captured_at = case
              when captured_ms is null then null else app_private.millis_at(captured_ms)
            end,
            verification_source = verification ->> 'source',
            verification_assessment = verification ->> 'assessment',
            verification_analyzer = verification ->> 'analyzer',
            appointment_schedule_revision = case
              when appointment is null then null else (appointment ->> 'scheduleRevision')::bigint
            end,
            appointment_day_start = case when appointment is null then null else plant_day_start end,
            appointment_time = case
              when appointment is null then null else (appointment ->> 'time')::time
            end,
            deleted_at = null,
            revision = revision + 1,
            server_revision = applied_revision,
            last_operation_id = new.operation_id
        where user_id = new.user_id and event_id = target_event_id;
      end if;
    else
      failure := 'unsupported-operation';
      raise exception 'unsupported-operation';
    end if;

    update public.sync_checkpoints
    set server_revision = applied_revision,
        last_operation_id = new.operation_id,
        updated_at = pg_catalog.transaction_timestamp()
    where user_id = new.user_id;
    update public.sync_operations
    set status = 'applied',
        applied_server_revision = applied_revision,
        processed_at = pg_catalog.clock_timestamp(),
        result = pg_catalog.jsonb_build_object(
          'version', 1,
          'operation_type', new.operation_type,
          'server_revision', applied_revision
        ),
        failure_code = null
    where user_id = new.user_id and operation_id = new.operation_id;

  exception
    when raise_exception then
      update public.sync_operations
      set status = outcome,
          applied_server_revision = null,
          processed_at = pg_catalog.clock_timestamp(),
          result = pg_catalog.jsonb_build_object('version', 1, 'failure_code', failure),
          failure_code = failure
      where user_id = new.user_id and operation_id = new.operation_id;
    when unique_violation or foreign_key_violation or check_violation
      or invalid_text_representation or numeric_value_out_of_range then
      update public.sync_operations
      set status = 'rejected',
          applied_server_revision = null,
          processed_at = pg_catalog.clock_timestamp(),
          result = pg_catalog.jsonb_build_object('version', 1, 'failure_code', 'invalid-payload'),
          failure_code = 'invalid-payload'
      where user_id = new.user_id and operation_id = new.operation_id;
    when others then
      update public.sync_operations
      set status = 'rejected',
          applied_server_revision = null,
          processed_at = pg_catalog.clock_timestamp(),
          result = pg_catalog.jsonb_build_object('version', 1, 'failure_code', 'processor-error'),
          failure_code = 'processor-error'
      where user_id = new.user_id and operation_id = new.operation_id;
  end;
  return new;
end;
$$;

revoke all on function app_private.process_sync_operation() from public, anon, authenticated;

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
