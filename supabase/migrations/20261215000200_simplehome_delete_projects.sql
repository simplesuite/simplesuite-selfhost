alter table public.home_logs
    drop constraint home_logs_household_id_project_id_fkey,
    add constraint home_logs_household_id_project_id_fkey
        foreign key (household_id, project_id)
        references public.home_projects(household_id, id)
        on delete set null (project_id);

create index home_logs_project_idx
    on public.home_logs(household_id, project_id)
    where project_id is not null;

-- The existing membership policy restricts deletes to the user's households.
grant delete on public.home_projects to authenticated;
