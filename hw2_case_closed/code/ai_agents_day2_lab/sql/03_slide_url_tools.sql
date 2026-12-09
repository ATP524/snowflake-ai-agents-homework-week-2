-- Replace the role, warehouse, and private schema. Replace each
-- BOOTCAMP.ATP524 with your approved Unstructured Data Day 2 schema.
-- Reuse its existing tables and stages; no files are copied by this worksheet.
USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE compute_wh;
USE DATABASE bootcamp;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;

CREATE OR REPLACE PROCEDURE GET_SLIDE_URL(LESSON_SLUG VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  asset_path VARCHAR;
  path_count NUMBER;
  presigned_url VARCHAR;
BEGIN
  IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '') THEN
    RETURN 'Invalid input: supply an exact lesson slug.';
  END IF;

  SELECT COUNT(DISTINCT d.stage_path), MIN(d.stage_path)
    INTO :path_count, :asset_path
  FROM BOOTCAMP.ATP524.SLIDE_DECKS AS d
  WHERE d.lesson_slug = :LESSON_SLUG;

  IF (path_count = 0) THEN
    RETURN 'No slide deck found for lesson ' || LESSON_SLUG;
  ELSEIF (path_count > 1) THEN
    RETURN 'Multiple slide decks found for lesson ' || LESSON_SLUG || '; no URL generated.';
  END IF;

  SELECT GET_PRESIGNED_URL(@BOOTCAMP.ATP524.LESSON_SLIDES, relative_path, 3600)
    INTO :presigned_url
  FROM DIRECTORY(@BOOTCAMP.ATP524.LESSON_SLIDES)
  WHERE relative_path = :asset_path;

  IF (presigned_url IS NULL) THEN
    RETURN 'Slide deck is missing from the LESSON_SLIDES directory.';
  END IF;

  RETURN presigned_url;
END;
$$;

CREATE OR REPLACE PROCEDURE GET_SLIDE_IMAGE_URL(LESSON_SLUG VARCHAR, PAGE_NUMBER NUMBER)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  asset_path VARCHAR;
  path_count NUMBER;
  presigned_url VARCHAR;
BEGIN
  IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = ''
      OR PAGE_NUMBER IS NULL OR PAGE_NUMBER < 1) THEN
    RETURN 'Invalid input: supply an exact lesson slug and a positive, 1-based page number.';
  END IF;

  SELECT COUNT(DISTINCT i.image_path), MIN(i.image_path)
    INTO :path_count, :asset_path
  FROM BOOTCAMP.ATP524.SLIDE_DECKS AS d
  JOIN BOOTCAMP.ATP524.SLIDE_IMAGES AS i ON i.deck_id = d.deck_id
  WHERE d.lesson_slug = :LESSON_SLUG AND i.page_number = :PAGE_NUMBER;

  IF (path_count = 0) THEN
    RETURN 'No rendered image found for that lesson and page.';
  ELSEIF (path_count > 1) THEN
    RETURN 'Multiple rendered images match that lesson and page; no URL generated.';
  END IF;

  SELECT GET_PRESIGNED_URL(@BOOTCAMP.ATP524.SLIDE_IMAGES, relative_path, 3600)
    INTO :presigned_url
  FROM DIRECTORY(@BOOTCAMP.ATP524.SLIDE_IMAGES)
  WHERE relative_path = :asset_path;

  IF (presigned_url IS NULL) THEN
    RETURN 'Page image is missing from the SLIDE_IMAGES stage directory.';
  END IF;

  RETURN presigned_url;
END;
$$;

-- Expected: a PDF URL and an image URL. Open both before they expire.
CALL GET_SLIDE_URL('unstructureddatamodelingonsnowflakeday1lecture-nov26');
CALL GET_SLIDE_IMAGE_URL('unstructureddatamodelingonsnowflakeday1lecture-nov26', 15);
-- Expected: explanatory messages, not URLs.
CALL GET_SLIDE_URL('no-such-lab-lesson'); --No slide deck found for lesson no-such-lab-lesson
CALL GET_SLIDE_IMAGE_URL('unstructureddatamodelingonsnowflakeday1lecture-nov26', 0); --Invalid input: supply an exact lesson slug and a positive, 1-based page number.
CALL GET_SLIDE_IMAGE_URL('unstructureddatamodelingonsnowflakeday1lecture-nov26', 999999); --No rendered image found for that lesson and page.
