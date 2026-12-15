-- Keep this migration compatible with installations that previously applied
-- the account SQL manually. The Compose migration runner manages the transaction.

create schema if not exists suite_account_private;
revoke all on schema suite_account_private from public, anon, authenticated;

-- Sharing lookups still use public.users.email in some apps.
create or replace function suite_account_private.sync_profile_email()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
    update public.users set email = new.email where "recordID" = new.id;
    return new;
end;
$$;

create or replace trigger suite_account_sync_profile_email
after update of email on auth.users
for each row when (old.email is distinct from new.email)
execute function suite_account_private.sync_profile_email();

-- Existing installations may contain old imported profiles. Enforce the
-- relationship for all future writes without rejecting those historical rows.
do $$
begin
    if not exists (
        select 1 from pg_constraint
        where conrelid = 'public.users'::regclass and conname = 'suite_account_profile_auth_fk'
    ) then
        alter table public.users add constraint suite_account_profile_auth_fk
            foreign key ("recordID") references auth.users(id) not valid;
    end if;
end;
$$;

create table if not exists suite_account_private.data_resets (
    user_id uuid not null references auth.users(id) on delete cascade,
    app text not null check (app in ('simplebudget', 'simpletracker', 'simplehome')),
    reset_at timestamptz not null,
    primary key (user_id, app)
);

create or replace function suite_account_private.actor()
returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null or not exists (select 1 from auth.users where id = caller) then
        raise exception 'Sign in to manage your account.' using errcode = '42501';
    end if;
    return caller;
end;
$$;

create or replace function suite_account_private.require_recent_session(p_user uuid)
returns void
language plpgsql stable security definer
set search_path = ''
as $$
begin
    if not exists (
        select 1 from auth.sessions
        where id = (auth.jwt()->>'session_id')::uuid and user_id = p_user
            and created_at >= statement_timestamp() - interval '5 minutes'
    ) then
        raise exception 'Sign in again before deleting data.' using errcode = '42501';
    end if;
end;
$$;

-- Serialize old-session writes with a data reset and reject retries from devices
-- that have not signed in since the reset. Reads and other apps stay available.
create or replace function suite_account_private.require_current_app_session()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
    caller uuid := auth.uid();
    last_reset timestamptz;
begin
    if caller is null then return new; end if;
    perform pg_advisory_xact_lock(hashtextextended('suite:reset:' || caller::text || ':' || tg_argv[0], 0));
    if not exists (select 1 from auth.users where id = caller) then
        raise exception 'This account no longer exists.' using errcode = '42501';
    end if;
    select reset_at into last_reset
        from suite_account_private.data_resets where user_id = caller and app = tg_argv[0];

    if last_reset is not null and not exists (
        select 1 from auth.sessions
        where id = (auth.jwt()->>'session_id')::uuid and user_id = caller and created_at >= last_reset
    ) then
        raise exception 'App data was deleted. Sign in again before saving changes.' using errcode = '42501';
    end if;
    return new;
end;
$$;

do $$
declare
    app text;
    relation text;
begin
    for app, relation in
        select * from (values
            ('simplebudget', 'budgets'), ('simplebudget', 'shared'), ('simplebudget', 'transactions'),
            ('simplebudget', 'sections'), ('simplebudget', 'categories'),
            ('simpletracker', 'task_projects'), ('simpletracker', 'task_projects_shared'),
            ('simpletracker', 'notes'), ('simpletracker', 'notes_shared'), ('simpletracker', 'notes_listitems'),
            ('simpletracker', 'tasks'), ('simpletracker', 'task_subtasks'),
            ('simplehome', 'home_households'), ('simplehome', 'home_members'), ('simplehome', 'home_assets'),
            ('simplehome', 'home_projects'), ('simplehome', 'home_reminders'), ('simplehome', 'home_logs')
        ) as app_tables(app, relation)
    loop
        execute format(
            'create or replace trigger suite_account_guard_write before insert or update on public.%I
             for each row execute function suite_account_private.require_current_app_session(%L)', relation, app
        );
    end loop;
end;
$$;

