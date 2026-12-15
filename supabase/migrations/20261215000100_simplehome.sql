create schema simplehome_private;
revoke all on schema simplehome_private from public, anon, authenticated;
grant usage on schema simplehome_private to authenticated;

create table public.home_households (
    id uuid primary key default gen_random_uuid(),
    name text not null check (btrim(name) <> ''),
    owner_id uuid references auth.users(id) on delete set null default auth.uid()
);

create table public.home_members (
    household_id uuid references public.home_households(id) on delete cascade,
    user_id uuid references auth.users(id) on delete cascade,
    primary key (household_id, user_id)
);

create index home_members_user_idx on public.home_members(user_id);

create table public.home_assets (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.home_households(id) on delete cascade,
    name text not null check (btrim(name) <> ''),
    area text not null default '',
    model text not null default '',
    installed_on date,
    manual_url text not null default '',
    notes text not null default '',
    specs jsonb not null default '[]' check (jsonb_typeof(specs) = 'array'),
    unique (household_id, id)
);

create table public.home_projects (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.home_households(id) on delete cascade,
    name text not null check (btrim(name) <> ''),
    status text not null default 'active' check (status in ('planned', 'active', 'complete')),
    notes text not null default '',
    estimate_cents integer check (estimate_cents >= 0),
    checklist jsonb not null default '[]' check (jsonb_typeof(checklist) = 'array'),
    unique (household_id, id)
);

create table public.home_reminders (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.home_households(id) on delete cascade,
    asset_id uuid,
    title text not null check (btrim(title) <> ''),
    area text not null default '',
    first_due_on date not null,
    due_on date not null,
    snoozed_until date,
    repeat_kind text not null default 'once' check (repeat_kind in ('once', 'annual', 'interval')),
    interval_days integer check (interval_days between 1 and 3650),
    closed boolean not null default false,
    revision integer not null default 0,
    check ((repeat_kind = 'interval') = (interval_days is not null)),
    unique (household_id, id),
    foreign key (household_id, asset_id) references public.home_assets(household_id, id)
);

create function public.home_cost_items_total(items jsonb)
returns bigint
language sql immutable strict
set search_path = ''
as $$
    select case when count(*) filter (
        where case
            when jsonb_typeof(item->'label') = 'string'
                 and btrim(item->>'label') <> ''
                 and jsonb_typeof(item->'cents') = 'number'
            then (item->>'cents')::numeric between 0 and 2147483647
                 and mod((item->>'cents')::numeric, 1) = 0
            else false
        end
    ) = count(*) then coalesce(sum((item->>'cents')::numeric), 0)::bigint end
    from jsonb_array_elements(items) as entries(item);
$$;

create table public.home_logs (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.home_households(id) on delete cascade,
    asset_id uuid,
    project_id uuid,
    reminder_id uuid,
    title text not null check (btrim(title) <> ''),
    worked_on date not null,
    area text not null default '',
    notes text not null default '',
    cost_cents integer check (cost_cents >= 0),
    cost_items jsonb not null default '[]',
    created_at timestamptz not null default now(),
    foreign key (household_id, asset_id) references public.home_assets(household_id, id),
    foreign key (household_id, project_id) references public.home_projects(household_id, id),
    foreign key (household_id, reminder_id) references public.home_reminders(household_id, id),
    check (case when jsonb_typeof(cost_items) = 'array' then
        cost_items = '[]' or coalesce(cost_cents = public.home_cost_items_total(cost_items), false)
        else false end)
);

create index home_logs_history_idx on public.home_logs(household_id, worked_on desc, created_at desc);

