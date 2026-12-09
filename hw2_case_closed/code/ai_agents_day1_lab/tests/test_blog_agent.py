import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "python"))

from blog_agent import BlogAgent, COLUMNS, PLAN, SnowflakeBackend, WRITE


SOURCE = {
    "source_id": "deck:p13",
    "source_type": "slide",
    "citation": "Unstructured Data Modeling, w1d1.pdf page 13 of 33",
    "search_text": "Use LAYOUT when the structure of a PDF matters.",
}


class BlogAgentTests(unittest.TestCase):
    def setUp(self):
        self.backend = Mock()
        self.backend.search.return_value = [SOURCE]
        self.agent = BlogAgent(self.backend, top_k=4, source_type="slide")

    def test_follow_up_rewrites_query_and_resolves_citations(self):
        self.backend.complete.side_effect = [
            "Try a pitch about PDF layout [1].",
            "AI_PARSE_DOCUMENT PDF layout for beginners",
            "# A beginner's guide to PDF layout\n\nPreserve document structure [1].",
        ]
        self.agent.ask("Pitch a post about PDF parsing")
        self.backend.search.assert_called_once_with("Pitch a post about PDF parsing", 4, "slide")
        draft = self.agent.ask("Make that idea beginner-friendly")
        self.backend.search.assert_called_with("AI_PARSE_DOCUMENT PDF layout for beginners", 4, "slide")
        plan, _ = self.backend.complete.call_args_list[1].args
        self.assertEqual(json.loads(plan.removeprefix(PLAN))["history"][0]["user"],
                         "Pitch a post about PDF parsing")
        write, _ = self.backend.complete.call_args.args
        self.assertEqual(json.loads(write.removeprefix(WRITE))["excerpts"][0]["text"],
                         SOURCE["search_text"])
        self.assertIn(f"## Sources\n\n- [1] {SOURCE['citation']} (`deck:p13`)", draft)

    def test_unrecognized_citation_gets_a_warning(self):
        self.backend.complete.return_value = "This needs checking [7]."
        draft = self.agent.ask("Pitch a post")
        self.assertIn("Check unverified citation numbers: 7.", draft)
        self.assertNotIn("## Sources", draft)

    def test_empty_search_does_not_draft_or_save(self):
        self.backend.search.return_value = []
        self.assertIn("No course excerpts matched", self.agent.ask("Pitch a post"))
        self.backend.complete.assert_not_called()
        self.assertIsNone(self.agent.latest)

    def test_save_uses_a_local_slug_and_never_overwrites(self):
        self.backend.complete.return_value = "# PDF layout\n\nUse LAYOUT [1]."
        draft = self.agent.ask("Draft the pitch")
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "candidates"
            path = self.agent.save("../PDF Layout", output)
            self.assertEqual(path, output / "pdf-layout.md")
            self.assertEqual(path.read_text(encoding="utf-8"), draft + "\n")
            with self.assertRaises(FileExistsError):
                self.agent.save("PDF Layout", output)


class SnowflakeBackendTests(unittest.TestCase):
    def test_search_and_completion_use_the_expected_arguments(self):
        service = Mock()
        service.search.return_value = SimpleNamespace(
            to_json=lambda: json.dumps({"results": [{k.upper(): v for k, v in SOURCE.items()}]})
        )
        session = Mock()
        session.sql.return_value.collect.return_value = [("  draft  ",)]
        backend = SnowflakeBackend(session, service, "example-model")

        self.assertEqual(backend.search("PDF", 3, "slide"), [SOURCE])
        service.search.assert_called_once_with(
            query="PDF", columns=COLUMNS, limit=3, filter={"@eq": {"source_type": "slide"}}
        )
        self.assertEqual(backend.complete("write a draft", 200), "draft")
        sql, = session.sql.call_args.args
        self.assertIn("AI_COMPLETE(", sql)
        self.assertEqual(session.sql.call_args.kwargs["params"][-1], "write a draft")


if __name__ == "__main__":
    unittest.main()
