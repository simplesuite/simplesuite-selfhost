-- budget_monthly_summary: net opposite-type transactions against their category.
--
-- The first version dropped any transaction whose type differed from its section's type,
-- so a refund (an income transaction in an expense category) was left out of the totals.
-- The budget screen nets them: a category's amount is expenses minus income, or the
-- reverse in an income category. This version does the same, so
--   actual = (transactions matching the section type) - (transactions of the other type)
-- and can be negative when refunds exceed spending.
--
-- Same signature and result columns as 20261218000100, so CREATE OR REPLACE applies over
-- the existing function and its grants stay in place. Uncategorized rows are unchanged:
-- they have no section, so each keeps its own type.

CREATE OR REPLACE FUNCTION public.budget_monthly_summary(
  p_budget text,
  p_from date,
  p_to date,
  p_timezone text DEFAULT 'UTC',
  p_as_of date DEFAULT NULL
)
RETURNS TABLE (
  month date,
  row_kind text,
  section_type text,
  section_name text,
  category_name text,
  creator_id uuid,
  planned numeric,
  actual numeric,
  txn_count integer
)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_from date := date_trunc('month', p_from)::date;
  v_to date := date_trunc('month', p_to)::date;
  v_cutoff timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '28000';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.budgets b
    WHERE b."recordID" = p_budget AND b."creatorID" = auth.uid()
  ) AND NOT EXISTS (
    SELECT 1 FROM public.shared s
    WHERE s."budgetID" = p_budget AND s."sharedToID" = auth.uid()
  ) THEN
    RAISE EXCEPTION 'No access to this budget' USING ERRCODE = '42501';
  END IF;

  IF v_to < v_from OR v_to > (v_from + interval '60 months')::date THEN
    RAISE EXCEPTION 'p_from..p_to must be 1 to 61 months' USING ERRCODE = '22023';
  END IF;

  -- p_as_of keeps a month "to date": transactions after the end of that day are left out.
  IF p_as_of IS NOT NULL THEN
    v_cutoff := (p_as_of + 1)::timestamp AT TIME ZONE p_timezone;
  END IF;

  RETURN QUERY
  WITH month_names (name, idx) AS (
    SELECT * FROM unnest(ARRAY[
      'January','February','March','April','May','June',
      'July','August','September','October','November','December'
    ]) WITH ORDINALITY
  ),
  -- One label per category name across the whole budget, so every month shows the same spelling.
  labels AS (
    SELECT lower(btrim(c."categoryName")) AS ckey, min(c."categoryName")::text AS label
    FROM public.categories c
    JOIN public.sections s ON s."recordID" = c."sectionID"
    WHERE s."budgetID" = p_budget
    GROUP BY 1
  ),
  secs AS (
    SELECT s."recordID" AS sid,
           s."sectionType"::text AS stype,
           s."sectionName"::text AS sname,
           make_date(s."sectionYear"::int, n.idx::int, 1) AS smonth
    FROM public.sections s
    JOIN month_names n ON n.name = s."sectionMonth"
    WHERE s."budgetID" = p_budget
  ),
  secs_in_range AS (
    SELECT * FROM secs WHERE smonth BETWEEN v_from AND v_to
  ),
  plan AS (
    SELECT sr.smonth AS m, sr.stype, sr.sname,
           lower(btrim(c."categoryName")) AS ckey,
           NULL::uuid AS creator,
           sum(c."amount") AS planned,
           0::numeric AS actual,
           0 AS n,
           'plan'::text AS kind
    FROM secs_in_range sr
    JOIN public.categories c ON c."sectionID" = sr.sid
    GROUP BY sr.smonth, sr.stype, sr.sname, lower(btrim(c."categoryName"))
  ),
  tx AS (
    SELECT t."categoryID" AS cid,
           t."transactionType"::text AS ttype,
           t."creatorID" AS creator,
           t."amount" AS amount,
           date_trunc('month', (to_timestamp((t."transactionDate" / 1000.0)::double precision) AT TIME ZONE p_timezone))::date AS tmonth
    FROM public.transactions t
    WHERE t."budgetID" = p_budget
      AND t."transactionType" IN ('income', 'expense')
      AND (v_cutoff IS NULL OR to_timestamp((t."transactionDate" / 1000.0)::double precision) < v_cutoff)
  ),
  actual_categorized AS (
    SELECT sr.smonth AS m, sr.stype, sr.sname,
           lower(btrim(c."categoryName")) AS ckey,
           tx.creator,
           0::numeric AS planned,
           -- Same rule as the budget screen: in an expense category an income transaction
           -- (a refund) reduces the total, and in an income category an expense does.
           sum(CASE WHEN tx.ttype = sr.stype THEN tx.amount ELSE -tx.amount END) AS actual,
           count(*)::int AS n,
           'actual'::text AS kind
    FROM tx
    JOIN public.categories c ON c."recordID" = tx.cid
    JOIN secs_in_range sr ON sr.sid = c."sectionID"
    WHERE tx.tmonth = sr.smonth
    GROUP BY sr.smonth, sr.stype, sr.sname, lower(btrim(c."categoryName")), tx.creator
  ),
  actual_uncategorized AS (
    SELECT tx.tmonth AS m, tx.ttype AS stype, 'Uncategorized'::text AS sname,
           'uncategorized'::text AS ckey,
           tx.creator,
           0::numeric AS planned,
           sum(tx.amount) AS actual,
           count(*)::int AS n,
           'actual'::text AS kind
    FROM tx
    WHERE tx.cid IS NULL AND tx.tmonth BETWEEN v_from AND v_to
    GROUP BY tx.tmonth, tx.ttype, tx.creator
  ),
  combined AS (
    SELECT * FROM plan
    UNION ALL SELECT * FROM actual_categorized
    UNION ALL SELECT * FROM actual_uncategorized
  )
  SELECT cb.m, cb.kind, cb.stype, cb.sname,
         coalesce(l.label, 'Uncategorized'),
         cb.creator, cb.planned, cb.actual, cb.n
  FROM combined cb
  LEFT JOIN labels l ON l.ckey = cb.ckey
  ORDER BY cb.m, cb.stype, cb.sname, 5, cb.kind DESC, cb.creator;
END;
$$;

NOTIFY pgrst, 'reload schema';
