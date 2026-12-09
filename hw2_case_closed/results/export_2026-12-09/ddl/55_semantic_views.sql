-- @@ LAB: COURSE_CORPUS_METRICS
create or replace semantic view <%DATABASE%>.<%LAB_SCHEMA%>.COURSE_CORPUS_METRICS
	tables (
		CORPUS as <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS comment='One row per transcript chunk, slide page, or FAQ entry.'
	)
	dimensions (
		CORPUS.SOURCE_TYPE as source_type comment='Type of corpus item: transcript, slide, or faq.',
		CORPUS.LESSON_SLUG as lesson_slug comment='Exact course lesson slug. Academy FAQs have no lesson slug.'
	)
	metrics (
		CORPUS.INDEXED_ITEM_COUNT as COUNT(*) comment='Number of corpus rows, not distinct lessons, recordings, or slide decks.'
	)
	comment='Counts course corpus items. It does not cover index freshness, retrieval quality, or lecture claims.';
