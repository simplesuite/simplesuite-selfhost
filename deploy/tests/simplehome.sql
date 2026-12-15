\set ON_ERROR_STOP on
begin;

insert into auth.users(id, email, email_confirmed_at)
values
    ('e0afc598-4b44-4cd7-bba2-192724421fce', 'owner@simplehome.test', now()),
    ('84468b31-405d-4b1c-b2ca-cafde72f11bd', 'family@simplehome.test', now()),
    ('2c8eaa4a-b3ef-4c74-9665-7e03c6360298', 'outsider@simplehome.test', now());

set local role authenticated;
select set_config('request.jwt.claim.sub', 'e0afc598-4b44-4cd7-bba2-192724421fce', true);
select set_config('simplehome_test.household', public.home_create_household('Test house')::text, true);
select set_config('simplehome_test.invite', public.home_create_invite(
    current_setting('simplehome_test.household')::uuid, 'family@simplehome.test'
)::text, true);

insert into public.home_projects(id, household_id, name)
values ('7cb8bf51-9154-407b-970c-6fd615437e62', current_setting('simplehome_test.household')::uuid, 'Heating');
insert into public.home_assets(id, household_id, name)
values ('099f1013-9565-469f-9edd-6bc4daea8ae6', current_setting('simplehome_test.household')::uuid, 'Furnace');
insert into public.home_reminders(id, household_id, asset_id, title, first_due_on, due_on, repeat_kind, interval_days)
values ('a4fe7619-23eb-4b29-ade2-fd43d9e07cdf', current_setting('simplehome_test.household')::uuid,
    '099f1013-9565-469f-9edd-6bc4daea8ae6', 'Change furnace filter', '2026-12-20', '2026-12-20', 'interval', 90);

do $$
declare
    household uuid := current_setting('simplehome_test.household')::uuid;
    reminder uuid := 'a4fe7619-23eb-4b29-ade2-fd43d9e07cdf';
begin
    perform public.home_update_reminder(household, reminder, 0, 'delay', '2026-12-27');
    if not exists (select 1 from public.home_reminders
        where id = reminder and due_on = '2026-12-20' and snoozed_until = '2026-12-27')
    then raise exception 'Delay changed the original due date'; end if;

    begin
        perform public.home_update_reminder(household, reminder, 1, 'complete', '2026-12-21',
            '{"title":"New filter","cost_cents":100,"cost_items":[{"label":"Filter","cents":250}]}'::jsonb);
        raise exception 'Mismatched cost accepted';
    exception when check_violation then
        null;
    end;

    perform public.home_update_reminder(household, reminder, 1, 'complete', '2026-12-21',
        '{"title":"New filter","project_id":"7cb8bf51-9154-407b-970c-6fd615437e62",
          "cost_cents":250,"cost_items":[{"label":"Filter","cents":250}]}'::jsonb);
    if not exists (select 1 from public.home_logs where reminder_id = reminder and cost_cents = 250)
    then raise exception 'Completion did not create the work log'; end if;
    if not exists (select 1 from public.home_reminders
        where id = reminder and due_on = '2026-12-21'::date + 90 and snoozed_until is null)
    then raise exception 'Completion did not advance from the actual service date'; end if;

    begin
        perform public.home_update_reminder(household, reminder, 1, 'complete', '2026-12-21', '{"title":"Duplicate"}');
        raise exception unique_violation using message = 'A stale completion created duplicate work';
    exception when raise_exception then
        if sqlerrm <> 'This reminder changed. Reload and try again' then raise; end if;
    end;

    perform public.home_update_reminder(household, reminder, 2, 'dismiss', '2026-12-21');
    if (select count(*) from public.home_logs where reminder_id = reminder) <> 1
    then raise exception 'Dismiss added work'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', '2c8eaa4a-b3ef-4c74-9665-7e03c6360298', true);
do $$
begin
    if exists (select 1 from public.home_logs) then
        raise exception 'A non-member could read household history';
    end if;
    delete from public.home_projects where id = '7cb8bf51-9154-407b-970c-6fd615437e62';
    if found then
        raise exception 'A non-member could delete a project';
    end if;
    begin
        perform public.home_accept_invite(current_setting('simplehome_test.invite')::uuid);
        raise exception insufficient_privilege using message = 'A different email could accept a household invite';
    exception when raise_exception then
        if sqlerrm <> 'This invite is unavailable for your confirmed email' then raise; end if;
    end;
end;
$$;

select set_config('request.jwt.claim.sub', '84468b31-405d-4b1c-b2ca-cafde72f11bd', true);
select public.home_accept_invite(current_setting('simplehome_test.invite')::uuid);
do $$
begin
    if not exists (select 1 from public.home_logs where title = 'New filter') then
        raise exception 'A household member could not read shared work';
    end if;
    delete from public.home_projects where id = '7cb8bf51-9154-407b-970c-6fd615437e62';
    if not found then
        raise exception 'A household member could not delete a project';
    end if;
    if not exists (
        select 1 from public.home_logs
        where title = 'New filter'
            and household_id = current_setting('simplehome_test.household')::uuid
            and project_id is null
            and asset_id = '099f1013-9565-469f-9edd-6bc4daea8ae6'
            and reminder_id = 'a4fe7619-23eb-4b29-ade2-fd43d9e07cdf'
            and worked_on = '2026-12-21'
            and cost_cents = 250
            and cost_items = '[{"label":"Filter","cents":250}]'::jsonb
    ) then
        raise exception 'Project deletion did not preserve the work log and its other links';
    end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'e0afc598-4b44-4cd7-bba2-192724421fce', true);
select public.home_remove_member(
    current_setting('simplehome_test.household')::uuid, '84468b31-405d-4b1c-b2ca-cafde72f11bd'
);
select set_config('request.jwt.claim.sub', '84468b31-405d-4b1c-b2ca-cafde72f11bd', true);
do $$
begin
    if exists (select 1 from public.home_logs) then
        raise exception 'Revoked household access could still read work';
    end if;
end;
$$;

rollback;