-- The membership lookup runs as the table owner so that its policy can also protect home_members.
create function simplehome_private.is_member(p_household uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
    select exists (
        select 1 from public.home_members
        where household_id = p_household and user_id = (select auth.uid())
    );
$$;

create function public.home_create_household(p_name text)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
    household uuid;
    caller uuid := auth.uid();
begin
    if caller is null then raise exception 'Sign in to create a household'; end if;
    insert into public.home_households(name, owner_id)
    values (btrim(p_name), caller) returning id into household;

    insert into public.home_members(household_id, user_id) values (household, caller);
    return household;
end;
$$;

create table simplehome_private.household_invites (
    code uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.home_households(id) on delete cascade,
    email text not null,
    expires_at timestamptz not null default (now() + interval '7 days'),
    unique (household_id, email)
);

create function public.home_create_invite(p_household uuid, p_email text)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
    invite_code uuid;
begin
    if not exists (
        select 1 from public.home_households where id = p_household and owner_id = auth.uid()
    ) then raise exception 'Only the household owner can invite members'; end if;
    if coalesce(btrim(p_email), '') = '' then raise exception 'Enter an email address'; end if;

    insert into simplehome_private.household_invites as invite (household_id, email)
    values (p_household, lower(btrim(p_email)))
    on conflict (household_id, email) do update
        set code = gen_random_uuid(), expires_at = now() + interval '7 days'
    returning invite.code into invite_code;
    return invite_code;
end;
$$;

create function public.home_accept_invite(p_code uuid)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
    household uuid;
    caller uuid := auth.uid();
begin
    delete from simplehome_private.household_invites invite
    where invite.code = p_code and invite.expires_at > now()
        and exists (
            select 1 from auth.users account where account.id = caller
                and account.email_confirmed_at is not null and lower(account.email) = invite.email
        )
    returning invite.household_id into household;

    if household is null then raise exception 'This invite is unavailable for your confirmed email'; end if;
    insert into public.home_members(household_id, user_id) values (household, caller)
    on conflict do nothing;
    return household;
end;
$$;

create function public.home_update_reminder(
    p_household uuid,
    p_reminder uuid,
    p_revision integer,
    p_action text,
    p_date date,
    p_log jsonb default '{}'::jsonb
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    reminder public.home_reminders%rowtype;
    next_due date;
    cutoff date;
    years_elapsed integer;
begin
    select * into reminder from public.home_reminders
    where household_id = p_household and id = p_reminder and revision = p_revision and not closed
    for update;
    if not found then raise exception 'This reminder changed. Reload and try again'; end if;
    if p_date is null then raise exception 'Choose a date'; end if;

    if p_action = 'delay' then
        if p_date <= coalesce(reminder.snoozed_until, reminder.due_on)
            then raise exception 'Choose a date after the current reminder date'; end if;
        update public.home_reminders
        set snoozed_until = p_date, revision = revision + 1 where id = reminder.id;
        return;
    end if;

    if p_action = 'complete' then
        insert into public.home_logs (
            household_id, reminder_id, asset_id, project_id, title, worked_on, area, notes, cost_cents, cost_items
        ) values (
            reminder.household_id, reminder.id, reminder.asset_id, (p_log->>'project_id')::uuid,
            p_log->>'title', p_date, coalesce(p_log->>'area', ''), coalesce(p_log->>'notes', ''),
            (p_log->>'cost_cents')::integer, coalesce(p_log->'cost_items', '[]'::jsonb)
        );
    elsif p_action <> 'dismiss' or p_action is null then
        raise exception 'Unknown reminder action';
    end if;

    if reminder.repeat_kind = 'annual' then
        cutoff := greatest(reminder.due_on, p_date);
        years_elapsed := extract(year from cutoff) - extract(year from reminder.first_due_on);
        next_due := reminder.first_due_on + make_interval(years => years_elapsed);
        if next_due <= cutoff then
            next_due := reminder.first_due_on + make_interval(years => years_elapsed + 1);
        end if;
    elsif reminder.repeat_kind = 'interval' then
        if p_action = 'complete' then
            next_due := p_date + reminder.interval_days;
        else
            cutoff := greatest(reminder.due_on, p_date);
            next_due := reminder.due_on + ((cutoff - reminder.due_on) / reminder.interval_days + 1) * reminder.interval_days;
        end if;
    end if;

    update public.home_reminders
    set due_on = coalesce(next_due, due_on), closed = next_due is null,
        snoozed_until = null, revision = revision + 1
    where id = reminder.id;
end;
$$;

alter table public.home_households enable row level security;
alter table public.home_members enable row level security;
revoke all on public.home_households, public.home_members from public, anon, authenticated;
grant select on public.home_households, public.home_members to authenticated;
create policy home_households_read on public.home_households for select to authenticated
    using (simplehome_private.is_member(id));
create policy home_members_read on public.home_members for select to authenticated
    using (simplehome_private.is_member(household_id));

do $$
declare
    table_name text;
begin
    foreach table_name in array array['home_assets', 'home_projects', 'home_reminders', 'home_logs']
    loop
        execute format('alter table public.%I enable row level security', table_name);
        execute format('revoke all on public.%I from public, anon, authenticated', table_name);
        execute format('grant select, insert, update on public.%I to authenticated', table_name);
        execute format(
            'create policy home_member_access on public.%I for all to authenticated
            using (simplehome_private.is_member(household_id)) with check (simplehome_private.is_member(household_id))',
            table_name
        );
    end loop;
end;
$$;

revoke all on function simplehome_private.is_member(uuid),
    public.home_create_household(text), public.home_create_invite(uuid, text), public.home_accept_invite(uuid),
    public.home_cost_items_total(jsonb), public.home_update_reminder(uuid, uuid, integer, text, date, jsonb)
    from public, anon, authenticated;
grant execute on function simplehome_private.is_member(uuid),
    public.home_create_household(text), public.home_create_invite(uuid, text), public.home_accept_invite(uuid),
    public.home_cost_items_total(jsonb), public.home_update_reminder(uuid, uuid, integer, text, date, jsonb)
    to authenticated;

create function public.home_list_members(p_household uuid)
returns table (user_id uuid, email text)
language sql stable security definer
set search_path = ''
as $$
    select member.user_id, account.email::text
    from public.home_members member
    join public.home_households household on household.id = member.household_id
    join auth.users account on account.id = member.user_id
    where household.id = p_household and household.owner_id = auth.uid()
    order by account.email;
$$;

create function public.home_remove_member(p_household uuid, p_user uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
    if not exists (
        select 1 from public.home_households where id = p_household and owner_id = auth.uid()
    ) then raise exception 'Only the household owner can remove members'; end if;
    if p_user = auth.uid() then raise exception 'The household owner cannot remove their own access'; end if;
    delete from public.home_members where household_id = p_household and user_id = p_user;
    delete from simplehome_private.household_invites invite
    using auth.users account
    where invite.household_id = p_household and account.id = p_user and invite.email = lower(account.email);
end;
$$;

revoke all on function public.home_list_members(uuid), public.home_remove_member(uuid, uuid)
    from public, anon, authenticated;
grant execute on function public.home_list_members(uuid), public.home_remove_member(uuid, uuid)
    to authenticated;

notify pgrst, 'reload schema';
