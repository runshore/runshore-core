#!/usr/bin/env python3
"""platform/lib/ship_results_pmm_test.py -- PMM import answer (dbplat-pmm-import-answer).
python3 platform/lib/ship_results_pmm_test.py   (exit 0 = all pass)"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ship_results as S

fails = 0
def check(name, got, want):
    global fails
    ok = got == want
    fails += not ok
    print("  [%s] %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else " -- got %r want %r" % (got, want)))

note = 'Defaulted container "pmm" out of: pmm, pmm-init (init)\n'
check("cloud pod: 200 plus kubectl container note = accepted", S.import_answer(0, "204", note), (True, "204"))
check("plain 200 = accepted", S.import_answer(0, "200", ""), (True, "200"))
check("refused: code and reason shown", S.import_answer(0, "401", ""), (False, "HTTP 401"))
check("kubectl failed: its message shown, note skipped",
      S.import_answer(1, "", note + "error: unable to upgrade connection: pod does not exist\n"),
      (False, "HTTP none -- error: unable to upgrade connection: pod does not exist"))

# end to end through ship_pmm with a stand-in for kubectl exec
calls = []
S.pmm_exec = lambda: ("kubernetes", ["sh", "-c", 'cat >/dev/null; echo "Defaulted container \\"pmm\\" out of: pmm, pmm-init (init)" >&2; printf 204', "x"], "pw")
rec = {"id": "a1", "database": "mysql", "scope": "azure", "test": "PITR", "check": "OVERALL", "check_id": "MYSQL-PITR-OVERALL",
       "platform_version": "2.5.8", "run_id": "r1", "outcome": "PASS", "end": 1793000000, "duration_s": 12}
res = S.ship_pmm([rec])
check("ship_pmm on a cloud pod: result counted as sent", res, (["a1"], "kubernetes"))
print("  %s" % ("all passed" if not fails else "%d failed" % fails))
sys.exit(1 if fails else 0)
