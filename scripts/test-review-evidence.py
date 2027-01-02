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

        self.workflows = [
            dict(path=f".github/workflows/{name}.yml", head_sha=SHA,
                 event="pull_request", workflow_id=i, run_number=1,
                 id=100+i, check_suite_id=i, pull_requests=[dict(number=58)],
                 status="completed")
            for i, name in enumerate(("validate", "scan", "ai"))]
        for run, suite in zip(self.runs, (0, 0, 1, 2)):
            run["check_suite"] = dict(id=suite)

    def repeat(self):
        self.workflows.insert(0, dict(self.workflows[-1], run_number=2,
                                      check_suite_id=3, id=103))
        self.runs.insert(0, dict(self.runs[3], check_suite=dict(id=3)))

    def test_ready_after_skip(self):
        self.repeat()
        self.runs[4]["conclusion"] = "skipped"
        text = self.render()
        self.assertNotIn("HOLD", text)
        self.assertIn("run 102 skipped", text)
        self.assertIn("run 103 success", text)

    def test_reopened(self):
        self.repeat()
        self.workflows[0]["status"] = "queued"
        self.assertIn("review-pr pending — HOLD", self.render())
        self.workflows[0]["status"] = "completed"
        self.runs[0]["conclusion"] = "failure"
        self.assertIn("review-pr failure — HOLD", self.render())
        self.runs[0]["status"] = "queued"
        self.assertIn("review-pr pending — HOLD", self.render())
        self.runs.pop(0)
        self.assertIn("review-pr missing — HOLD", self.render())

    def test_untrusted_or_ambiguous(self):
        self.repeat()
        for field, value in (("event", "push"), ("run_number", 1),
                             ("pull_requests", []), ("workflow_id", 99)):
            with self.subTest(field=field):
                original = self.workflows[0][field]
                self.workflows[0][field] = value
                self.assertIn("HOLD", self.render())
                self.workflows[0][field] = original
        self.runs[0]["app"] = dict(slug="other")
        self.assertIn("untrusted — HOLD", self.render())

    def render(self, after=None, total=None):
        total = total or len(self.runs)
        read = Mock(side_effect=[self.pr, dict(check_runs=self.runs, total_count=total),
                                 dict(workflow_runs=self.workflows, total_count=len(self.workflows)),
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
