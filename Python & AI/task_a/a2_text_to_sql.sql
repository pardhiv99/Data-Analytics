-- ======================================================================
-- A2 TEXT-TO-SQL  |  AI-written queries, v1 (schema only) and v2 (schema + definitions + rules)
-- Questions: Q2 portfolio bad-loan rate, Q7 rate vs risk by grade, Q9 income vs default
-- ======================================================================

-- ---------- v1 (schema only) ----------
-- NOTE: reconstructed from the student's MySQL result screenshots (the exact SQL text from the chat was not saved).
-- Each query reproduces the output shown in the v1 screenshots. Replace with the original SQL if you still have it.

-- Q1 v1: portfolio bad-loan rate (correct: resolved base)
SELECT SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END) AS bad_loans,
       SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END) AS resolved_loans,
       ROUND(100.0 * SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END)
             / SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS bad_loan_rate_pct
FROM loan;

-- Q2 v1: interest rate and default rate by grade (ERROR: default_rate counts only status 'Default', not 'Charged Off')
SELECT grade,
       ROUND(100.0 * AVG(int_rate), 2) AS avg_interest_rate_pct,
       ROUND(100.0 * SUM(CASE WHEN loan_status = 'Default' THEN 1 ELSE 0 END)
             / SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS default_rate_pct
FROM loan
GROUP BY grade ORDER BY grade;

-- Q3 v1: income vs default (ERROR: three invented bands; default rate counts only status 'Default')
SELECT CASE WHEN c.annual_inc < 40000 THEN 'Low'
            WHEN c.annual_inc <= 80000 THEN 'Middle'
            ELSE 'High' END AS income_band,
       COUNT(*) AS loan_count,
       ROUND(AVG(l.loan_amount), 2) AS avg_loan_amount,
       ROUND(100.0 * AVG(l.int_rate), 2) AS avg_interest_rate_pct,
       ROUND(100.0 * AVG(l.installment * 12 / NULLIF(c.annual_inc, 0)), 2) AS avg_pti_pct,
       ROUND(100.0 * SUM(CASE WHEN l.loan_status = 'Default' THEN 1 ELSE 0 END)
             / SUM(CASE WHEN l.loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS default_rate_pct
FROM loan l JOIN customer c ON l.customer_id = c.customer_id
GROUP BY income_band;

-- ---------- v2 (schema + definitions + rules): corrected SQL ----------
-- Q2 v2
SELECT COUNT(*) AS total_loans,
       SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END) AS bad_loans,
       SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END) AS resolved_loans,
       ROUND(100.0 * SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END) / COUNT(*), 2) AS bad_rate_all_pct,
       ROUND(100.0 * SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END)
             / SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS bad_rate_resolved_pct
FROM loan;

-- Q7 v2
SELECT grade,
       ROUND(100.0 * AVG(int_rate), 2) AS avg_int_rate_pct,
       ROUND(100.0 * SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END)
             / SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS bad_rate_resolved_pct
FROM loan
GROUP BY grade ORDER BY grade;

-- Q9 v2
WITH b AS (
  SELECT l.*, c.annual_inc,
         CASE WHEN c.annual_inc <  45000 THEN '1. <45k'
              WHEN c.annual_inc <  60000 THEN '2. 45-60k'
              WHEN c.annual_inc <  75000 THEN '3. 60-75k'
              WHEN c.annual_inc < 100000 THEN '4. 75-100k'
              ELSE '5. 100k+' END AS income_band
  FROM loan l JOIN customer c ON l.customer_id = c.customer_id
  WHERE c.annual_inc > 0)
SELECT income_band, COUNT(*) AS loans,
       ROUND(AVG(loan_amount), 0) AS avg_loan_amount,
       ROUND(100.0 * AVG(int_rate), 2) AS avg_int_rate_pct,
       ROUND(100.0 * AVG(installment * 12 / annual_inc), 2) AS avg_pti_pct,
       ROUND(100.0 * SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN 1 ELSE 0 END)
             / SUM(CASE WHEN loan_status IN ('Fully Paid','Charged Off','Default') THEN 1 ELSE 0 END), 2) AS bad_rate_resolved_pct
FROM b GROUP BY income_band ORDER BY income_band;
