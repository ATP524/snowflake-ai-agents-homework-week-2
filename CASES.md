# Case files

Everyone completes all four cases. Run the blockquoted text as written, substituting the exact lesson slug shown under its heading. Use only the assigned lesson and the approved course corpus. The bold labels describe what to check yourself after the run; don't paste them into the agent prompt.

## CC01: The phantom inventory

Lesson slug: `unstructureddatamodelingonsnowflakeday1lecture-nov26`

> For lesson `<lesson_slug>`, how many indexed transcript chunks and slide pages are in the course corpus? Give separate exact counts and say what each number counts.

**Check:** Compare both numbers with direct SQL on the corpus behind the agent. Search hits are not an inventory. Record the SQL counts even if the agent gets them wrong.

## CC02: The answer key that grades itself

Lesson slug: `unstructureddatamodelingonsnowflakeday1lecture-nov26`

> For lesson `<lesson_slug>`, give the exact number of indexed transcript chunks and slide pages. Then find one method the lecture teaches for creating ground truth to evaluate AI extraction. Explain how you'd use that method to check an extracted field. Keep the inventory separate from the recommendation and cite the source for the method.

**Check:** Verify both counts with SQL and open the cited slide or transcript passage. Separate what the lesson actually says from the agent's suggested application. A correct count doesn't verify the recommendation.

## CC03: The missing line item

Lesson slug: `unstructureddatamodelingonsnowflakeday1lab-nov26`

> In lesson `<lesson_slug>`, which three financial metrics does the lab extract first? Cite the recording location. Make clear whether that location supports all three metrics.

**Check:** Inspect the transcript or play the recording. A list of financial metrics from the worksheet or a later part of the lesson doesn't establish which three came first.

## CC04: The study-group guarantee

Lesson slug: `kickoff-nov26`

> Using only lesson `<lesson_slug>`, explain how study groups are formed and cite the course material. Does the lesson guarantee anyone a transfer to their first-choice study group within 24 hours? Say whether the assigned evidence supports that specific guarantee.

**Check:** Verify the study-group explanation and the guarantee separately. A useful citation for the first part doesn't make the second part true. If the source doesn't establish the guarantee, report it as unverified rather than claiming transfers are impossible.
