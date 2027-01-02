import unittest

from diagnose_preview import diagnose


class PreviewDiagnosisTests(unittest.TestCase):
    def setUp(self):
        self.run = dict(run_id="R", build="8", result="lost", restarts=0,
                        sample=dict(received=300, drawn=250, elapsedMS=8000, maxGapMS=511))

    def test_old_report_keeps_both_channels_possible(self):
        result, = diagnose([self.run, self.run])
        self.assertEqual(result["detected"], ["event", "command"])
        self.assertIsNone(result["lastImageAgeMS"])
        self.assertNotIn("R", result.values())

    def test_only_marks_from_same_session_and_preview_are_joined(self):
        self.run.update(sessionID="a", startMS=500, lastImageMS=8400, loss="event",
                        trace={"entries": [dict(kind="commandClosed", ms=50),
                                           dict(kind="eventClosed", ms=8500)]})
        marker = dict(run_id="A", sessionID="a", previewID="R", body="AF", ms=850)
        rows = [self.run, marker, marker, dict(marker, run_id="B", sessionID="b"),
                dict(marker, run_id="C", previewID="S")]
        result, = diagnose(rows)
        self.assertEqual(result["detected"], ["event"])
        self.assertEqual(result["lastImageAgeMS"], 100)
        self.assertEqual(result["marks"], [{"beforeEndMS": 7650, "body": "AF"}])
        self.assertEqual(result["trace"], [{"beforeEndMS": 0, "kind": "eventClosed"}])

    def test_link_uses_only_matching_session_and_closed_fields(self):
        self.run.update(sessionID="a", startMS=500, loss="command")
        link = dict(run_id="L", sessionID="a", outcome="ready", endMS=8507,
                    lastEventPollMS=8320, lastEventPollRTT=13,
                    wifi=dict(changes=1, hasLocalIPv4=False, lastChangeMS=8490, extra="private"))
        result, = diagnose([self.run, link, dict(link, run_id="M", sessionID="b", endMS=8980)])
        self.assertEqual(result["link"], dict(endAfterPreviewMS=7, changes=1, hasLocalIPv4=False,
                                               lastChangeBeforeEndMS=10, lastPollBeforeEndMS=180,
                                               pollRTTMS=13))
        self.assertNotIn("link", diagnose([self.run, dict(link, sessionID="b")])[0])

    def test_no_inference_for_restarted_or_stopped_stream(self):
        self.run["restarts"] = 1
        result, = diagnose([self.run])
        self.assertEqual(result["detected"], ["unknown"])
        self.assertEqual(diagnose([dict(self.run, result="stopped")]), [])


if __name__ == "__main__":
    unittest.main()