create or replace function suite_account_private.has_owned_sharing(p_user uuid, p_app text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
    select case p_app
        when 'simplebudget' then exists (
            select 1 from public.budgets budget
            join public.shared share on share."budgetID" = budget."recordID"
            where budget."creatorID" = p_user and share."sharedToID" <> p_user
        )
        when 'simpletracker' then exists (
            select 1 from public.task_projects project
            join public.task_projects_shared share on share."projectID" = project."recordID"
            where project."creatorID" = p_user and share."sharedToID" <> p_user
        ) or exists (
            select 1 from public.notes note
            join public.notes_shared share on share."noteID" = note."recordID"
            where note."creatorID" = p_user and share."sharedToID" <> p_user
        ) or exists (
            select 1 from public.notes note
            join public.task_projects project on project."recordID" = note."projectID"
            where note."creatorID" = p_user and project."creatorID" <> p_user
        ) or exists (
            select 1 from public.tasks task
            join public.task_projects project on project."recordID" = task."projectID"
            where task."creatorID" = p_user and project."creatorID" <> p_user
        )
        when 'simplehome' then exists (
            select 1 from public.home_households household
            join public.home_members member on member.household_id = household.id
            where household.owner_id = p_user and member.user_id <> p_user
        )
        else false
    end;
$$;

create or replace function suite_account_private.clear_app(p_user uuid, p_app text)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
    perform pg_advisory_xact_lock(hashtextextended('suite:reset:' || p_user::text || ':' || p_app, 0));

    -- Lock owned parents before checking collaborators so a new FK reference
    -- cannot be added between the check and the deletion.
    case p_app
        when 'simplebudget' then
            perform 1 from public.budgets where "creatorID" = p_user order by "recordID" for update;
        when 'simpletracker' then
            perform 1 from public.task_projects where "creatorID" = p_user order by "recordID" for update;
            perform 1 from public.notes where "creatorID" = p_user order by "recordID" for update;
        when 'simplehome' then
            perform 1 from public.home_households where owner_id = p_user order by id for update;
        else
            raise exception 'Choose an app to delete data from.' using errcode = '22023';
    end case;

    if suite_account_private.has_owned_sharing(p_user, p_app) then
        raise exception 'Resolve sharing for the resources you own in this app before deleting data.' using errcode = '23514';
    end if;

    case p_app
        when 'simplebudget' then
            delete from public.shared share
            where share."sharedToID" = p_user or exists (
                select 1 from public.budgets budget
                where budget."recordID" = share."budgetID" and budget."creatorID" = p_user
            );
            delete from public.transactions txn using public.budgets budget
            where txn."budgetID" = budget."recordID" and budget."creatorID" = p_user;
            update public.transactions set "creatorID" = null where "creatorID" = p_user;
            update public.transactions txn set "categoryID" = null
            from public.categories category, public.sections section, public.budgets budget
            where txn."categoryID" = category."recordID" and category."sectionID" = section."recordID"
                and section."budgetID" = budget."recordID" and budget."creatorID" = p_user;
            delete from public.categories category using public.sections section, public.budgets budget
            where category."sectionID" = section."recordID" and section."budgetID" = budget."recordID"
                and budget."creatorID" = p_user;
            delete from public.sections section using public.budgets budget
            where section."budgetID" = budget."recordID" and budget."creatorID" = p_user;
            delete from public.budgets where "creatorID" = p_user;

        when 'simpletracker' then
            delete from public.task_projects_shared share where share."sharedToID" = p_user or share."creatorID" = p_user
                or exists (select 1 from public.task_projects project
                    where project."recordID" = share."projectID" and project."creatorID" = p_user);
            delete from public.notes_shared share where share."sharedToID" = p_user or share."creatorID" = p_user
                or exists (select 1 from public.notes note where note."recordID" = share."noteID" and note."creatorID" = p_user);
            delete from public.notes_listitems item using public.notes note
            where item."noteID" = note."recordID" and note."creatorID" = p_user;
            delete from public.task_subtasks subtask using public.tasks task
            where subtask."taskID" = task."recordID" and task."creatorID" = p_user;
            delete from public.notes where "creatorID" = p_user;
            delete from public.tasks where "creatorID" = p_user;
            update public.notes note set "projectID" = null from public.task_projects project
            where note."projectID" = project."recordID" and project."creatorID" = p_user;
            update public.tasks task set "projectID" = null from public.task_projects project
            where task."projectID" = project."recordID" and project."creatorID" = p_user;
            delete from public.task_projects where "creatorID" = p_user;

        when 'simplehome' then
            -- Installations using legacy codes may not have an account-targeted column.
            delete from simplehome_private.household_invites invite using auth.users account
            where account.id = p_user and invite.email = lower(account.email);
            if exists (
                select 1 from information_schema.columns
                where table_schema = 'simplehome_private' and table_name = 'household_invites' and column_name = 'recipient_id'
            ) then
                execute 'delete from simplehome_private.household_invites where recipient_id = $1' using p_user;
            end if;
            delete from public.home_members where user_id = p_user;
            delete from public.home_households where owner_id = p_user;
    end case;

    if to_regclass('public.push_subscriptions') is not null then
        delete from public.push_subscriptions where "userID" = p_user and app = p_app;
    end if;

    insert into suite_account_private.data_resets as reset (user_id, app, reset_at)
    values (p_user, p_app, clock_timestamp())
    on conflict (user_id, app) do update set reset_at = excluded.reset_at;
end;
$$;

create or replace function public.suite_delete_app_data(p_app text)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
    caller uuid := suite_account_private.actor();
begin
    perform suite_account_private.require_recent_session(caller);
    perform suite_account_private.clear_app(caller, p_app);
end;
$$;

create or replace function suite_account_private.has_running_subscription(p_user uuid)
returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
    running boolean := false;
begin
    if to_regclass('public.user_entitlements') is not null then
        execute $query$
            select exists (
                select 1 from public.user_entitlements
                where user_id = $1 and plan::text is distinct from 'free'
                    and status::text is distinct from 'canceled' and status::text is distinct from 'incomplete_expired'
            )
        $query$ into running using p_user;
    end if;
    return running;
end;
$$;

create or replace function public.suite_account_controls()
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
    caller uuid := suite_account_private.actor();
begin
    return jsonb_build_object(
        'running_subscription', suite_account_private.has_running_subscription(caller),
        'owned_sharing', array(
            select app from unnest(array['simplebudget', 'simpletracker', 'simplehome']) as apps(app)
            where suite_account_private.has_owned_sharing(caller, app)
        )
    );
end;
$$;

create or replace function public.suite_delete_account()
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
    caller uuid := suite_account_private.actor();
begin
    perform suite_account_private.require_recent_session(caller);
    perform pg_advisory_xact_lock(hashtextextended('suite:reset:' || caller::text || ':simplebudget', 0));
    perform pg_advisory_xact_lock(hashtextextended('suite:reset:' || caller::text || ':simpletracker', 0));
    perform pg_advisory_xact_lock(hashtextextended('suite:reset:' || caller::text || ':simplehome', 0));
    if to_regclass('public.user_entitlements') is not null then
        -- Keep Stripe webhook writes from changing subscription state during deletion.
        lock table public.user_entitlements in share row exclusive mode;
    end if;
    perform 1 from auth.users where id = caller for update;
    if not found then raise exception 'This account no longer exists.' using errcode = '42501'; end if;
    if suite_account_private.has_running_subscription(caller) then
        raise exception 'Wait until your subscriptions have ended before deleting your account.' using errcode = '23514';
    end if;

    perform suite_account_private.clear_app(caller, 'simplebudget');
    perform suite_account_private.clear_app(caller, 'simpletracker');
    perform suite_account_private.clear_app(caller, 'simplehome');
    if to_regclass('public.push_subscriptions') is not null then
        delete from public.push_subscriptions where "userID" = caller;
    end if;
    if to_regclass('public.user_entitlements') is not null then
        delete from public.user_entitlements where user_id = caller;
    end if;
    delete from public.users where "recordID" = caller;
    delete from auth.users where id = caller;
end;
$$;

revoke all on function suite_account_private.sync_profile_email(), suite_account_private.actor(),
    suite_account_private.require_recent_session(uuid), suite_account_private.require_current_app_session(),
    suite_account_private.has_owned_sharing(uuid, text), suite_account_private.clear_app(uuid, text),
    suite_account_private.has_running_subscription(uuid),
    public.suite_account_controls(), public.suite_delete_app_data(text), public.suite_delete_account()
    from public, anon, authenticated;
grant execute on function public.suite_account_controls(), public.suite_delete_app_data(text),
    public.suite_delete_account() to authenticated;

notify pgrst, 'reload schema';
