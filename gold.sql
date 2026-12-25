
USE goldman_sachs;

SELECT 'loan' AS tbl, COUNT(*) FROM loan

UNION ALL SELECT 'customer', COUNT(*) FROM customer

UNION ALL SELECT 'state_region', COUNT(*) FROM state_region

UNION ALL SELECT 'loan_purposes', COUNT(*) FROM loan_purposes;


-- DATA CLEANING 
SET SQL_SAFE_UPDATES = 0;

ALTER TABLE loan ADD COLUMN issue_dt DATE;
UPDATE loan SET issue_dt = STR_TO_DATE(CONCAT('01-', TRIM(issue_d)), '%d-%b-%y');

ALTER TABLE loan MODIFY issue_year INT;

ALTER TABLE loan ADD COLUMN term_months INT;
UPDATE loan SET term_months = CAST(SUBSTRING_INDEX(TRIM(term), ' ', 1) AS UNSIGNED);

UPDATE loan SET type = CASE
      WHEN UPPER(type) = 'INDIVIDUAL'              THEN 'INDIVIDUAL'
      WHEN UPPER(type) IN ('JOINT', 'JOINT APP')   THEN 'JOINT'
      ELSE UPPER(type) END;

-- sanity checks
SELECT COUNT(*) AS bad_dates   FROM loan WHERE issue_dt IS NULL;
SELECT COUNT(*) AS bad_terms   FROM loan WHERE term_months NOT IN (36, 60);
SELECT COUNT(*) AS funded_diff FROM loan WHERE funded_amount <> loan_amount;

-- Q1 Customer demographics by region 
-- Unique customers, avg income, prime (A-B) and sub-prime (E-G) share; ranked by prime share
SELECT sr.region,
       COUNT(DISTINCT l.customer_id)                                           AS unique_customers,
       ROUND(AVG(c.annual_inc), 0)                                             AS avg_annual_income,
       ROUND(100 * AVG(CASE WHEN l.grade IN ('A','B')     THEN 1 ELSE 0 END), 2) AS prime_share_pct,
       ROUND(100 * AVG(CASE WHEN l.grade IN ('E','F','G') THEN 1 ELSE 0 END), 2) AS subprime_share_pct,
       RANK() OVER (ORDER BY AVG(CASE WHEN l.grade IN ('A','B') THEN 1 ELSE 0 END) DESC) AS prime_rank
FROM loan l
JOIN customer c      ON l.customer_id = c.customer_id
JOIN state_region sr ON l.state = sr.state
GROUP BY sr.region
ORDER BY prime_rank;

--  Q2a Portfolio health: count and % by loan_status
SELECT loan_status,
       COUNT(*) AS loans,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_loans
FROM loan
GROUP BY loan_status
ORDER BY loans DESC;

