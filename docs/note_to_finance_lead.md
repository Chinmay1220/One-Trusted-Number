# Note to the finance lead: September's first appointments

**September 2026 had 394 first appointments completed (1AC): people with a completed initial
assessment, by month in New York time.** Your query gave 369 at month-end close. That was close: three
small bugs account for 7 of the gap, and visits documented after the close for the other 18.

| September 2026 | First appointments |
|---|---|
| Your query, pulled at close on Oct 3 | 369 |
| Bugs in the query fixed | +7 |
| Trusted number at your close | 376 |
| Changes after your close | +18 |
| **Trusted number, final** | **394** |

**The bugs.** The query cuts months in UTC, not New York time, which moved 8 assessments from the
evening of Sept 30 into October and 1 from the evening of Aug 31 into September. For 2 clients it read
an old booking record that the EHR loaded after the visit was marked completed. And it counted 2 test
accounts.

**After the close.** 22 assessments were marked completed after Oct 3 (17 had no status at the close,
5 had been marked No-Show), 3 were changed to Cancelled, and 1 account was deleted. Over the past year,
every month's number rose 3–8% after its close, then moved by 4 at most.

**Marketing's 234** is mostly one bug: the CRM's incremental export renamed its link to the EHR, so
their query misses every client linked or created after the Sept 14 full export, 109 contacts. With all
its bugs fixed and the same definition, it gives 394 too.

**What I recommend**

- Make 1AC the headline number.
- Publish it as preliminary at close and final at the next month's close, with the assessments still
  awaiting a status beside it (63 at September's close).
- Agree with Marketing whether returning clients count: 20 of September's 394 were returning clients.

[reconciliation.md](reconciliation.md) has every step, and [definition.md](definition.md) every choice.
