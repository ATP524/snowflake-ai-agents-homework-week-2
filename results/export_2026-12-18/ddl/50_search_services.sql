-- @@ LAB: COURSE_SEARCH (source rows at export: 1183)
CREATE OR REPLACE CORTEX SEARCH SERVICE COURSE_SEARCH
    ON SEARCH_TEXT
    ATTRIBUTES SOURCE_TYPE,LESSON_SLUG
    WAREHOUSE = <%WAREHOUSE%>
    TARGET_LAG = '1 day'
    EMBEDDING_MODEL = 'snowflake-arctic-embed-l-v2.0'
AS
SELECT source_id, source_type, lesson_slug, lesson_title, citation, search_text
FROM search_corpus;
