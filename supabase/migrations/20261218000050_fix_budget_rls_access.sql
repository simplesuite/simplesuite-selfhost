-- Fix budget access policies on sections and transactions.
--
-- Problem (00000000000001_simplebudget_schema.sql):
--   The "shared" branch of both policies, and both branches of the sections policy,
--   compare a column with itself inside the subquery, for example
--       WHERE shared."budgetID" = shared."budgetID"
--       WHERE sections."budgetID" = sections."budgetID"
--   That is always true, so the subquery returns every row and the check collapses to
--   "is the caller a shared-to user of ANY budget" or "does the caller own ANY budget".
--   Effect:
--     * transactions: a user who has been shared any budget can read and write every
--       budget's transactions
--     * sections: a user who owns or has been shared any budget can read and write every
--       budget's sections
--   The categories policy is correlated correctly and is left as it is.
--
-- Fix: a section or transaction is accessible when the caller owns its budget or the
-- budget is shared with the caller, compared against that row's own budgetID.
--
-- The existing policies are dropped by looking them up in pg_policies rather than by name,
-- so a database whose policy names differ (for example one created by hand) does not keep
-- the old permissive policy. Permissive policies combine with OR, so a leftover would
-- keep the hole open. Only policies on public.sections and public.transactions are touched.
--
-- Idempotent: safe to run more than once.

DO $$
DECLARE
  p record;
BEGIN
  FOR p IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public' AND tablename IN ('sections', 'transactions')
  LOOP
    EXECUTE format('DROP POLICY %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
  END LOOP;
END
$$;

CREATE POLICY "ALL - budget owner or shared user"
  ON public.sections FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.budgets b
      WHERE b."recordID" = sections."budgetID" AND b."creatorID" = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.shared s
      WHERE s."budgetID" = sections."budgetID" AND s."sharedToID" = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.budgets b
      WHERE b."recordID" = sections."budgetID" AND b."creatorID" = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.shared s
      WHERE s."budgetID" = sections."budgetID" AND s."sharedToID" = auth.uid()
    )
  );

CREATE POLICY "ALL - budget owner or shared user"
  ON public.transactions FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.budgets b
      WHERE b."recordID" = transactions."budgetID" AND b."creatorID" = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.shared s
      WHERE s."budgetID" = transactions."budgetID" AND s."sharedToID" = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.budgets b
      WHERE b."recordID" = transactions."budgetID" AND b."creatorID" = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.shared s
      WHERE s."budgetID" = transactions."budgetID" AND s."sharedToID" = auth.uid()
    )
  );

NOTIFY pgrst, 'reload schema';
