SELECT * FROM jobs_analysis_db.jobs_data;

SELECT COUNT(*) FROM jobs_data;

SELECT COUNT(*) FROM jobs_data
WHERE salary_max IS NOT NULL;

SELECT 
	ROUND((SELECT COUNT(*) FROM jobs_data WHERE salary_max IS NOT NULL) / COUNT(*) * 100, 2) AS jobs_prct_with_salary
FROM jobs_data;

-- Q. Which cities are the biggest hiring hubs right now, regardless of salary?

-- Q.
SELECT 
	title, count(job_id) as demand_per_title
FROM jobs_data
GROUP BY title
ORDER BY demand_per_title desc
LIMIT 10;

-- Q. 
SELECT 
    COUNT(*) as total_jobs,
    COUNT(DISTINCT company) as unique_companies,
    COUNT(DISTINCT city) as unique_cities,
    COUNT(DISTINCT search_category) as unique_categories,
    COUNT(DISTINCT job_level) as unique_levels,
    
    -- Salary data completeness
    COUNT(salary_min) as jobs_with_salary,
    ROUND(100.0 * COUNT(salary_min) / COUNT(*), 2) as salary_coverage_pct,
    
    -- Remote work distribution
    SUM(CASE WHEN is_remote = TRUE THEN 1 ELSE 0 END) as remote_jobs,
    ROUND(100.0 * SUM(CASE WHEN is_remote = TRUE THEN 1 ELSE 0 END) / COUNT(*), 2) as remote_pct,
    
    -- Temporal coverage
    MIN(posted_date) as earliest_posting,
    MAX(posted_date) as latest_posting
FROM jobs_data;


-- Q. Distribution Analysis by Key Dimensions
SELECT 
    'Job Level' as dimension,
    job_level as category,
    COUNT(*) as count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as percentage
FROM jobs_data
WHERE job_level IS NOT NULL
GROUP BY job_level

UNION ALL

SELECT 
    'Contract Type' as dimension,
    contract_type as category,
    COUNT(*) as count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as percentage
FROM jobs_data
WHERE contract_type IS NOT NULL
GROUP BY contract_type

UNION ALL

SELECT 
    'Search Category' as dimension,
    search_category as category,
    COUNT(*) as count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as percentage
FROM jobs_data
WHERE search_category IS NOT NULL
GROUP BY search_category

ORDER BY dimension, count DESC;


-- Q.
WITH city_salary_stats AS (
    SELECT 
        city,
        COUNT(*) as total_jobs,
        COUNT(salary_max) as jobs_with_salary,
        ROUND(AVG((salary_min + salary_max) / 2.0), 0) as avg_salary,
        COUNT(DISTINCT company) as unique_employers,
        SUM(CASE WHEN is_remote THEN 1 ELSE 0 END) as remote_jobs
    FROM jobs_data
    GROUP BY city
    HAVING COUNT(*) >= 10  -- Filter for cities with meaningful sample size
)
SELECT 
    city,
    total_jobs,
    jobs_with_salary,
    unique_employers,
    avg_salary,
    remote_jobs,
    ROUND(100.0 * remote_jobs / total_jobs, 2) as remote_job_pct,
    RANK() OVER (ORDER BY total_jobs DESC) as job_volume_rank
FROM city_salary_stats
ORDER BY total_jobs DESC 
LIMIT 10;


-- Q. Identify top skills requested across all jobs
WITH skills_expanded AS (
    SELECT 
        j.job_id,
        j.job_level,
        j.salary_min,
        j.salary_max,
        (j.salary_min + j.salary_max) / 2.0 AS avg_salary,
        j.is_remote,
        jt.skill
    FROM jobs_data j
    JOIN JSON_TABLE(
        j.skills_json, 
        "$[*]" COLUMNS(skill VARCHAR(255) PATH "$")
    ) AS jt
    WHERE JSON_LENGTH(j.skills_json) > 0
),
-- Calculate Median using Window Functions
skill_salaries AS (
    SELECT 
        skill, 
        avg_salary,
        ROW_NUMBER() OVER (PARTITION BY skill ORDER BY avg_salary) AS rn,
        COUNT(*) OVER (PARTITION BY skill) AS cnt
    FROM skills_expanded
    WHERE avg_salary IS NOT NULL
),
skill_medians AS (
    SELECT 
        skill, 
        AVG(avg_salary) AS median_salary_for_skill
    FROM skill_salaries
    WHERE rn IN (FLOOR((cnt + 1) / 2), CEIL((cnt + 1) / 2))
    GROUP BY skill
)
SELECT 
    se.skill,
    COUNT(*) AS job_mentions,
    -- Salary correlation
    COUNT(CASE WHEN se.avg_salary IS NOT NULL THEN 1 END) AS jobs_with_salary,
    ROUND(AVG(se.avg_salary), 0) AS avg_salary_for_skill
FROM skills_expanded se
LEFT JOIN skill_medians sm ON se.skill = sm.skill
GROUP BY se.skill, sm.median_salary_for_skill
HAVING COUNT(*) >= 50
ORDER BY job_mentions DESC
LIMIT 30;


-- Q. Skill combination that pay most
WITH skills_expanded AS (
    SELECT 
        j.job_id,
        (j.salary_min + j.salary_max) / 2.0 AS avg_salary,
        jt.skill
    FROM jobs_data j
    JOIN JSON_TABLE(
        j.skills_json, 
        "$[*]" COLUMNS(skill VARCHAR(255) PATH "$")
    ) AS jt
    WHERE j.skills_json IS NOT NULL 
      AND j.salary_min IS NOT NULL
      AND j.skill_count >= 2
),
skill_pairs_ranked AS (
    -- Self-join to form pairs, plus Window Functions to prepare for Median
    SELECT 
        s1.skill AS skill_1,
        s2.skill AS skill_2,
        s1.avg_salary,
        -- Assign a rank to every salary within this specific pair (1, 2, 3...)
        ROW_NUMBER() OVER (PARTITION BY s1.skill, s2.skill ORDER BY s1.avg_salary) AS rn,
        -- Count total jobs for this pair to know where the "middle" is
        COUNT(*) OVER (PARTITION BY s1.skill, s2.skill) AS total_count
    FROM skills_expanded s1
    JOIN skills_expanded s2 
        ON s1.job_id = s2.job_id 
        AND s1.skill < s2.skill  -- Avoid duplicates (A-B vs B-A)
    WHERE s1.avg_salary IS NOT NULL
)
SELECT 
    skill_1,
    skill_2,
    MAX(total_count) AS jobs_with_both,
    ROUND(AVG(avg_salary), 0) AS avg_salary
 FROM skill_pairs_ranked 
GROUP BY skill_1, skill_2
HAVING jobs_with_both >= 15
ORDER BY avg_salary DESC
LIMIT 30;  
