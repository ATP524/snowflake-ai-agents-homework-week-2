-- @@ LAB: LATEST_API_RESPONSES
create or replace view <%DATABASE%>.<%LAB_SCHEMA%>.LATEST_API_RESPONSES(
	RUN_ID,
	ENDPOINT,
	FETCHED_AT,
	PAYLOAD
) as
SELECT *
FROM api_responses
QUALIFY ROW_NUMBER() OVER (PARTITION BY endpoint ORDER BY fetched_at DESC) = 1;

-- @@ LAB: LESSONS
create or replace view <%DATABASE%>.<%LAB_SCHEMA%>.LESSONS(
	LESSON_ID,
	SLUG,
	TITLE,
	DESCRIPTION,
	PROGRAM_ID,
	MODULE_ID,
	MODULE_NAME,
	SORT_ORDER,
	HAS_SLIDES,
	DURATION_SECONDS,
	DATE_RECORDED
) as
SELECT l.value:lesson_id::NUMBER          AS lesson_id,
       l.value:slug::VARCHAR              AS slug,
       l.value:title::VARCHAR             AS title,
       l.value:description::VARCHAR       AS description,
       l.value:program_id::NUMBER         AS program_id,
       l.value:module_id::NUMBER          AS module_id,
       TRIM(l.value:module_name::VARCHAR) AS module_name,
       l.value:sort_order::NUMBER         AS sort_order,
       l.value:has_slides::BOOLEAN        AS has_slides,
       l.value:duration_seconds::NUMBER   AS duration_seconds,
       l.value:date_recorded::VARCHAR     AS date_recorded
FROM latest_api_responses r,
     LATERAL FLATTEN(INPUT => r.payload:lessons) l
WHERE r.endpoint = '/api/v1/lesson';

-- @@ PRIVATE: HW_REQUIRED_CASES
create or replace view <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES(
	CASE_ID,
	LESSON_SLUG
) as
SELECT column1::VARCHAR AS case_id, column2::VARCHAR AS lesson_slug
FROM VALUES
    ('CC01', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC02', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC03', 'unstructureddatamodelingonsnowflakeday1lab-nov26'),
    ('CC04', 'kickoff-nov26');
