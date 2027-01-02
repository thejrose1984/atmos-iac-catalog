"""Offline REST snapshots for the local review checklist."""

import runpy
import unittest
from pathlib import Path
from unittest.mock import Mock

review = runpy.run_path(str(Path(__file__).with_name("review-evidence.py")))
SHA = "4a1ab7d3f0a82596622cc971e5ad7e3608fa493d"


class Evidence(unittest.TestCase):
    def setUp(self):
        self.pr = dict(head=dict(sha=SHA, repo=dict(full_name=review["REPO"])),
                       base=dict(sha="b"*40), user=dict(login="owner"),
                       draft=False, state="open")
        self.runs = [
            dict(name=name, head_sha=SHA, app=dict(slug=app), status="completed",
                 conclusion="success", output=dict(title="", summary=summary))
            for name, app, summary in [
                ("lint", "github-actions", ""),
                ("engines-passed", "github-actions", ""),
                ("run-trivy", "github-actions", ""),
                ("review-pr", "github-actions", ""),
                ("CodeRabbit", "coderabbitai", "Result: Success - Review completed"),
                ("CodeQL", "github-advanced-security", "")]]

    def render(self, after=None, total=6):
        read = Mock(side_effect=[self.pr, dict(check_runs=self.runs, total_count=total),
                                 after or self.pr])
        text = review["report"]("58", read)
        self.assertEqual(read.call_args_list[1].args[0], f"commits/{SHA}/check-runs?per_page=100")
        return text

    def test_dependabot_58(self):
        self.pr["user"]["login"] = "dependabot[bot]"
        self.runs[3]["conclusion"] = self.runs[4]["conclusion"] = "skipped"
        self.runs[5].update(conclusion="neutral", output=dict(
            title="1 configuration not found", summary="/language:actions"))
        text = self.render()
        for signal in (SHA, "review-pr skipped", "CodeRabbit skipped",
                       "Actions comparison missing", "Fallback"):
            self.assertIn(signal, text)
        self.assertNotIn("HOLD", text)

    def test_open_reopen_and_ready(self):
        self.assertNotIn("HOLD", self.render())
        self.pr["draft"] = True
        self.runs[3]["conclusion"] = "skipped"
        self.assertIn("HOLD", self.render())
        self.pr["draft"] = False
        self.assertIn("review-pr skipped — HOLD", self.render())
        self.pr["user"]["login"] = "atmos-iac-catalog[bot]"
        self.assertIn("review-pr skipped — HOLD", self.render())

    def test_fork(self):
        self.pr["head"]["repo"]["full_name"] = "other/repo"
        self.assertIn("review-pr success — HOLD", self.render())
        self.runs[3]["conclusion"] = "skipped"
        self.assertIn("Fallback", self.render())

    def test_stale_or_wrong_source(self):
        self.runs[3]["head_sha"] = "a"*40
        self.runs[4]["app"]["slug"] = "other"
        self.assertIn("review-pr missing — HOLD", self.render())
        self.assertIn("CodeRabbit missing", self.render())

    def test_incomplete(self):
        self.runs[3]["status"] = "queued"
        self.runs[4]["output"]["summary"] = "Rate limit exceeded"
        self.runs[5]["conclusion"] = "neutral"
        text = self.render()
        for signal in ("pending — HOLD", "CodeRabbit limited", "CodeQL neutral", "Fallback"):
            self.assertIn(signal, text)

    def test_refresh(self):
        for key in ("base", "head"):
            with self.assertRaises(ValueError):
                self.render({**self.pr, key: {**self.pr[key], "sha": "c"*40}})
        with self.assertRaises(ValueError):
            self.render(total=101)


if __name__ == "__main__":
    unittest.main()
