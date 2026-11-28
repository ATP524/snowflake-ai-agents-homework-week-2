-- Replace the example name with the approved SEARCH_CORPUS table used by
-- the Day 2 COUNT_COURSE_ITEMS procedure. Run this worksheet separately.
SET hw_corpus = 'BOOTCAMP.STUDENT_YOUR_NAME.SEARCH_CORPUS';

-- CC01 and CC02 use the same lesson. Each matching corpus row represents
-- one indexed chunk or page. COUNT ignores NULL, so both keys are present
-- even when one source type has no matching rows.
SELECT OBJECT_CONSTRUCT(
    'transcript_chunks', COUNT(CASE WHEN source_type = 'transcript' THEN 1 END),
    'slide_pages', COUNT(CASE WHEN source_type = 'slide' THEN 1 END)
) AS sql_check
FROM IDENTIFIER($hw_corpus)
WHERE lesson_slug = 'unstructureddatamodelingonsnowflakeday1lecture-nov26';

-- If both counts are zero, confirm the corpus and lesson before recording them.