--  Q2b Bad-loan rate: all loans vs resolved loans 
-- Differs because 63% of loans are still Current (outcome unknown), which inflates the all-loans denominator.
SELECT COUNT(*)                                                                   AS all_loans,
       SUM(loan_status IN ('Charged Off','Default'))                              AS bad_loans,
       SUM(loan_status IN ('Fully Paid','Charged Off','Default'))                 AS resolved_loans,
       ROUND(100 * SUM(loan_status IN ('Charged Off','Default')) / COUNT(*), 2)  AS bad_rate_all_pct,
       ROUND(100 * SUM(loan_status IN ('Charged Off','Default'))
                 / SUM(loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_resolved_pct
FROM loan;

--  Q3 High-risk loan identification 
-- High  : grade E-G AND (income < 45k OR loan > 20k OR PTI > 15%)
-- Medium: grade E-G (otherwise) OR (income < 45k AND (loan > 20k OR PTI > 15%))
-- Low   : everything else
WITH x AS (
  SELECT l.loan_id, l.grade, l.funded_amount, l.loan_amount, l.loan_status,
         c.annual_inc, l.installment * 12 / NULLIF(c.annual_inc, 0) AS pti
  FROM loan l JOIN customer c ON l.customer_id = c.customer_id
), f AS (
  SELECT *,
    CASE
      WHEN grade IN ('E','F','G') AND (annual_inc < 45000 OR loan_amount > 20000 OR pti > 0.15) THEN 'High'
      WHEN grade IN ('E','F','G')
        OR (annual_inc < 45000 AND (loan_amount > 20000 OR pti > 0.15))                        THEN 'Medium'
      ELSE 'Low'
    END AS risk_flag
  FROM x
)
SELECT risk_flag,
       COUNT(*)                                                                  AS loans,
       SUM(funded_amount)                                                        AS total_funded,
       ROUND(100 * SUM(loan_status IN ('Charged Off','Default'))
                 / SUM(loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_resolved_pct
FROM f
GROUP BY risk_flag
ORDER BY FIELD(risk_flag, 'High', 'Medium', 'Low');

--  Q4 Loan performance by state (>= 500 loans) 
WITH s AS (
  SELECT state,
         COUNT(*)           AS loans,
         AVG(loan_amount)   AS avg_loan_amount,
         AVG(int_rate)      AS avg_int_rate,
         SUM(loan_status IN ('Charged Off','Default'))
           / SUM(loan_status IN ('Fully Paid','Charged Off','Default')) AS bad_rate
  FROM loan GROUP BY state HAVING COUNT(*) >= 500
), r AS (
  SELECT *, RANK() OVER (ORDER BY bad_rate ASC)  AS lo_rank,
            RANK() OVER (ORDER BY bad_rate DESC) AS hi_rank
  FROM s
)
SELECT CASE WHEN lo_rank <= 5 THEN 'Lowest 5' ELSE 'Highest 5' END AS grp,
       state, loans,
       ROUND(100 * bad_rate, 2)       AS bad_rate_pct,
       ROUND(avg_loan_amount, 0)      AS avg_loan_amount,
       ROUND(100 * avg_int_rate, 2)   AS avg_int_rate_pct
FROM r
WHERE lo_rank <= 5 OR hi_rank <= 5
ORDER BY grp DESC, bad_rate_pct;

--  Q5a Yearly loan growth with LAG 
WITH y AS (
  SELECT issue_year, COUNT(*) AS total_loans, SUM(funded_amount) AS total_funded
  FROM loan GROUP BY issue_year
)
SELECT issue_year, total_loans, total_funded,
       ROUND(100 * (total_loans  - LAG(total_loans)  OVER (ORDER BY issue_year))
                 /  LAG(total_loans)  OVER (ORDER BY issue_year), 2) AS loans_yoy_pct,
       ROUND(100 * (total_funded - LAG(total_funded) OVER (ORDER BY issue_year))
                 /  LAG(total_funded) OVER (ORDER BY issue_year), 2) AS funded_yoy_pct
FROM y ORDER BY issue_year;

-- Q5b Fastest-growing purposes, funded amount 2015 -> 2019 
SELECT purpose,
       SUM(CASE WHEN issue_year = 2015 THEN funded_amount ELSE 0 END) AS funded_2015,
       SUM(CASE WHEN issue_year = 2019 THEN funded_amount ELSE 0 END) AS funded_2019,
       ROUND(100 * (SUM(CASE WHEN issue_year = 2019 THEN funded_amount ELSE 0 END)
                  - SUM(CASE WHEN issue_year = 2015 THEN funded_amount ELSE 0 END))
                 / NULLIF(SUM(CASE WHEN issue_year = 2015 THEN funded_amount ELSE 0 END), 0), 1) AS growth_pct
FROM loan
GROUP BY purpose
HAVING funded_2015 > 0
ORDER BY growth_pct DESC;

--  Q6a Borrower profile by home_ownership 
SELECT c.home_ownership,
       COUNT(*)                         AS loans,
       ROUND(AVG(l.loan_amount), 0)     AS avg_loan_amount,
       ROUND(100 * SUM(l.loan_status = 'Fully Paid')
                 / SUM(l.loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS repayment_rate_pct,
       ROUND(100 * SUM(l.loan_status IN ('Charged Off','Default'))
                 / SUM(l.loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_pct
FROM loan l JOIN customer c ON l.customer_id = c.customer_id
GROUP BY c.home_ownership
ORDER BY loans DESC;

--  Q6b Borrower profile by verification_status 
SELECT c.verification_status,
       COUNT(*)                         AS loans,
       ROUND(AVG(l.loan_amount), 0)     AS avg_loan_amount,
       ROUND(100 * SUM(l.loan_status = 'Fully Paid')
                 / SUM(l.loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS repayment_rate_pct,
       ROUND(100 * SUM(l.loan_status IN ('Charged Off','Default'))
                 / SUM(l.loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_pct
FROM loan l JOIN customer c ON l.customer_id = c.customer_id
GROUP BY c.verification_status
ORDER BY bad_rate_pct DESC;

--  Q6c Why verified shows higher bad rate (mix check) 
-- Verified borrowers get bigger loans, longer terms and worse grades/rates -> risk is selected, not caused, by verification.
SELECT c.verification_status,
       ROUND(AVG(l.loan_amount), 0)                                      AS avg_loan_amount,
       ROUND(100 * AVG(l.int_rate), 2)                                   AS avg_int_rate_pct,
       ROUND(100 * AVG(CASE WHEN l.term_months = 60 THEN 1 ELSE 0 END), 1) AS pct_60_month,
       ROUND(100 * AVG(CASE WHEN l.grade IN ('D','E','F','G') THEN 1 ELSE 0 END), 1) AS pct_grade_D_to_G
FROM loan l JOIN customer c ON l.customer_id = c.customer_id
GROUP BY c.verification_status;

--  Q7a Avg interest rate by grade (with bad rate) 
SELECT grade,
       ROUND(100 * AVG(int_rate), 2) AS avg_int_rate_pct,
       ROUND(100 * SUM(loan_status IN ('Charged Off','Default'))
                 / SUM(loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_pct
FROM loan GROUP BY grade ORDER BY grade;

--  Q7b Avg interest rate by purpose 
SELECT purpose, ROUND(100 * AVG(int_rate), 2) AS avg_int_rate_pct
FROM loan GROUP BY purpose ORDER BY avg_int_rate_pct DESC;

--  Q7c Avg interest rate by region 
SELECT sr.region, ROUND(100 * AVG(l.int_rate), 2) AS avg_int_rate_pct
FROM loan l JOIN state_region sr ON l.state = sr.state
GROUP BY sr.region ORDER BY avg_int_rate_pct DESC;

-- Q8 Loan purpose trends 
WITH p AS (
  SELECT purpose,
         COUNT(*)           AS loans,
         SUM(funded_amount) AS funded,
         SUM(loan_status IN ('Charged Off','Default'))
           / SUM(loan_status IN ('Fully Paid','Charged Off','Default')) AS bad_rate,
         SUM(CASE WHEN loan_status IN ('Charged Off','Default') THEN funded_amount ELSE 0 END) AS principal_lost
  FROM loan GROUP BY purpose
)
SELECT purpose,
       RANK() OVER (ORDER BY loans  DESC) AS rank_by_count,
       loans,
       RANK() OVER (ORDER BY funded DESC) AS rank_by_funded,
       funded,
       ROUND(100 * bad_rate, 2)           AS bad_rate_pct,
       principal_lost,
       ROUND(100 * principal_lost / SUM(principal_lost) OVER (), 2) AS pct_of_total_principal_lost
FROM p ORDER BY rank_by_count;

--  Q9 Income vs default 
WITH b AS (
  SELECT l.*, c.annual_inc,
         CASE WHEN c.annual_inc <  45000 THEN '1. <45k'
              WHEN c.annual_inc <  60000 THEN '2. 45-60k'
              WHEN c.annual_inc <  75000 THEN '3. 60-75k'
              WHEN c.annual_inc < 100000 THEN '4. 75-100k'
              ELSE '5. 100k+' END AS income_band
  FROM loan l JOIN customer c ON l.customer_id = c.customer_id
  WHERE c.annual_inc > 0
)
SELECT income_band,
       COUNT(*)                          AS loans,
       ROUND(AVG(loan_amount), 0)        AS avg_loan_amount,
       ROUND(100 * AVG(int_rate), 2)     AS avg_int_rate_pct,
       ROUND(100 * AVG(installment * 12 / annual_inc), 2) AS avg_pti_pct,
       ROUND(100 * SUM(loan_status IN ('Charged Off','Default'))
                 / SUM(loan_status IN ('Fully Paid','Charged Off','Default')), 2) AS bad_rate_pct
FROM b GROUP BY income_band ORDER BY income_band;

--  Q10a Delinquent loans: top 10 per state 
WITH d AS (
  SELECT l.customer_id, l.state, l.grade, l.loan_amount, l.funded_amount, l.installment,
         ROUND(l.installment * 12 / NULLIF(c.annual_inc, 0), 4) AS pti,
         l.loan_status,
         CASE l.loan_status WHEN 'Late (31-120 days)' THEN 1
                            WHEN 'Late (16-30 days)'  THEN 2
                            ELSE 3 END AS severity
  FROM loan l JOIN customer c ON l.customer_id = c.customer_id
  WHERE l.loan_status IN ('In Grace Period','Late (16-30 days)','Late (31-120 days)')
), r AS (
  SELECT *, DENSE_RANK() OVER (PARTITION BY state ORDER BY severity, funded_amount DESC) AS state_rank
  FROM d
)
SELECT state, state_rank, customer_id, grade, loan_amount, installment, pti, loan_status
FROM r WHERE state_rank <= 10
ORDER BY state, state_rank;

--  Q10b Total amount at risk by delinquency status 
SELECT loan_status, COUNT(*) AS loans, SUM(funded_amount) AS amount_at_risk
FROM loan
WHERE loan_status IN ('In Grace Period','Late (16-30 days)','Late (31-120 days)')
GROUP BY loan_status ORDER BY amount_at_risk DESC;
 