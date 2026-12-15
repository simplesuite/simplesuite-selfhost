begin;

alter table simplehome_private.household_invites
    alter column email drop not null,
    add column recipient_id uuid references auth.users(id) on delete cascade,
    add constraint household_invites_one_recipient check (num_nonnulls(email, recipient_id) = 1),
    add unique (household_id, recipient_id);

create index household_invites_recipient_idx on simplehome_private.household_invites(recipient_id)
    where recipient_id is not null;

create function public.home_search_invite_candidates(p_household uuid, p_query text)
returns table (user_id uuid, full_name text, email text)
language sql stable security definer
set search_path = ''
as $$
    select account.id, nullif(btrim(profile."fullName"), ''), account.email::text
    from auth.users account
    left join public.users profile on profile."recordID" = account.id
    where char_length(btrim(p_query)) between 2 and 254
        and exists (
            select 1 from public.home_households h
            where h.id = p_household and h.owner_id = auth.uid()
        )
        and account.id <> auth.uid()
        and account.email_confirmed_at is not null and nullif(account.email, '') is not null
        and (strpos(lower(profile."fullName"), lower(btrim(p_query))) > 0
            or strpos(lower(account.email), lower(btrim(p_query))) > 0)
        and not exists (
            select 1 from public.home_members member
            where member.household_id = p_household and member.user_id = account.id
        )
        and not exists (
            select 1 from simplehome_private.household_invites invite
            where invite.household_id = p_household and invite.recipient_id = account.id and invite.expires_at > now()
        )
    order by (lower(account.email) = lower(btrim(p_query))) desc, profile."fullName", account.email, account.id
    limit 10;
$$;

create function public.home_invite_member(p_household uuid, p_user uuid)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
    -- Serialize sending and accepting invitations within the household.
    perform 1 from public.home_households h
    where h.id = p_household and h.owner_id = auth.uid()
    for no key update;
    if not found then raise exception 'Only the household owner can invite members'; end if;

    if p_user = auth.uid() or exists (
        select 1 from public.home_members member
        where member.household_id = p_household and member.user_id = p_user
    ) then raise exception 'This person already belongs to the household'; end if;

    if not exists (
        select 1 from auth.users account where account.id = p_user
            and account.email_confirmed_at is not null and nullif(account.email, '') is not null
    ) then raise exception 'Choose a confirmed SimpleSuite account'; end if;

    insert into simplehome_private.household_invites as invite (household_id, recipient_id)
    values (p_household, p_user)
    on conflict (household_id, recipient_id) do update
        set code = excluded.code, expires_at = excluded.expires_at
        where invite.expires_at <= now();
end;
$$;

create function public.home_list_outgoing_invites(p_household uuid)
returns table (user_id uuid, full_name text, email text)
language sql stable security definer
set search_path = ''
as $$
    select account.id, nullif(btrim(profile."fullName"), ''), account.email::text
    from simplehome_private.household_invites invite
    join public.home_households h on h.id = invite.household_id
    join auth.users account on account.id = invite.recipient_id
    left join public.users profile on profile."recordID" = account.id
    where h.id = p_household and h.owner_id = auth.uid() and invite.expires_at > now()
        and not exists (
            select 1 from public.home_members member
            where member.household_id = h.id and member.user_id = account.id
        )
    order by profile."fullName", account.email, account.id;
$$;

create function public.home_list_incoming_invites()
returns table (code uuid, household_name text, inviter_name text)
language sql stable security definer
set search_path = ''
as $$
    select invite.code, h.name, nullif(btrim(profile."fullName"), '')
    from simplehome_private.household_invites invite
    join public.home_households h on h.id = invite.household_id and h.owner_id is not null
    left join public.users profile on profile."recordID" = h.owner_id
    where invite.recipient_id = auth.uid() and invite.expires_at > now()
        and not exists (
            select 1 from public.home_members member
            where member.household_id = h.id and member.user_id = invite.recipient_id
        )
    order by invite.expires_at, invite.code;
$$;

create or replace function public.home_accept_invite(p_code uuid)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
    household uuid;
    caller uuid := auth.uid();
begin
    select h.id into household
    from simplehome_private.household_invites invite
    join public.home_households h on h.id = invite.household_id
    join auth.users account on account.id = caller
    where invite.code = p_code and invite.expires_at > now()
        and account.email_confirmed_at is not null
        and (invite.recipient_id = caller or (invite.recipient_id is null and lower(account.email) = invite.email))
    for no key update of h;

    delete from simplehome_private.household_invites
    where code = p_code and household_id = household and expires_at > now();
    if not found then raise exception 'This invitation is unavailable for your account'; end if;

    insert into public.home_members(household_id, user_id) values (household, caller)
    on conflict do nothing;

    -- Accepting either type of invitation also clears any other invitation to this household for the same account.
    delete from simplehome_private.household_invites invite
    using auth.users account
    where invite.household_id = household and account.id = caller
        and (invite.recipient_id = caller or invite.email = lower(account.email));
    return household;
end;
$$;

revoke all on function public.home_search_invite_candidates(uuid, text), public.home_invite_member(uuid, uuid),
    public.home_list_outgoing_invites(uuid), public.home_list_incoming_invites()
    from public, anon, authenticated;
grant execute on function public.home_search_invite_candidates(uuid, text), public.home_invite_member(uuid, uuid),
    public.home_list_outgoing_invites(uuid), public.home_list_incoming_invites() to authenticated;

notify pgrst, 'reload schema';
commit;
