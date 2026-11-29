-- Run in the authorized US BigQuery Sandbox.
WITH
  sessions AS (
    SELECT * FROM `our-truth-494618-b1.ga4_sample_mart_v1.v_session_activity`
  ),
  daily AS (
    SELECT * FROM `our-truth-494618-b1.ga4_sample_mart_v1.v_daily_kpis`
  ),
  funnel AS (
    SELECT * FROM `our-truth-494618-b1.ga4_sample_mart_v1.v_ecommerce_funnel`
  ),
  validation_groups AS (
    SELECT
      scope,
      COUNT(*) AS sessions,
      COUNTIF(has_purchase) AS purchasing_sessions,
      SAFE_DIVIDE(COUNTIF(has_purchase), COUNT(*)) AS rate
    FROM sessions
    CROSS JOIN UNNEST([
      IF(session_date BETWEEN DATE '2020-12-01' AND DATE '2020-12-31', 'December', NULL),
      IF(device_category = 'mobile', 'Mobile', NULL),
      IF(first_user_medium = 'organic', 'Organic', NULL),
      IF(device_category = 'mobile' AND first_user_medium = 'organic', 'Mobile + Organic', NULL)
    ]) AS scope
    WHERE scope IS NOT NULL
    GROUP BY scope
  )
SELECT
  (SELECT AS STRUCT
    COUNT(*) AS days, MIN(event_date) AS first_date, MAX(event_date) AS last_date,
    SUM(total_events) AS events, SUM(page_views) AS page_views,
    SUM(purchase_events) AS purchases
   FROM daily) AS daily,
  (SELECT AS STRUCT
    COUNT(*) AS sessions, COUNT(DISTINCT session_key) AS unique_keys,
    COUNTIF(has_purchase) AS purchasing_sessions,
    SAFE_DIVIDE(COUNTIF(has_purchase), COUNT(*)) AS purchase_rate,
    SUM(event_count) AS events, SUM(page_view_count) AS page_views,
    SUM(purchase_events) AS purchase_events, COUNTIF(landing_page IS NULL) AS missing_landing
   FROM sessions) AS session_totals,
  (SELECT ARRAY_AGG(g ORDER BY scope) FROM validation_groups AS g) AS filter_tests,
  (SELECT ARRAY_AGG(f ORDER BY stage_order) FROM funnel AS f) AS funnel;

-- Landing page and country validation using the same session grain.
-- Check the three leading labels and retain missing or obfuscated labels.
WITH segments AS (
  SELECT population, dimension, label, COUNT(*) AS sessions
  FROM `our-truth-494618-b1.ga4_sample_mart_v1.v_session_activity`
  CROSS JOIN UNNEST([
    STRUCT('Landing page' AS dimension, COALESCE(landing_page, '(missing)') AS label),
    STRUCT('Country' AS dimension, COALESCE(country, '(missing)') AS label)
  ])
  CROSS JOIN UNNEST(IF(
    session_date BETWEEN DATE '2020-12-01' AND DATE '2020-12-31',
    ['Full', 'December'], ['Full']
  )) AS population
  GROUP BY 1, 2, 3
),
ranked AS (
  SELECT *,
    ROW_NUMBER() OVER (PARTITION BY population, dimension ORDER BY sessions DESC, label) AS rank,
    SUM(sessions) OVER (PARTITION BY population, dimension) AS scoped_total
  FROM segments
)
SELECT * EXCEPT(rank)
FROM ranked
WHERE rank <= 3 OR label IN ('(missing)', '(not set)')
ORDER BY population, dimension, rank;

-- Purchase reconciliation for selected landing pages and countries.
WITH grouped AS (SELECT population, dimension, label, COUNT(*) AS sessions, COUNTIF(has_purchase) AS purchasing_sessions, ROUND(100 * SAFE_DIVIDE(COUNTIF(has_purchase), COUNT(*)), 2) AS rate_percent FROM `our-truth-494618-b1.ga4_sample_mart_v1.v_session_activity` CROSS JOIN UNNEST([STRUCT('Landing page' AS dimension, COALESCE(landing_page,'(missing)') AS label), STRUCT('Country' AS dimension, COALESCE(country,'(missing)') AS label)]) CROSS JOIN UNNEST(IF(session_date BETWEEN DATE '2020-12-01' AND DATE '2020-12-31',['Full','December'],['Full'])) AS population GROUP BY 1,2,3) SELECT FORMAT('%s | %s | %s | %d | %d | %.2f%%', population, dimension, label, sessions, purchasing_sessions, rate_percent) AS reconciliation FROM grouped WHERE label IN ('United States','India','Canada','https://shop.googlemerchandisestore.com/','https://shop.googlemerchandisestore.com/Google+Redesign/Apparel','https://googlemerchandisestore.com/','(missing)') ORDER BY population, dimension, sessions DESC;
